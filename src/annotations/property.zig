//! `Property` field annotation, `PropertyGroups` layout, option normalization,
//! accessors, revert metadata, discovery, and lifetime helpers. See
//! docs/properties.md.

/// How a writable property replaces its stored value.
const SetMode = enum { plain, best_effort, custom };

/// How `deinitPropertyFields` releases a stored value.
const DeinitMode = enum { none, best_effort, custom };

/// How a property exposes its inspector revert value: no revert, the declared
/// comptime field default, or an explicit borrowed function result.
pub const RevertMode = enum { none, default, custom };

/// A direct field type that stores a Zig value and declares an engine property.
/// `RefCounted` storage is owned, so it uses `godot.ownership.Ref(Class)`; raw
/// object pointers are borrowed.
///
/// `property_options` is an anonymous struct literal; every field is optional except
/// `.usage`:
/// - `.usage`: `enums.PropertyUsageFlags`, a named flag literal, or an anonymous
///   struct of bool flags;
/// - `.name`: `?[:0]const u8`; `.hint`: `enums.PropertyHint` or a hint literal;
///   `.hint_string`: `[]const u8`;
/// - `.type`: `interface.VariantType` or a variant-type literal other than `.nil`
///   and `.variant_max`;
/// - `.element`: a type, `Array` properties only; `.key`/`.value`: types,
///   `Dictionary` properties only (`.element` cannot combine with them);
/// - `.get`: `fn (*Owner) T` or `fn (*const Owner) T`; the result is borrowed
///   (the engine path copies it, and the backend never releases it);
/// - `.set`: `.best_effort` or `fn (*Owner, T) void`, not with `.read_only`; a
///   custom setter returns void and takes ownership of the decoded value;
/// - `.read_only`: `bool`;
/// - `.init`: an `Init(T, func, args)` type;
/// - `.deinit`: `.best_effort` or `fn (*Owner, *T) void`;
/// - `.revert`: `.default` or `fn (*const Owner) T`; see
///   docs/properties.md#revert-values.
/// - `.index`: non-negative integer literal.
///
/// Options and lifetime rules: docs/properties.md#options.
pub fn Property(comptime T: type, comptime property_options: anytype) type {
    // `stringToEnum` builds and sorts a static map; PropertyHint exceeds the default quota.
    @setEvalBranchQuota(500_000);
    const normalized = normalizeOptions(T, property_options);
    return struct {
        pub const PropertyFor = T;
        pub const options = property_options;
        pub const name = normalized.name;
        pub const usage = normalized.usage;
        pub const hint = normalized.hint;
        pub const hint_string: [:0]const u8 = normalized.hint_string;
        pub const variant_type: ?interface.VariantType = normalized.variant_type;
        pub const read_only = normalized.read_only;
        /// Fixed engine index for an indexed property, or -1 when it is not indexed.
        pub const index = normalized.index;
        pub const has_custom_get = @hasField(@TypeOf(property_options), "get");
        const element_type: ?type = normalized.element_type;
        const key_type: ?type = normalized.key_type;
        const value_type: ?type = normalized.value_type;
        pub const has_custom_set = normalized.set_mode == .custom;
        pub const has_custom_init = @hasField(@TypeOf(property_options), "init");
        pub const has_custom_deinit = normalized.deinit_mode == .custom;
        pub const revert_mode = normalized.revert_mode;
        const set_mode = normalized.set_mode;
        const deinit_mode = normalized.deinit_mode;
        pub const marker = marker_kind.Kind.property;

        value: T,

        const Self = @This();

        pub fn init(value: T) Self {
            return .{ .value = value };
        }

        /// Borrowed read: returns a shallow copy of the stored value. For an
        /// owning handle or wrapper the copy aliases the stored storage; it
        /// must not be deinited.
        pub fn get(self: *const Self) T {
            return self.value;
        }

        pub fn getPtr(self: *Self) *T {
            return &self.value;
        }

        pub fn getPtrConst(self: *const Self) *const T {
            return &self.value;
        }

        /// Mode-aware setter. `.plain` assigns, `.best_effort` releases the stored
        /// value and takes ownership of the new one, and a custom `.set` takes the
        /// owner before the value and calls the hook. A custom setter returns
        /// void: it owns replacement of the decoded value and produces no result.
        pub const set = switch (set_mode) {
            .plain => struct {
                fn f(self: *Self, value: T) void {
                    self.value = value;
                }
            }.f,
            .best_effort => struct {
                fn f(self: *Self, value: T) void {
                    return setBestEffort(T, &self.value, value);
                }
            }.f,
            .custom => struct {
                fn f(self: *Self, owner: anytype, value: T) void {
                    _ = self;
                    return options.set(owner, value);
                }
            }.f,
        };

        /// Raw assignment escape hatch: no convert, retain, or release. Use only
        /// when the stored value needs no cleanup; the setter modes handle the
        /// normal case.
        pub fn setRaw(self: *Self, value: T) void {
            self.value = value;
        }

        /// Field cleanup: a custom hook takes the owner, `.best_effort` takes none,
        /// and `.none` is no-op.
        pub const deinit = switch (deinit_mode) {
            .custom => struct {
                fn f(self: *Self, owner: anytype) void {
                    return options.deinit(owner, &self.value);
                }
            }.f,
            .best_effort => struct {
                fn f(self: *Self) void {
                    return deinitBestEffort(T, &self.value);
                }
            }.f,
            .none => struct {
                fn f(self: *Self) void {
                    _ = self;
                }
            }.f,
        };

        /// Adds an eager `.init` option; equivalent to `.init = Init(T, func, args)`.
        /// Accepted forms are in annotations/init.zig.
        pub fn Init(comptime func: anytype, comptime args: anytype) type {
            const OptionsT = @TypeOf(property_options);
            if (comptime @hasField(OptionsT, "init")) {
                @compileError("Property<" ++ @typeName(T) ++ "> already has an '.init' option; chain '.Init' only once");
            }

            const ExtendedOptions = reflect.AppendStructField(OptionsT, "init", type);
            const extended: ExtendedOptions = comptime blk: {
                var value: ExtendedOptions = undefined;
                for (@typeInfo(OptionsT).@"struct".field_names) |option_name| {
                    @field(value, option_name) = @field(property_options, option_name);
                }
                value.init = init_mod.Init(T, func, args);
                break :blk value;
            };
            return Property(T, extended);
        }
    };
}

/// True when `T` needs explicit `.set`/`.deinit` modes. See docs/properties.md.
pub fn requiresExplicitOwnership(comptime T: type) bool {
    return conversion.requiresOwnership(T);
}

/// Replaces a stored value and takes ownership of `new_value` for owning types.
/// Pass a separately owned value, never the stored one: the engine setter always
/// decodes a fresh owned value. Raw `RefCounted` pointer values retain the
/// replacement before releasing the old reference.
pub fn setBestEffort(comptime T: type, field: *T, value: T) void {
    if (comptime reflect.isRefCountedPointer(T)) {
        // Take the new reference first: assigning the current object back must
        // not release the last reference before retaining it.
        ownership.retainRefCounted(T, value);
        ownership.releaseRefCounted(T, field.*);
        field.* = value;
        return;
    }
    conversion.replaceValue(T, field, value);
}

/// Releases a stored value through the conversion layer, or releases a raw
/// `RefCounted` reference; other value types need no cleanup.
pub fn deinitBestEffort(comptime T: type, field: *T) void {
    if (comptime reflect.isRefCountedPointer(T)) {
        ownership.releaseRefCounted(T, field.*);
        return;
    }
    conversion.releaseValue(T, field);
}

/// Declares the inspector section tree for a class's visible `Property` fields.
/// The marker declaration name is free.
///
/// `groups` is a non-empty tuple of group structs, each with:
/// - `.name`: required `[:0]const u8` section name;
/// - `.prefix`: optional `[]const u8` engine name prefix, copied at comptime;
///   must not contain `,` or NUL;
/// - `.depth`: optional non-negative integer literal overriding the inspector
///   indent depth; the registration family stays tree-derived;
/// - `.fields`: optional tuple of field-name literals on the class;
/// - `.groups`: optional nested tuple of group structs.
///
/// Every visible field must be listed exactly once; nesting gives the section
/// family and its default depth, and a section with no fields anywhere below it
/// is a compile error. See docs/properties.md#property-groups.
pub fn PropertyGroups(comptime groups: anytype) type {
    @setEvalBranchQuota(1_000_000);
    validateGroupDecls(groups);
    return PropertyGroupsMarker(groups);
}

/// Marker type for `PropertyGroups`; `declared_groups` is named apart from the
/// public `groups` declaration the marker exposes.
fn PropertyGroupsMarker(comptime declared_groups: anytype) type {
    return struct {
        pub const groups = declared_groups;
        /// Annotation marker identity; see annotations/marker.zig.
        pub const marker = marker_kind.Kind.property_groups;
    };
}

/// One inspector section emitted before its fields.
pub const Section = struct {
    name: [:0]const u8,
    /// Inspector indent depth: explicit `.depth`, else the group's nesting level.
    depth: u32,
    /// Copied engine name prefix from `.prefix`; empty when the option is omitted.
    prefix: [:0]const u8,
    /// True for a nested section.
    is_subgroup: bool,
};

/// One entry in the property list layout: a section header or a field index.
pub const LayoutEntry = union(enum) {
    section: Section,
    field: u32,
};

/// Comptime metadata for one `Property` field.
pub const PropertyDescriptor = struct {
    field_name: [:0]const u8,
    godot_name: [:0]const u8,
    value_type: type,
    usage: enums.PropertyUsageFlags,
    hint: enums.PropertyHint,
    hint_string: [:0]const u8,
    /// `<Class>.<Name>` for a same-class `Constants` enum/bitfield, the object
    /// class name for a visible object pointer, null otherwise. Registration
    /// falls back to `conversion.engineClassName(value_type)` when null.
    class_name: ?[:0]const u8,
    type: ?interface.VariantType,
    /// Fixed engine index for an indexed property, or -1 when it is not indexed.
    index: i64,
    /// Declared revert mode of the field; a `.custom` value is borrowed.
    revert_mode: RevertMode,
};

/// One `Property` field that declares `.revert`.
pub const RevertField = struct {
    field_name: [:0]const u8,
    godot_name: [:0]const u8,
    mode: RevertMode,
};

/// Finds `Property` fields declared directly on `T`, in declaration order.
pub fn findPropertyFieldNames(comptime T: type) []const [:0]const u8 {
    return PropertyFieldNamesCache(T).value;
}

fn PropertyFieldNamesCache(comptime T: type) type {
    return struct {
        const value = computePropertyFieldNames(T);
    };
}

fn computePropertyFieldNames(comptime T: type) []const [:0]const u8 {
    comptime {
        const type_info = @typeInfo(T);
        if (type_info != .@"struct") @compileError("Expected struct type, found: " ++ @typeName(T));
        const info = type_info.@"struct";
        var names: [info.field_names.len][:0]const u8 = undefined;
        var n: usize = 0;
        for (info.field_names, info.field_types) |name, F| {
            if (!reflect.isNormalStruct(F)) continue;
            if (!isPropertyField(F)) continue;
            names[n] = name;
            n += 1;
        }
        const out = names[0..n].*;
        return &out;
    }
}

/// Descriptor table for `T`, in declaration order; duplicate engine names are a
/// compile error.
pub fn descriptors(comptime T: type) [findPropertyFieldNames(T).len]PropertyDescriptor {
    return DescriptorTable(T).value;
}

fn DescriptorTable(comptime T: type) type {
    return struct {
        const value = computeDescriptors(T);
    };
}

fn computeDescriptors(comptime T: type) [findPropertyFieldNames(T).len]PropertyDescriptor {
    const names = findPropertyFieldNames(T);
    var out: [names.len]PropertyDescriptor = undefined;
    inline for (names, 0..) |field_name, i| {
        out[i] = descriptorFor(T, field_name);
    }
    inline for (0..out.len) |i| {
        inline for (i + 1..out.len) |j| {
            if (std.mem.eql(u8, out[i].godot_name, out[j].godot_name)) {
                @compileError(std.fmt.comptimePrint(
                    "Duplicate property engine name '{s}' on class '{s}': fields '{s}' and '{s}' " ++
                        "both map to it. Set an explicit '.name' on one of the fields.",
                    .{ out[i].godot_name, @typeName(T), out[i].field_name, out[j].field_name },
                ));
            }
        }
    }
    return out;
}

/// True when `F` is a type produced by `Property`.
pub fn isPropertyField(comptime F: type) bool {
    if (@typeInfo(F) != .@"struct") return false;
    if (!marker_kind.is(F, .property)) return false;
    if (!@hasDecl(F, "PropertyFor") or
        !@hasDecl(F, "options")) return false;
    return F == Property(F.PropertyFor, F.options);
}

/// Returns `T`'s `PropertyGroups` marker, or an empty slice.
pub fn findPropertyGroups(comptime T: type) []const type {
    return PropertyGroupsCache(T).value;
}

fn PropertyGroupsCache(comptime T: type) type {
    return struct {
        const value = computePropertyGroups(T);
    };
}

fn computePropertyGroups(comptime T: type) []const type {
    comptime {
        if (@typeInfo(T) != .@"struct") @compileError("Expected a class struct, found: " ++ @typeName(T));

        var found: [1]type = undefined;
        var count: usize = 0;
        for (std.meta.declarations(T)) |decl_name| {
            const Decl = @field(T, decl_name);
            if (@TypeOf(Decl) != type or !isPropertyGroups(Decl)) continue;
            if (count != 0) @compileError(std.fmt.comptimePrint(
                "Class '{s}' declares more than one PropertyGroups marker; keep a single layout declaration.",
                .{@typeName(T)},
            ));
            found[0] = Decl;
            count = 1;
        }
        const out = found[0..count].*;
        return &out;
    }
}

/// Property-list layout: section headers interleaved with visible field indices.
///
/// Without a `PropertyGroups` marker this is the visible fields in declaration
/// order. With a marker it is the declared section tree; every visible field
/// must be listed exactly once.
pub fn layout(comptime T: type) []const LayoutEntry {
    return LayoutCache(T).value;
}

fn LayoutCache(comptime T: type) type {
    return struct {
        const value = computeLayout(T);
    };
}

fn computeLayout(comptime T: type) []const LayoutEntry {
    comptime {
        const descs = descriptors(T);
        const descs_slice = descs[0..];
        const marker = findPropertyGroups(T);
        if (marker.len == 0) return visibleLayout(descs_slice);

        const groups = marker[0].groups;
        const section_count = sectionCount(groups);
        const visible_count = visibleCount(descs_slice);
        var entries: [section_count + visible_count]LayoutEntry = undefined;
        var count: usize = 0;
        var seen: [descs.len]bool = @splat(false);
        var field_count: usize = 0;
        const map = descriptorMap(descs_slice);
        flattenGroups(groups, 0, T, descs_slice, map, &entries, &count, &seen, &field_count);

        for (descs_slice, 0..) |desc, i| {
            if (usageBits(desc.usage) != 0 and !seen[i]) @compileError(std.fmt.comptimePrint(
                "Visible property '{s}' on class '{s}' is not listed in PropertyGroups. " ++
                    "List it or set '.usage = .none'.",
                .{ desc.field_name, @typeName(T) },
            ));
        }

        const out = entries[0..count].*;
        return &out;
    }
}

fn isPropertyGroups(comptime OtherT: type) bool {
    if (!marker_kind.is(OtherT, .property_groups)) return false;
    if (@typeInfo(OtherT) != .@"struct") return false;
    if (!@hasDecl(OtherT, "groups")) return false;
    return OtherT == PropertyGroups(OtherT.groups);
}

fn visibleCount(comptime descs: []const PropertyDescriptor) usize {
    var total: usize = 0;
    for (descs) |desc| {
        if (usageBits(desc.usage) != 0) total += 1;
    }
    return total;
}

fn visibleLayout(comptime descs: []const PropertyDescriptor) []const LayoutEntry {
    var entries: [visibleCount(descs)]LayoutEntry = undefined;
    var count: usize = 0;
    for (descs, 0..) |desc, i| {
        if (usageBits(desc.usage) != 0) {
            entries[count] = .{ .field = @intCast(i) };
            count += 1;
        }
    }
    const out = entries[0..count].*;
    return &out;
}

fn descriptorMap(comptime descs: []const PropertyDescriptor) std.StaticStringMap(u32) {
    const Pair = struct { []const u8, u32 };
    var pairs: [descs.len]Pair = undefined;
    for (descs, 0..) |desc, i| {
        pairs[i] = .{ desc.field_name, @intCast(i) };
    }
    return std.StaticStringMap(u32).initComptime(pairs);
}

fn sectionCount(comptime groups: anytype) usize {
    comptime {
        var total: usize = 0;
        for (groups) |group| {
            total += 1;
            if (@hasField(@TypeOf(group), "groups")) {
                const children = group.groups;
                if (tupleLen(children) != 0) total += sectionCount(children);
            }
        }
        return total;
    }
}

fn flattenGroups(
    comptime groups: anytype,
    comptime nesting_depth: u32,
    comptime Class: type,
    comptime descs: []const PropertyDescriptor,
    comptime map: std.StaticStringMap(u32),
    entries: []LayoutEntry,
    count: *usize,
    seen: []bool,
    field_count: *usize,
) void {
    for (groups) |group| {
        const name: [:0]const u8 = group.name;
        entries[count.*] = .{ .section = .{
            .name = name,
            .depth = groupDepth(group, nesting_depth),
            .prefix = groupPrefix(group),
            .is_subgroup = nesting_depth != 0,
        } };
        count.* += 1;

        const before = field_count.*;
        if (@hasField(@TypeOf(group), "fields")) {
            const fields = group.fields;
            if (tupleLen(fields) != 0) appendFields(fields, name, Class, descs, map, entries, count, seen, field_count);
        }
        if (@hasField(@TypeOf(group), "groups")) {
            const children = group.groups;
            if (tupleLen(children) != 0) {
                flattenGroups(children, nesting_depth + 1, Class, descs, map, entries, count, seen, field_count);
            }
        }
        if (field_count.* == before) @compileError(std.fmt.comptimePrint(
            "PropertyGroups section '{s}' on class '{s}' contains no fields; add a field or remove the section.",
            .{ name, @typeName(Class) },
        ));
    }
}

/// Effective section indent depth: explicit `.depth`, else the group's nesting
/// level.
fn groupDepth(comptime group: anytype, comptime nesting_depth: u32) u32 {
    if (!@hasField(@TypeOf(group), "depth")) return nesting_depth;
    return group.depth;
}

/// Engine group name prefix copied to a sentinel string; empty when omitted.
fn groupPrefix(comptime group: anytype) [:0]const u8 {
    if (!@hasField(@TypeOf(group), "prefix")) return "";
    const prefix: []const u8 = group.prefix;
    return std.fmt.comptimePrint("{s}", .{prefix});
}

fn appendFields(
    comptime fields: anytype,
    comptime section_name: [:0]const u8,
    comptime Class: type,
    comptime descs: []const PropertyDescriptor,
    comptime map: std.StaticStringMap(u32),
    entries: []LayoutEntry,
    count: *usize,
    seen: []bool,
    field_count: *usize,
) void {
    for (fields) |field_name| {
        const name: [:0]const u8 = field_name;
        const index = map.get(name) orelse @compileError(std.fmt.comptimePrint(
            "PropertyGroups section '{s}' on class '{s}' lists unknown property field '{s}'; " ++
                "it must name a field with a Property annotation.",
            .{ section_name, @typeName(Class), name },
        ));
        const desc = descs[index];
        if (usageBits(desc.usage) == 0) @compileError(std.fmt.comptimePrint(
            "PropertyGroups section '{s}' on class '{s}' lists hidden property field '{s}'; " ++
                "remove it or give the property a non-zero usage.",
            .{ section_name, @typeName(Class), name },
        ));
        if (seen[index]) @compileError(std.fmt.comptimePrint(
            "Property field '{s}' on class '{s}' is listed more than once in PropertyGroups.",
            .{ name, @typeName(Class) },
        ));
        seen[index] = true;
        entries[count.*] = .{ .field = index };
        count.* += 1;
        field_count.* += 1;
    }
}

fn tupleLen(comptime value: anytype) usize {
    const info = @typeInfo(@TypeOf(value));
    if (info != .@"struct") @compileError("PropertyGroups entries must be tuples, found: " ++ @typeName(@TypeOf(value)));
    return info.@"struct".field_names.len;
}

fn validateGroupDecls(comptime groups: anytype) void {
    const info = @typeInfo(@TypeOf(groups));
    if (info != .@"struct" or !info.@"struct".is_tuple) @compileError(
        "PropertyGroups expects a tuple of group declarations, e.g. " ++
            ".{ .{ .name = \"Combat\", .fields = .{\"health\"} } }; found: " ++ @typeName(@TypeOf(groups)),
    );
    if (info.@"struct".field_names.len == 0) @compileError("PropertyGroups needs at least one group declaration");
    for (groups) |group| validateGroup(group);
}

fn validateGroup(comptime group: anytype) void {
    const T = @TypeOf(group);
    const info = @typeInfo(T);
    if (info != .@"struct" or info.@"struct".is_tuple) @compileError(
        "PropertyGroups group declarations must be structs with a '.name' field, found: " ++ @typeName(T),
    );
    for (info.@"struct".field_names) |field_name| {
        if (!std.mem.eql(u8, field_name, "name") and
            !std.mem.eql(u8, field_name, "prefix") and
            !std.mem.eql(u8, field_name, "depth") and
            !std.mem.eql(u8, field_name, "fields") and
            !std.mem.eql(u8, field_name, "groups"))
        {
            @compileError(std.fmt.comptimePrint(
                "PropertyGroups group has unknown field '.{s}'. Supported fields: .name, .prefix, .depth, .fields, .groups.",
                .{field_name},
            ));
        }
    }
    if (!@hasField(T, "name")) @compileError("PropertyGroups group is missing the required '.name' field");
    const name: [:0]const u8 = group.name;
    if (name.len == 0) @compileError("PropertyGroups group '.name' must not be empty");
    if (@hasField(T, "prefix")) validateGroupPrefix(group.prefix);
    if (@hasField(T, "depth")) validateGroupDepth(group.depth);
    if (@hasField(T, "fields")) validateFieldList(group.fields);
    if (@hasField(T, "groups")) {
        const children = group.groups;
        if (tupleLen(children) != 0) validateGroupDecls(children);
    }
}

/// `.prefix` is copied verbatim into the engine hint string, where `,` separates
/// it from the depth and a NUL cannot survive the Latin1 string conversion.
fn validateGroupPrefix(comptime prefix_value: anytype) void {
    const prefix: []const u8 = prefix_value;
    if (std.mem.indexOfScalar(u8, prefix, ',') != null) @compileError(
        "PropertyGroups group '.prefix' must not contain ','; the engine uses it as the prefix/depth separator",
    );
    if (std.mem.indexOfScalar(u8, prefix, 0) != null) @compileError(
        "PropertyGroups group '.prefix' must not contain NUL",
    );
}

/// `.depth` is a non-negative integer literal; it only overrides the inspector
/// indent, never the section family.
fn validateGroupDepth(comptime depth_value: anytype) void {
    if (@TypeOf(depth_value) != comptime_int) {
        @compileError(
            "PropertyGroups group '.depth' must be a non-negative integer literal, found: " ++
                @typeName(@TypeOf(depth_value)),
        );
    } else if (depth_value < 0) {
        @compileError("PropertyGroups group '.depth' must not be negative");
    } else if (depth_value > std.math.maxInt(i32)) {
        @compileError("PropertyGroups group '.depth' is too large; the engine parses it as a signed 32-bit integer");
    }
}

fn validateFieldList(comptime fields: anytype) void {
    const info = @typeInfo(@TypeOf(fields));
    if (info != .@"struct") @compileError("PropertyGroups '.fields' must be a tuple of property field names");
    if (info.@"struct".field_names.len == 0) return;
    if (!info.@"struct".is_tuple) @compileError("PropertyGroups '.fields' must be a tuple of property field names");
    for (fields) |field_name| {
        const name: [:0]const u8 = field_name;
        if (name.len == 0) @compileError("PropertyGroups property field name must not be empty");
    }
}

/// The value type stored by a `Property` field wrapper.
pub fn PropertyValueType(comptime F: type) type {
    if (comptime !isPropertyField(F)) @compileError("Expected a Property field type, found: " ++ @typeName(F));
    return F.PropertyFor;
}

/// True when the field's options declare a custom `.get`.
pub fn hasCustomGetter(comptime F: type) bool {
    if (comptime !isPropertyField(F)) @compileError("Expected a Property field type, found: " ++ @typeName(F));
    return F.has_custom_get;
}

/// True when the field's options declare a custom `.set`.
pub fn hasCustomSetter(comptime F: type) bool {
    if (comptime !isPropertyField(F)) @compileError("Expected a Property field type, found: " ++ @typeName(F));
    return F.has_custom_set;
}

/// True when the field's options declare an `.init` creation-time initializer.
pub fn hasCustomInitializer(comptime F: type) bool {
    if (comptime !isPropertyField(F)) @compileError("Expected a Property field type, found: " ++ @typeName(F));
    return F.has_custom_init;
}

/// Getter thunk: the custom `.get` or a read of `.value`.
pub fn getterFn(comptime Owner: type, comptime field_name: [:0]const u8) fn (*Owner) PropertyValueType(@FieldType(Owner, field_name)) {
    const F = RequirePropertyField(Owner, field_name);
    const Value = F.PropertyFor;
    if (comptime hasCustomGetter(F)) {
        validateGetterOwner(Owner, field_name, Value);
        const get = @field(F.options, "get");
        return get;
    }
    return struct {
        fn getValue(owner: *Owner) Value {
            return @field(owner, field_name).value;
        }
    }.getValue;
}

/// Setter thunk, or null when `.read_only`. `.best_effort` reproduces the
/// built-in ownership policy; a missing `.set` on a trivial value type is plain
/// assignment.
pub fn setterFn(comptime Owner: type, comptime field_name: [:0]const u8) ?fn (*Owner, PropertyValueType(@FieldType(Owner, field_name))) void {
    const F = RequirePropertyField(Owner, field_name);
    const Value = F.PropertyFor;
    if (comptime F.read_only) return null;
    switch (comptime F.set_mode) {
        .custom => {
            validateSetterOwner(Owner, field_name);
            const set = @field(F.options, "set");
            return set;
        },
        .best_effort => return struct {
            fn setValue(owner: *Owner, value: Value) void {
                setBestEffort(Value, &@field(owner, field_name).value, value);
            }
        }.setValue,
        .plain => return struct {
            fn setValue(owner: *Owner, value: Value) void {
                @field(owner, field_name).value = value;
            }
        }.setValue,
    }
}

/// True when engine `set` dispatch can write a `Property` field.
pub fn isWritable(comptime Owner: type, comptime field_name: [:0]const u8) bool {
    return setterFn(Owner, field_name) != null;
}

/// True when engine `set` dispatch must reject a `Property` field.
pub fn isReadOnly(comptime Owner: type, comptime field_name: [:0]const u8) bool {
    return setterFn(Owner, field_name) == null;
}

/// The two generated engine methods behind one `Property` field.
pub const Accessor = enum { get, set };

/// Engine method name of a field's generated accessor: `get_<field>` or
/// `set_<field>`, with the field name converted by the naming layer.
pub fn accessorName(comptime accessor: Accessor, comptime field_name: [:0]const u8) [:0]const u8 {
    const prefix: []const u8 = comptime switch (accessor) {
        .get => "get_",
        .set => "set_",
    };
    const converted: []const u8 = comptime naming.comptimeConvert(.godot, .method, field_name);
    return comptime std.fmt.comptimePrint("{s}{s}", .{ prefix, converted });
}

/// Reads a `Property` field through its declared getter. Generated accessors
/// call it; the result aliases the stored value and must not be released.
pub fn getFieldValue(
    comptime Owner: type,
    comptime field_name: [:0]const u8,
    owner: *Owner,
) PropertyValueType(@FieldType(Owner, field_name)) {
    const get = comptime getterFn(Owner, field_name);
    return get(owner);
}

/// Writes a `Property` field through its declared setter, taking ownership of
/// `value`. A read-only field has no setter and is rejected at compile time.
pub fn setFieldValue(
    comptime Owner: type,
    comptime field_name: [:0]const u8,
    owner: *Owner,
    value: PropertyValueType(@FieldType(Owner, field_name)),
) void {
    const maybe_set = comptime setterFn(Owner, field_name);
    const set = maybe_set orelse @compileError(std.fmt.comptimePrint(
        "Property field '{s}' on '{s}' is read-only and has no generated setter.",
        .{ field_name, @typeName(Owner) },
    ));
    set(owner, value);
}

// Creation-time initializers. `.init` is not engine dispatch or an OnReady
// strategy; the instance owner calls `initPropertyFields` once during creation
// (registration does so from the create-instance callback).

/// Runs every `.init` initializer once during creation; no-op for other fields.
pub fn initPropertyFields(comptime T: type, comptime Base: type, owner: *T, base: *Base) void {
    comptime if (@typeInfo(T) != .@"struct") @compileError(
        "initPropertyFields expects an extension class struct type, found: " ++ @typeName(T),
    );
    inline for (comptime findPropertyFieldNames(T)) |field_name| {
        initPropertyField(T, Base, field_name, owner, base);
    }
}

fn initPropertyField(
    comptime T: type,
    comptime Base: type,
    comptime field_name: [:0]const u8,
    owner: *T,
    base: *Base,
) void {
    const F = @FieldType(T, field_name);
    if (comptime !hasCustomInitializer(F)) return;
    const initializer = @field(F.options, "init");
    @field(owner, field_name).value = initializer.call(T, Base, owner, base);
}

// Lifetime tools. Creation-failure cleanup and opt-in class cleanup are the only
// automatic routes; other callers pass fields holding valid values (never `undefined`).

/// True when the field's options declare a custom `.deinit` cleanup hook.
pub fn hasCustomDeinit(comptime F: type) bool {
    if (comptime !isPropertyField(F)) @compileError("Expected a Property field type, found: " ++ @typeName(F));
    return F.has_custom_deinit;
}

/// Custom `.deinit` thunk taking the owner and a pointer to the stored value,
/// or null. `.best_effort` is not a custom hook; `deinitPropertyFields` branches
/// on the declared mode instead.
pub fn deinitFn(
    comptime Owner: type,
    comptime field_name: [:0]const u8,
) ?fn (*Owner, *PropertyValueType(@FieldType(Owner, field_name))) void {
    const F = RequirePropertyField(Owner, field_name);
    if (comptime !hasCustomDeinit(F)) return null;
    validateDeinitOwner(Owner, field_name);
    const deinit_hook = @field(F.options, "deinit");
    return deinit_hook;
}

/// True when the field's options declare an explicit revert function.
pub fn hasCustomRevert(comptime F: type) bool {
    if (comptime !isPropertyField(F)) @compileError("Expected a Property field type, found: " ++ @typeName(F));
    return F.revert_mode == .custom;
}

/// Custom revert hook `fn (*const Owner) T`, or null for `.default`/no revert.
/// The hook result is borrowed, like a custom getter: the engine path copies it
/// into the Variant and releases nothing.
pub fn revertFn(
    comptime Owner: type,
    comptime field_name: [:0]const u8,
) ?fn (*const Owner) PropertyValueType(@FieldType(Owner, field_name)) {
    const F = RequirePropertyField(Owner, field_name);
    if (comptime !hasCustomRevert(F)) return null;
    validateRevertOwner(Owner, field_name);
    return @field(F.options, "revert");
}

/// The inspector revert value of one field: the explicit hook result, or the
/// declaring field's comptime default for `.default`. Only fields that declare
/// `.revert` have one. The result is borrowed; callers copy it and release
/// nothing.
pub fn revertValue(
    comptime Owner: type,
    comptime field_name: [:0]const u8,
    owner: *const Owner,
) PropertyValueType(@FieldType(Owner, field_name)) {
    const F = RequirePropertyField(Owner, field_name);
    switch (comptime F.revert_mode) {
        .custom => {
            const revert = @field(F.options, "revert");
            return revert(owner);
        },
        .default => return comptime blk: {
            const wrapper = wrapperDefaultValue(Owner, field_name) orelse @compileError(std.fmt.comptimePrint(
                "Property '{s}.{s}' declares '.revert = .default', but the field has no comptime default value.",
                .{ @typeName(Owner), field_name },
            ));
            break :blk wrapper.value;
        },
        .none => @compileError(std.fmt.comptimePrint(
            "Property field '{s}' on '{s}' declares no '.revert' option.",
            .{ field_name, @typeName(Owner) },
        )),
    }
}

/// Finds `Property` fields on `T` that declare `.revert`, in declaration order.
pub fn findRevertFields(comptime T: type) []const RevertField {
    return RevertFieldsCache(T).value;
}

fn RevertFieldsCache(comptime T: type) type {
    return struct {
        const value = computeRevertFields(T);
    };
}

fn computeRevertFields(comptime T: type) []const RevertField {
    comptime {
        const descs = descriptors(T);
        var fields: [descs.len]RevertField = undefined;
        var count: usize = 0;
        for (descs) |desc| {
            if (desc.revert_mode == .none) continue;
            fields[count] = .{
                .field_name = desc.field_name,
                .godot_name = desc.godot_name,
                .mode = desc.revert_mode,
            };
            count += 1;
        }
        const out = fields[0..count].*;
        return &out;
    }
}

/// Runs every field's declared cleanup policy: custom `.deinit`, `.best_effort`,
/// or nothing. Fields must be valid; does not free the instance.
pub fn deinitPropertyFields(comptime T: type, instance: *T) void {
    comptime if (@typeInfo(T) != .@"struct") @compileError(
        "deinitPropertyFields expects an extension class struct type, found: " ++ @typeName(T),
    );
    inline for (comptime findPropertyFieldNames(T)) |field_name| {
        deinitPropertyField(T, field_name, instance);
    }
}

fn deinitPropertyField(comptime T: type, comptime field_name: [:0]const u8, instance: *T) void {
    const F = @FieldType(T, field_name);
    const Value = F.PropertyFor;
    switch (comptime F.deinit_mode) {
        .custom => deinitFn(T, field_name).?(instance, &@field(instance, field_name).value),
        .best_effort => deinitBestEffort(Value, &@field(instance, field_name).value),
        .none => {},
    }
}

/// Deinitializes the `.best_effort` values assigned by `Property` `.init`
/// initializers after a failed `InitCallback`; other fields may be undefined and
/// custom `.deinit` hooks are not run on a partially initialized instance.
pub fn deinitPropertyInitializerValues(comptime T: type, instance: *T) void {
    comptime if (@typeInfo(T) != .@"struct") @compileError(
        "deinitPropertyInitializerValues expects an extension class struct type, found: " ++ @typeName(T),
    );
    inline for (comptime findPropertyFieldNames(T)) |field_name| {
        const F = @FieldType(T, field_name);
        if (comptime !hasCustomInitializer(F)) continue;
        const Value = F.PropertyFor;
        switch (comptime F.deinit_mode) {
            .best_effort => deinitBestEffort(Value, &@field(instance, field_name).value),
            .custom, .none => {},
        }
    }
}

/// Property storage owns its value; raw `RefCounted` pointers are borrowed
/// (signals, virtual arguments, container element views) and rejected in favor
/// of `ownership.Ref`.
fn validatePropertyValueType(comptime T: type) void {
    if (comptime reflect.isRefCountedPointer(T)) {
        @compileError(std.fmt.comptimePrint(
            "Property<{s}> stores a borrowed RefCounted pointer; use godot.ownership.Ref({s}) " ++
                "for owned property storage (or a custom accessor surface)",
            .{ @typeName(T), reflect.classNameOf(T) },
        ));
    }
}

const NormalizedOptions = struct {
    name: ?[:0]const u8,
    usage: enums.PropertyUsageFlags,
    hint: enums.PropertyHint,
    hint_string: [:0]const u8,
    variant_type: ?interface.VariantType,
    element_type: ?type,
    key_type: ?type,
    value_type: ?type,
    read_only: bool,
    set_mode: SetMode,
    deinit_mode: DeinitMode,
    revert_mode: RevertMode,
    index: i64,
};

const option_keys = std.StaticStringMap(void).initComptime(.{
    .{ "usage", {} },
    .{ "name", {} },
    .{ "hint", {} },
    .{ "hint_string", {} },
    .{ "type", {} },
    .{ "element", {} },
    .{ "key", {} },
    .{ "value", {} },
    .{ "get", {} },
    .{ "set", {} },
    .{ "read_only", {} },
    .{ "init", {} },
    .{ "deinit", {} },
    .{ "revert", {} },
    .{ "index", {} },
});
const OptionKeysFormatter = struct {
    pub fn format(_: @This(), w: *std.Io.Writer) !void {
        const keys = option_keys.keys();
        if (comptime keys.len == 0) return;
        try w.writeAll(".");
        try w.writeAll(keys[0]);
        if (comptime keys.len == 1) return;
        inline for (keys[1..]) |key| {
            try w.writeAll(", .");
            try w.writeAll(key);
        }
    }
};

fn isKnownOption(comptime key: []const u8) bool {
    return comptime option_keys.has(key);
}

fn normalizeOptions(comptime T: type, comptime options: anytype) NormalizedOptions {
    validatePropertyValueType(T);
    const OptionsT = @TypeOf(options);
    const info = @typeInfo(OptionsT);
    if (info != .@"struct" or info.@"struct".is_tuple or info.@"struct".layout == .@"bitpack") {
        @compileError("Property<" ++ @typeName(T) ++ "> options must be an anonymous struct literal, e.g. .{ .usage = ... }; found: " ++ @typeName(OptionsT));
    }
    inline for (info.@"struct".field_names) |key| {
        if (!isKnownOption(key)) {
            @compileError(std.fmt.comptimePrint(
                "Property<{s}> has unknown option '.{s}'. Supported options: {f}.",
                .{ @typeName(T), key, OptionKeysFormatter{} },
            ));
        }
    }
    if (!@hasField(OptionsT, "usage")) {
        @compileError("Property<" ++ @typeName(T) ++ "> is missing the required '.usage' option");
    }
    const element_type: ?type = if (@hasField(OptionsT, "element"))
        normalizeContainerType(T, "element", options.element)
    else
        null;
    const key_type: ?type = if (@hasField(OptionsT, "key"))
        normalizeContainerType(T, "key", options.key)
    else
        null;
    const value_type: ?type = if (@hasField(OptionsT, "value"))
        normalizeContainerType(T, "value", options.value)
    else
        null;
    validateContainerTypes(T, element_type, key_type, value_type);

    const name: ?[:0]const u8 = if (@hasField(OptionsT, "name")) options.name else null;
    if (name) |explicit_name| {
        if (explicit_name.len == 0) @compileError("Property<" ++ @typeName(T) ++ "> .name must not be empty");
    }
    if (@hasField(OptionsT, "get")) validateGetterShape(T, options.get);
    const read_only: bool = if (@hasField(OptionsT, "read_only")) blk: {
        if (@TypeOf(options.read_only) != bool) @compileError(
            "Property<" ++ @typeName(T) ++ "> .read_only must be a bool, found: " ++ @typeName(@TypeOf(options.read_only)),
        );
        break :blk options.read_only;
    } else false;
    if (@hasField(OptionsT, "set") and read_only) {
        @compileError("Property<" ++ @typeName(T) ++ "> cannot combine '.read_only = true' with a '.set' option; " ++
            "a read-only property has no engine setter. Remove one of them.");
    }
    const set_mode: SetMode = if (@hasField(OptionsT, "set"))
        normalizeSetMode(T, options.set)
    else
        .plain;
    const deinit_mode: DeinitMode = if (@hasField(OptionsT, "deinit"))
        normalizeDeinitMode(T, options.deinit)
    else
        .none;
    if (comptime requiresExplicitOwnership(T)) {
        if (comptime !read_only and set_mode == .plain) @compileError(
            "Property<" ++ @typeName(T) ++ "> stores a managed/heap value; declare '.set = .best_effort' or a setter function, or mark it '.read_only = true'",
        );
        if (comptime deinit_mode == .none) @compileError(
            "Property<" ++ @typeName(T) ++ "> stores a managed/heap value; declare '.deinit = .best_effort' or a cleanup function",
        );
    }
    if (@hasField(OptionsT, "init")) validateInitializerShape(T, options.init);
    const variant_type: ?interface.VariantType = if (@hasField(OptionsT, "type"))
        normalizeVariantType(T, options.type)
    else
        null;
    const index: i64 = if (@hasField(OptionsT, "index"))
        normalizeIndex(T, options.index)
    else
        -1;
    const revert_mode: RevertMode = if (@hasField(OptionsT, "revert"))
        normalizeRevertMode(T, OptionsT, options.revert)
    else
        .none;

    const hint_string_input: []const u8 = if (@hasField(OptionsT, "hint_string")) options.hint_string else "";
    // Options are comptime; copy to a sentinel slice once for static String
    // caching and storage in the process-lifetime PropertyInfo table.
    const hint_string: [:0]const u8 = std.fmt.comptimePrint("{s}", .{hint_string_input});
    return .{
        .name = name,
        .usage = normalizeUsage(T, options.usage),
        .hint = if (@hasField(OptionsT, "hint")) normalizeHint(T, options.hint) else .none,
        .hint_string = hint_string,
        .variant_type = variant_type,
        .element_type = element_type,
        .key_type = key_type,
        .value_type = value_type,
        .read_only = read_only,
        .set_mode = set_mode,
        .deinit_mode = deinit_mode,
        .revert_mode = revert_mode,
        .index = index,
    };
}

/// `.index` is a non-negative engine integer literal; it selects the indexed
/// registration path and becomes the accessors' first argument.
fn normalizeIndex(comptime T: type, comptime index: anytype) i64 {
    if (comptime @TypeOf(index) != comptime_int) @compileError(
        "Property<" ++ @typeName(T) ++ "> .index must be a non-negative integer literal, found: " ++
            @typeName(@TypeOf(index)),
    );
    if (comptime index < 0) @compileError(
        "Property<" ++ @typeName(T) ++ "> .index must not be negative; omit the option for a non-indexed property",
    );
    return index;
}

fn normalizeUsage(comptime T: type, comptime usage: anytype) enums.PropertyUsageFlags {
    const UsageT = @TypeOf(usage);
    if (UsageT == enums.PropertyUsageFlags) return usage;
    if (UsageT == @TypeOf(.enum_literal)) {
        const tag = @tagName(usage);
        if (!@hasDecl(enums.PropertyUsageFlags, tag)) {
            @compileError("Property<" ++ @typeName(T) ++ "> has unknown .usage literal '." ++ tag ++
                "'; expected a PropertyUsageFlags value, a named flag preset literal, or an anonymous flag struct");
        }
        return @field(enums.PropertyUsageFlags, tag);
    }
    const info = @typeInfo(UsageT);
    if (info != .@"struct" or info.@"struct".is_tuple or info.@"struct".layout == .@"bitpack") {
        @compileError("Property<" ++ @typeName(T) ++ "> .usage must be a PropertyUsageFlags value, a named usage literal, " ++
            "or an anonymous struct of flags such as .{ .storage = true, .editor = true }; found: " ++ @typeName(UsageT));
    }
    var flags: enums.PropertyUsageFlags = .{};
    inline for (info.@"struct".field_names) |flag| {
        if (std.mem.startsWith(u8, flag, "_")) {
            @compileError("Property<" ++ @typeName(T) ++ "> .usage flag '." ++ flag ++ "' is internal padding and cannot be set");
        }
        if (!@hasField(enums.PropertyUsageFlags, flag)) {
            @compileError("Property<" ++ @typeName(T) ++ "> has unknown .usage flag '." ++ flag ++
                "'; expected a field of enums.PropertyUsageFlags");
        }
        if (@TypeOf(@field(usage, flag)) != bool) {
            @compileError("Property<" ++ @typeName(T) ++ "> .usage flag '." ++ flag ++ "' must be a bool");
        }
        @field(flags, flag) = @field(usage, flag);
    }
    return flags;
}

/// A `.element`/`.key`/`.value` option value is a type, not a value.
fn normalizeContainerType(comptime T: type, comptime option_name: []const u8, comptime value: anytype) type {
    if (comptime @TypeOf(value) != type) @compileError(std.fmt.comptimePrint(
        "Property<{s}> .{s} must be a type naming the container element/side, found: {s}",
        .{ @typeName(T), option_name, @typeName(@TypeOf(value)) },
    ));
    return value;
}

/// Container options are only valid on the matching engine container, and an
/// array element cannot combine with dictionary sides.
fn validateContainerTypes(
    comptime T: type,
    comptime element_type: ?type,
    comptime key_type: ?type,
    comptime value_type: ?type,
) void {
    comptime {
        if (element_type != null and (key_type != null or value_type != null)) @compileError(
            "Property<" ++ @typeName(T) ++ "> cannot combine '.element' with '.key' or '.value'; " ++
                "array properties take '.element' and dictionary properties take '.key'/'.value'",
        );
        if (element_type != null and conversion.engineType(T) != builtins.Array) @compileError(
            "Property<" ++ @typeName(T) ++ "> declares '.element', which requires the property's " ++
                "engine type to be godot.builtins.Array; found: " ++ engineTypeName(T),
        );
        if ((key_type != null or value_type != null) and conversion.engineType(T) != builtins.Dictionary) @compileError(
            "Property<" ++ @typeName(T) ++ "> declares '.key'/'.value', which requires the property's " ++
                "engine type to be godot.builtins.Dictionary; found: " ++ engineTypeName(T),
        );
    }
}

fn engineTypeName(comptime T: type) []const u8 {
    return if (conversion.engineType(T)) |Engine| @typeName(Engine) else "no engine type";
}

/// Validates a container element/side through the conversion layer once the
/// owning class and field name are known.
fn validateContainerSupport(
    comptime T: type,
    comptime field_name: [:0]const u8,
    comptime Value: type,
    comptime option_name: []const u8,
) void {
    conversion.checkSupported(Value, .variant, std.fmt.comptimePrint(
        "Property '{s}.{s}' .{s}",
        .{ @typeName(T), field_name, option_name },
    ));
}

/// Effective element/key/value types for a container property. An explicit
/// option overrides only its own side; the others keep what a declared container
/// type provides, and non-containers resolve from the explicit options alone.
const ContainerSides = union(enum) {
    array: type,
    dictionary: struct { key: type, value: type },
};

/// One merged container side: the explicit option, else the declared side,
/// else untyped `Variant`.
fn containerSide(comptime explicit: ?type, comptime declared: ?type) type {
    if (explicit) |Value| return Value;
    if (declared) |Value| return Value;
    return builtins.Variant;
}

fn effectiveContainerSides(comptime F: type) ?ContainerSides {
    comptime {
        if (property_hint.declaredContainer(F.PropertyFor)) |declared| {
            return switch (declared) {
                .array => |arr| .{ .array = F.element_type orelse arr.element },
                .dictionary => |dict| .{ .dictionary = .{
                    .key = containerSide(F.key_type, dict.key),
                    .value = containerSide(F.value_type, dict.value),
                } },
            };
        }
        if (F.element_type) |Element| return .{ .array = Element };
        if (F.key_type != null or F.value_type != null) {
            return .{ .dictionary = .{
                .key = containerSide(F.key_type, null),
                .value = containerSide(F.value_type, null),
            } };
        }
        return null;
    }
}

fn normalizeVariantType(comptime T: type, comptime variant_type: anytype) interface.VariantType {
    const VariantTypeT = @TypeOf(variant_type);
    const result: interface.VariantType = if (VariantTypeT == interface.VariantType)
        variant_type
    else if (VariantTypeT == @TypeOf(.enum_literal))
        std.meta.stringToEnum(interface.VariantType, @tagName(variant_type)) orelse
            @compileError("Property<" ++ @typeName(T) ++ "> has unknown .type literal '." ++ @tagName(variant_type) ++ "'")
    else
        @compileError("Property<" ++ @typeName(T) ++ "> .type must be an interface.VariantType value or an enum literal such as .object; found: " ++ @typeName(VariantTypeT));
    if (result == .nil or result == .variant_max) {
        @compileError("Property<" ++ @typeName(T) ++ "> .type must be a concrete value type, not ." ++ @tagName(result));
    }
    return result;
}

fn normalizeHint(comptime T: type, comptime hint: anytype) enums.PropertyHint {
    const HintT = @TypeOf(hint);
    if (HintT == enums.PropertyHint) return hint;
    if (HintT == @TypeOf(.enum_literal)) {
        const tag = @tagName(hint);
        return std.meta.stringToEnum(enums.PropertyHint, tag) orelse
            @compileError("Property<" ++ @typeName(T) ++ "> has unknown .hint literal '." ++ tag ++ "'");
    }
    @compileError("Property<" ++ @typeName(T) ++ "> .hint must be a PropertyHint value or an enum literal such as .range; found: " ++ @typeName(HintT));
}

fn normalizeSetMode(comptime T: type, comptime set: anytype) SetMode {
    if (@TypeOf(set) == @TypeOf(.enum_literal)) {
        const tag = @tagName(set);
        if (comptime std.mem.eql(u8, tag, "best_effort")) return .best_effort;
        @compileError("Property<" ++ @typeName(T) ++ "> has unknown .set literal '." ++ tag ++
            "'; expected '.best_effort' or a setter function");
    }
    validateSetterShape(T, set);
    return .custom;
}

fn normalizeDeinitMode(comptime T: type, comptime deinit_hook: anytype) DeinitMode {
    if (@TypeOf(deinit_hook) == @TypeOf(.enum_literal)) {
        const tag = @tagName(deinit_hook);
        if (comptime std.mem.eql(u8, tag, "best_effort")) return .best_effort;
        @compileError("Property<" ++ @typeName(T) ++ "> has unknown .deinit literal '." ++ tag ++
            "'; expected '.best_effort' or a cleanup function");
    }
    validateDeinitShape(T, deinit_hook);
    return .custom;
}

/// `.revert` is `.default` (only for a trivial, comptime-defaulted field) or a
/// borrowed `fn (*const Owner) T` hook; the owner is validated at descriptor
/// collection.
fn normalizeRevertMode(comptime T: type, comptime OptionsT: type, comptime revert: anytype) RevertMode {
    if (@TypeOf(revert) == @TypeOf(.enum_literal)) {
        const tag = @tagName(revert);
        if (comptime !std.mem.eql(u8, tag, "default")) @compileError(
            "Property<" ++ @typeName(T) ++ "> has unknown .revert literal '." ++ tag ++
                "'; expected '.default' or a revert function",
        );
        if (@hasField(OptionsT, "init")) @compileError(
            "Property<" ++ @typeName(T) ++ "> cannot combine '.revert = .default' with the runtime '.init' option; " ++
                "the field's initial value is not known at comptime. Declare a revert function instead.",
        );
        if (comptime requiresExplicitOwnership(T)) @compileError(
            "Property<" ++ @typeName(T) ++ "> '.revert = .default' requires a trivial value type that needs no cleanup; " ++
                "declare a revert function instead",
        );
        conversion.checkReadable(T, .variant, "Property<" ++ @typeName(T) ++ "> '.revert = .default'");
        return .default;
    }
    validateRevertShape(T, revert);
    return .custom;
}

fn isSingleItemPointer(comptime P: type) bool {
    const info = @typeInfo(P);
    return info == .pointer and info.pointer.size == .one;
}

/// Accessor shape checks; the owner is validated separately.
fn validateGetterShape(comptime T: type, comptime get: anytype) void {
    if (@TypeOf(get) == type) @compileError("Property<" ++ @typeName(T) ++ "> .get must be a function, found a type");
    const info = @typeInfo(@TypeOf(get));
    if (info != .@"fn") @compileError("Property<" ++ @typeName(T) ++ "> .get must be a function, found: " ++ @typeName(@TypeOf(get)));
    const fn_info = info.@"fn";
    if (fn_info.is_generic) @compileError("Property<" ++ @typeName(T) ++ "> .get must be a normal runtime function, not a generic one");
    const ReturnT = fn_info.return_type orelse
        @compileError("Property<" ++ @typeName(T) ++ "> .get must return " ++ @typeName(T));
    if (ReturnT != T) {
        @compileError("Property<" ++ @typeName(T) ++ "> .get must return " ++ @typeName(T) ++ ", found: " ++ @typeName(ReturnT));
    }
    if (fn_info.param_types.len != 1) {
        @compileError(std.fmt.comptimePrint(
            "Property<{s}> .get must accept exactly one owner parameter ('*Owner' or '*const Owner'), found {d} parameters",
            .{ @typeName(T), fn_info.param_types.len },
        ));
    }
    const OwnerParam = fn_info.param_types[0].?;
    if (!isSingleItemPointer(OwnerParam)) {
        @compileError("Property<" ++ @typeName(T) ++ "> .get parameter must be a single-item owner pointer " ++
            "('*Owner' or '*const Owner'), found: " ++ @typeName(OwnerParam));
    }
}

/// Accessor shape checks; the owner is validated separately.
fn validateSetterShape(comptime T: type, comptime set: anytype) void {
    if (@TypeOf(set) == type) @compileError("Property<" ++ @typeName(T) ++ "> .set must be a function, found a type");
    const info = @typeInfo(@TypeOf(set));
    if (info != .@"fn") @compileError("Property<" ++ @typeName(T) ++ "> .set must be a function, found: " ++ @typeName(@TypeOf(set)));
    const fn_info = info.@"fn";
    if (fn_info.is_generic) @compileError("Property<" ++ @typeName(T) ++ "> .set must be a normal runtime function, not a generic one");
    const ReturnT = fn_info.return_type orelse
        @compileError("Property<" ++ @typeName(T) ++ "> .set must return void");
    if (ReturnT != void) {
        @compileError("Property<" ++ @typeName(T) ++ "> .set must return void, found: " ++ @typeName(ReturnT));
    }
    if (fn_info.param_types.len != 2) {
        @compileError(std.fmt.comptimePrint(
            "Property<{s}> .set must accept exactly two parameters ('*Owner' and '{s}'), found {d} parameters",
            .{ @typeName(T), @typeName(T), fn_info.param_types.len },
        ));
    }
    const OwnerParam = fn_info.param_types[0].?;
    if (!isSingleItemPointer(OwnerParam)) {
        @compileError("Property<" ++ @typeName(T) ++ "> .set first parameter must be '*Owner', found: " ++ @typeName(OwnerParam));
    }
    const ValueParam = fn_info.param_types[1].?;
    if (ValueParam != T) {
        @compileError("Property<" ++ @typeName(T) ++ "> .set second parameter must be " ++ @typeName(T) ++ ", found: " ++ @typeName(ValueParam));
    }
}

/// Deinit shape check; the owner is validated separately.
fn validateDeinitShape(comptime T: type, comptime deinit_hook: anytype) void {
    if (@TypeOf(deinit_hook) == type) @compileError("Property<" ++ @typeName(T) ++ "> .deinit must be a function, found a type");
    const info = @typeInfo(@TypeOf(deinit_hook));
    if (info != .@"fn") @compileError("Property<" ++ @typeName(T) ++ "> .deinit must be a function, found: " ++ @typeName(@TypeOf(deinit_hook)));
    const fn_info = info.@"fn";
    if (fn_info.is_generic) @compileError("Property<" ++ @typeName(T) ++ "> .deinit must be a normal runtime function, not a generic one");
    const ReturnT = fn_info.return_type orelse
        @compileError("Property<" ++ @typeName(T) ++ "> .deinit must return void");
    if (ReturnT != void) {
        @compileError("Property<" ++ @typeName(T) ++ "> .deinit must return void, found: " ++ @typeName(ReturnT));
    }
    if (fn_info.param_types.len != 2) {
        @compileError(std.fmt.comptimePrint(
            "Property<{s}> .deinit must accept exactly two parameters ('*Owner' and '*{s}'), found {d} parameters",
            .{ @typeName(T), @typeName(T), fn_info.param_types.len },
        ));
    }
    const OwnerParam = fn_info.param_types[0].?;
    if (!isSingleItemPointer(OwnerParam)) {
        @compileError("Property<" ++ @typeName(T) ++ "> .deinit first parameter must be a single-item owner pointer " ++
            "(a '*Owner'), found: " ++ @typeName(OwnerParam));
    }
    const ValueParam = fn_info.param_types[1].?;
    if (ValueParam != *T) {
        @compileError("Property<" ++ @typeName(T) ++ "> .deinit second parameter must be '*" ++ @typeName(T) ++ "', found: " ++ @typeName(ValueParam));
    }
}

/// Revert-hook shape: a borrowed `fn (*const Owner) T`; the owner pointer is
/// validated at descriptor collection.
fn validateRevertShape(comptime T: type, comptime revert: anytype) void {
    if (@TypeOf(revert) == type) @compileError(
        "Property<" ++ @typeName(T) ++ "> .revert must be '.default' or a revert function, found a type",
    );
    const info = @typeInfo(@TypeOf(revert));
    if (info != .@"fn") @compileError(
        "Property<" ++ @typeName(T) ++ "> .revert must be '.default' or a revert function, found: " ++
            @typeName(@TypeOf(revert)),
    );
    const fn_info = info.@"fn";
    if (fn_info.is_generic) @compileError(
        "Property<" ++ @typeName(T) ++ "> .revert must be a normal runtime function, not a generic one",
    );
    const ReturnT = fn_info.return_type orelse
        @compileError("Property<" ++ @typeName(T) ++ "> .revert must return " ++ @typeName(T));
    if (ReturnT != T) @compileError(
        "Property<" ++ @typeName(T) ++ "> .revert must return " ++ @typeName(T) ++ ", found: " ++ @typeName(ReturnT),
    );
    if (fn_info.param_types.len != 1) @compileError(std.fmt.comptimePrint(
        "Property<{s}> .revert must accept exactly one owner parameter ('*const Owner'), found {d} parameters",
        .{ @typeName(T), fn_info.param_types.len },
    ));
    const OwnerParam = fn_info.param_types[0].?;
    if (!isSingleItemPointer(OwnerParam)) @compileError(
        "Property<" ++ @typeName(T) ++ "> .revert parameter must be a single-item owner pointer " ++
            "('*const Owner'), found: " ++ @typeName(OwnerParam),
    );
}

/// Validates an `.init` option at declaration time.
fn validateInitializerShape(comptime T: type, comptime initializer: anytype) void {
    if (@TypeOf(initializer) != type) @compileError(
        "Property<" ++ @typeName(T) ++ "> .init must be a type produced by Init(T, func, args), found: " ++
            @typeName(@TypeOf(initializer)),
    );
    const InitializerT = initializer;
    comptime if (@typeInfo(InitializerT) != .@"struct") @compileError(
        "Property<" ++ @typeName(T) ++ "> .init must be a type produced by Init(T, func, args), found: " ++
            @typeName(InitializerT),
    );
    if (!init_mod.isInit(InitializerT)) @compileError(
        "Property<" ++ @typeName(T) ++ "> .init must be a type produced by Init(T, func, args), found: " ++
            @typeName(InitializerT),
    );
    if (InitializerT.InitFor != T) @compileError(
        "Property<" ++ @typeName(T) ++ "> .init must be produced by Init(" ++ @typeName(T) ++ ", func, args); " ++
            "found InitFor " ++ @typeName(InitializerT.InitFor),
    );
}

fn RequirePropertyField(comptime Owner: type, comptime field_name: [:0]const u8) type {
    const info = @typeInfo(Owner);
    if (info != .@"struct") @compileError("Expected struct type, found: " ++ @typeName(Owner));
    if (!@hasField(Owner, field_name)) {
        @compileError("'" ++ @typeName(Owner) ++ "' has no field named '" ++ field_name ++ "'");
    }
    const F = @FieldType(Owner, field_name);
    if (!isPropertyField(F)) {
        @compileError("'" ++ @typeName(Owner) ++ "' field '" ++ field_name ++ "' is not a Property field; " ++
            "declare it as godot.annotations.Property(T, .{ ... })");
    }
    return F;
}

fn validateGetterOwner(comptime Owner: type, comptime field_name: [:0]const u8, comptime Value: type) void {
    const F = @FieldType(Owner, field_name);
    const OwnerParam = @typeInfo(@TypeOf(@field(F.options, "get"))).@"fn".param_types[0].?;
    if (!reflect.isSelfPtrType(Owner, OwnerParam)) {
        @compileError("Property<" ++ @typeName(Value) ++ "> .get for field '" ++ field_name ++ "' on '" ++ @typeName(Owner) ++
            "' must accept '*" ++ @typeName(Owner) ++ "' or '*const " ++ @typeName(Owner) ++ "', found: " ++ @typeName(OwnerParam));
    }
}

fn validateSetterOwner(comptime Owner: type, comptime field_name: [:0]const u8) void {
    const F = @FieldType(Owner, field_name);
    const OwnerParam = @typeInfo(@TypeOf(@field(F.options, "set"))).@"fn".param_types[0].?;
    if (OwnerParam != *Owner) {
        @compileError("Property<" ++ @typeName(F.PropertyFor) ++ "> .set for field '" ++ field_name ++ "' on '" ++ @typeName(Owner) ++
            "' must accept '*" ++ @typeName(Owner) ++ "', found: " ++ @typeName(OwnerParam));
    }
}

fn validateDeinitOwner(comptime Owner: type, comptime field_name: [:0]const u8) void {
    const F = @FieldType(Owner, field_name);
    const fn_info = @typeInfo(@TypeOf(@field(F.options, "deinit"))).@"fn";
    const OwnerParam = fn_info.param_types[0].?;
    if (OwnerParam != *Owner) {
        @compileError("Property<" ++ @typeName(F.PropertyFor) ++ "> .deinit for field '" ++ field_name ++ "' on '" ++ @typeName(Owner) ++
            "' must accept '*" ++ @typeName(Owner) ++ "' as its first parameter, found: " ++ @typeName(OwnerParam));
    }
    const ValueParam = fn_info.param_types[1].?;
    if (ValueParam != *F.PropertyFor) {
        @compileError("Property<" ++ @typeName(F.PropertyFor) ++ "> .deinit for field '" ++ field_name ++ "' on '" ++ @typeName(Owner) ++
            "' must accept '*" ++ @typeName(F.PropertyFor) ++ "' as its second parameter, found: " ++ @typeName(ValueParam));
    }
}

fn validateRevertOwner(comptime Owner: type, comptime field_name: [:0]const u8) void {
    const F = @FieldType(Owner, field_name);
    const OwnerParam = @typeInfo(@TypeOf(@field(F.options, "revert"))).@"fn".param_types[0].?;
    if (OwnerParam != *const Owner) {
        @compileError("Property<" ++ @typeName(F.PropertyFor) ++ "> .revert for field '" ++ field_name ++ "' on '" ++ @typeName(Owner) ++
            "' must accept '*const " ++ @typeName(Owner) ++ "', found: " ++ @typeName(OwnerParam));
    }
}

/// `.revert = .default` materializes the declaring field's comptime default, so
/// the field must have one; a runtime `.init` option already failed at
/// declaration time.
fn validateDefaultRevert(comptime Owner: type, comptime field_name: [:0]const u8) void {
    const F = @FieldType(Owner, field_name);
    if (comptime F.revert_mode != .default) return;
    if (comptime wrapperDefaultValue(Owner, field_name) == null) @compileError(std.fmt.comptimePrint(
        "Property '{s}.{s}' declares '.revert = .default', but the field has no comptime default value. " ++
            "Initialize it with '= .init(...)' or declare a revert function.",
        .{ @typeName(Owner), field_name },
    ));
}

/// The wrapper default of one class field, or null when the field has none.
fn wrapperDefaultValue(comptime Owner: type, comptime field_name: [:0]const u8) ?@FieldType(Owner, field_name) {
    comptime {
        const info = @typeInfo(Owner).@"struct";
        for (info.field_names, info.field_attrs, info.field_types) |name, attr, F| {
            if (std.mem.eql(u8, name, field_name)) return attr.defaultValue(F);
        }
        return null;
    }
}

fn descriptorFor(comptime T: type, comptime field_name: [:0]const u8) PropertyDescriptor {
    const F = @FieldType(T, field_name);
    // Conversion capabilities follow the field's surface: every declared
    // property is read by a getter, a writable one is decoded into storage, and
    // a `.best_effort` lifecycle releases the stored value.
    const Value = F.PropertyFor;
    const context = comptime std.fmt.comptimePrint(
        "Property '{s}.{s}'",
        .{ @typeName(T), field_name },
    );
    conversion.checkReadable(Value, .variant, context);
    if (comptime !F.read_only) conversion.checkWritable(Value, .variant, context);
    if (comptime F.deinit_mode == .best_effort) conversion.checkCleanable(Value, context);
    // Accessor shapes become checkable only once the owner type is known.
    if (comptime hasCustomGetter(F)) validateGetterOwner(T, field_name, F.PropertyFor);
    if (comptime hasCustomSetter(F)) validateSetterOwner(T, field_name);
    if (comptime hasCustomDeinit(F)) validateDeinitOwner(T, field_name);
    if (comptime hasCustomRevert(F)) validateRevertOwner(T, field_name);
    if (comptime F.revert_mode == .default) validateDefaultRevert(T, field_name);
    // Container element/side types go through conversion like the property
    // value itself; the owner names the failing field. Explicit options and
    // declared container types merge per side.
    if (comptime effectiveContainerSides(F)) |sides| {
        switch (sides) {
            .array => |Element| validateContainerSupport(T, field_name, Element, "element"),
            .dictionary => |dict| {
                validateContainerSupport(T, field_name, dict.key, "key");
                validateContainerSupport(T, field_name, dict.value, "value");
            },
        }
    }
    return comptime blk: {
        const OptionsT = @TypeOf(F.options);
        const explicit_hint = @hasField(OptionsT, "hint") or @hasField(OptionsT, "hint_string");
        var usage = F.usage;
        var hint = F.hint;
        var hint_string = F.hint_string;
        var class_name: ?[:0]const u8 = null;
        if (!explicit_hint) {
            if (effectiveContainerSides(F)) |sides| {
                switch (sides) {
                    .array => |Element| {
                        if (property_hint.resolveArray(T, Element)) |resolved| {
                            hint = resolved.hint;
                            hint_string = resolved.hint_string;
                        }
                    },
                    .dictionary => |dict| {
                        if (property_hint.resolveDictionary(T, dict.key, dict.value)) |resolved| {
                            hint = resolved.hint;
                            hint_string = resolved.hint_string;
                        }
                    },
                }
            } else if (property_hint.resolveConverted(T, F.PropertyFor)) |resolved| {
                hint = resolved.hint;
                hint_string = resolved.hint_string;
                class_name = resolved.class_name;
            } else if (property_hint.resolve(T, F.PropertyFor)) |resolved| {
                hint = resolved.hint;
                hint_string = resolved.hint_string;
                class_name = resolved.class_name;
            }
            if (constants.findEnumName(T, F.PropertyFor)) |registered| {
                class_name = std.fmt.comptimePrint("{s}.{s}", .{ reflect.className(T), registered.name });
                if (usageBits(usage) != 0) {
                    if (registered.is_bitfield) {
                        usage.class_is_bitfield = true;
                    } else {
                        usage.class_is_enum = true;
                    }
                }
            }
        }
        break :blk .{
            .field_name = field_name,
            .godot_name = F.name orelse defaultGodotName(field_name),
            .value_type = F.PropertyFor,
            .usage = usage,
            .hint = hint,
            .hint_string = hint_string,
            .class_name = class_name,
            .type = F.variant_type,
            .index = F.index,
            .revert_mode = F.revert_mode,
        };
    };
}

fn defaultGodotName(comptime field_name: [:0]const u8) [:0]const u8 {
    return naming.comptimeConvert(.godot, .property, field_name);
}

pub fn usageBits(comptime flags: enums.PropertyUsageFlags) u32 {
    return @bitCast(flags);
}

const std = @import("std");

const bindings = @import("bindings");
const interface = bindings.interface;
const naming = @import("naming");

const builtins = @import("../builtins/builtins.zig");
const conversion = @import("../conversion.zig");
const enums = @import("../enums.zig");
const ownership = @import("../ownership.zig");
const reflect = @import("../reflect/reflect.zig");
const constants = @import("constants.zig");
const init_mod = @import("init.zig");
const marker_kind = @import("marker.zig");
const property_hint = @import("property_hint.zig");
