//! Compile-only coverage for the static ClassDB property backend: generated
//! accessor entries, static property metadata construction, `PropertyGroups`
//! order, and the `.index` option.
//!
//! The registration functions construct engine `StringName`/`String` values and
//! dispatch ClassDB calls, so the functions below are analyzed, never executed.
//! The `.best_effort` cleanup test is the exception: its converter engine is a
//! scalar, so release delegation runs without engine calls.

const Mode = enum(u32) {
    idle = 0,
    running = 1,
};

const Flags = bitpack struct(u32) {
    enabled: bool = false,
    visible: bool = false,
    padding0: u30 = 0,
};

// The fixture classes below are compile-only: they are never registered or
// instantiated. Owned fields (String, StringName, `ownership.Ref`) are
// initialized with `undefined` or an empty `Ref` only so the best-effort setter
// ownership paths and the opt-in `annotations.deinitPropertyFields` cleanup are
// analyzed; those values are never read or released at runtime.

/// Converter whose declared type owns storage: the property setter takes the
/// owned decode and hands its ownership to the field.
var owned_value_deinits: usize = 0;

const OwnedValue = struct {
    value: i32,

    pub const GodotConversion = godot.annotations.Conversion(.{
        .engine = i32,
        .to_engine = toEngine,
        .take_to_engine = takeToEngine,
        .from_engine = fromEngine,
        .cleanup = deinit,
    });

    fn toEngine(self: *const OwnedValue) i32 {
        return self.value;
    }

    fn takeToEngine(self: *OwnedValue) i32 {
        return self.value;
    }

    fn fromEngine(value: i32) OwnedValue {
        return .{ .value = value };
    }

    pub fn deinit(self: *OwnedValue) void {
        _ = self;
        owned_value_deinits += 1;
    }
};

/// Hidden property storing an owning converter: the accessor decodes with the
/// owned intent, the getter only encodes the borrowed field value. Compile-only.
const OwnedValueNode = struct {
    pub const Extends = classes.core.Node;
    base: annotations.Base(Extends) = .{},
    value: annotations.Property(OwnedValue, .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.{ .value = 0 }),
};

/// Converter with a custom-named `.cleanup` hook: releasing a stored value runs
/// the marker hook, never a same-named `deinit` member.
var clear_count: usize = 0;
var decoy_deinit_count: usize = 0;

const ClearValue = struct {
    payload: i32,

    pub const GodotConversion = godot.annotations.Conversion(.{
        .engine = i32,
        .to_engine = toEngine,
        .from_engine = fromEngine,
        .cleanup = clear,
    });

    fn toEngine(self: *const ClearValue) i32 {
        return self.payload;
    }

    fn fromEngine(payload: i32) ClearValue {
        return .{ .payload = payload };
    }

    fn clear(self: *ClearValue) void {
        _ = self;
        clear_count += 1;
    }

    /// Decoy: the framework must use the marker's `.cleanup`, not this name.
    pub fn deinit(self: *ClearValue) void {
        _ = self;
        decoy_deinit_count += 1;
    }
};

/// Best-effort property over a converter with a custom cleanup hook. The scalar
/// engine keeps the release path runtime-safe.
const ClearedNode = struct {
    value: annotations.Property(ClearValue, .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.{ .payload = 0 }),
};

/// Readable-only converter: a read-only property requires `.to_engine` and must
/// not require the writable decode or cleanup hooks.
const ReadOnlyNumber = struct {
    payload: i32,

    pub const GodotConversion = godot.annotations.Conversion(.{
        .engine = i32,
        .to_engine = toEngine,
    });

    fn toEngine(self: *const ReadOnlyNumber) i32 {
        return self.payload;
    }
};

const ReadOnlyNode = struct {
    value: annotations.Property(ReadOnlyNumber, .{
        .usage = .none,
        .read_only = true,
    }) = .init(.{ .payload = 0 }),
};

/// Extension class over an engine `RefCounted` base: opt-in class cleanup must
/// release the owned builtin field of a refcounted extension class.
const TestRefCounted = struct {
    pub const Extends = classes.core.RefCounted;
    base: annotations.Base(Extends) = .{},
    name: annotations.Property(builtins.StringName, .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
};

/// Covers every supported descriptor shape on a real engine base.
const TestNode = struct {
    pub const Extends = classes.core.Node;
    base: annotations.Base(Extends) = .{},

    // Usage presets, hints, and every supported value-type family.
    health: annotations.Property(i32, .{
        .usage = .exported,
        .hint = .range,
        .hint_string = "0,100",
    }) = .init(100),
    speed: annotations.Property(f32, .{ .usage = .default }) = .init(1),
    hidden: annotations.Property(u32, .{ .usage = .none }) = .init(0),
    position: annotations.Property(builtins.Vector2, .{ .usage = .exported }) = .init(.zero),
    alias: annotations.Property(u32, .{ .usage = .exported, .name = "HealthBar" }) = .init(0),
    label: annotations.Property(builtins.String, .{
        .usage = .exported,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    tag: annotations.Property(builtins.StringName, .{
        .usage = .default,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    mode: annotations.Property(Mode, .{ .usage = .exported }) = .init(.idle),
    flags: annotations.Property(Flags, .{ .usage = .exported }) = .init(.{}),
    target: annotations.Property(?*classes.core.Node, .{ .usage = .exported }) = .init(null),
    resource: annotations.Property(godot.ownership.Ref(classes.core.Resource), .{
        .usage = .exported,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.init(null)),
    owner_node: annotations.Property(*const classes.core.Node, .{ .usage = .none }) = .init(undefined),
    optional_ref: annotations.Property(godot.ownership.Ref(classes.core.RefCounted), .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.init(null)),
    extension_ref: annotations.Property(godot.ownership.Ref(TestRefCounted), .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.init(null)),

    // Accessor variants.
    cur: annotations.Property(i32, .{
        .usage = .exported,
        .get = getCur,
        .set = setCur,
    }) = .init(0),
    ratio: annotations.Property(f32, .{
        .usage = .default,
        .get = getRatio,
    }) = .init(1),
    pending: annotations.Property(u32, .{ .usage = .none, .set = setPending }) = .init(0),

    // Custom `.deinit` cleanup hook: called with the owner and a pointer to the
    // stored value by the opt-in `annotations.deinitPropertyFields` call in the
    // free-instance path, independently of the best-effort setter ownership
    // policy.
    hooked: annotations.Property(builtins.StringName, .{
        .usage = .none,
        .set = .best_effort,
        .deinit = deinitHooked,
    }) = .init(undefined),

    fn getCur(self: *@This()) i32 {
        return self.cur.value;
    }

    fn setCur(self: *@This(), value: i32) void {
        self.cur.value = value;
    }

    fn getRatio(self: *const @This()) f32 {
        return self.ratio.value;
    }

    fn setPending(self: *@This(), value: u32) void {
        self.pending.value = value;
    }

    fn deinitHooked(self: *@This(), value: *builtins.StringName) void {
        _ = self;
        value.deinit();
    }
};

/// A class whose only property is hidden: accessors and the static property are
/// still registered, but its usage keeps it out of the visible property list.
const HiddenOnly = struct {
    pub const Extends = classes.core.Node;
    base: annotations.Base(Extends) = .{},
    secret: annotations.Property(u32, .{ .usage = .none }) = .init(0),
};

// `PropertyGroups` fixture: the registration order interleaves two section
// headers with two visible fields, in marker order. The hidden field is absent
// from the layout but still validated and registered. The sections exercise the
// prefix and explicit-depth options; compile-only, like the other fixtures below.
const TestGrouped = struct {
    pub const Extends = classes.core.Node;
    pub const Groups = annotations.PropertyGroups(.{
        .{
            .name = "Combat",
            .prefix = "combat/",
            .fields = .{"health"},
            .groups = .{
                .{ .name = "Vitals", .prefix = "vitals/", .depth = 2, .fields = .{"stamina"} },
            },
        },
    });

    base: annotations.Base(Extends) = .{},
    health: annotations.Property(i32, .{
        .usage = .exported,
        .name = "combat/health",
    }) = .init(100),
    stamina: annotations.Property(f32, .{
        .usage = .exported,
        .name = "vitals/stamina",
    }) = .init(50),
    secret: annotations.Property(u32, .{ .usage = .none }) = .init(0),
};

/// Indexed properties: a fixed engine index selects the indexed registration
/// path and the accessors take an index argument. The read-only indexed field
/// registers a getter only.
const IndexedNode = struct {
    pub const Extends = classes.core.Node;
    base: annotations.Base(Extends) = .{},

    plain: annotations.Property(u32, .{ .usage = .exported }) = .init(1),
    indexed: annotations.Property(i32, .{
        .usage = .exported,
        .index = 2,
    }) = .init(2),
    strings: annotations.Property(builtins.String, .{
        .usage = .exported,
        .index = 4,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    sealed: annotations.Property(u32, .{
        .usage = .exported,
        .index = 7,
        .read_only = true,
    }) = .init(5),
};

/// Property-only class that also declares a method, a signal, and a constant:
/// the namespace validation accepts the distinct names and the registration
/// runs all three class surfaces through one post-registration callback.
const MixedSurface = struct {
    pub const Extends = classes.core.Node;
    base: annotations.Base(Extends) = .{},

    health: annotations.Property(i32, .{ .usage = .exported }) = .init(100),

    pub const Pinged = annotations.Signal("pinged", .{});
    pub const ClassConstants = annotations.Constants(struct {
        pub const MAX_HEALTH: i32 = 100;
    }, .{});
    pub const RegMethods = annotations.Methods(.{
        annotations.Method(.ping, .{}),
    });

    pub fn ping(self: *@This()) void {
        _ = self;
    }
};

/// Typed container properties: the accessor decode takes ownership of the
/// engine container and the static metadata keeps the annotation-derived hint.
const ContainerNode = struct {
    pub const Extends = classes.core.Node;
    base: annotations.Base(Extends) = .{},
    numbers: annotations.Property(builtins.Array, .{
        .usage = .exported,
        .element = i32,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    lookup: annotations.Property(builtins.Dictionary, .{
        .usage = .exported,
        .key = builtins.String,
        .value = i32,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
};

const NoProperties = struct {
    pub const Extends = classes.core.Node;
    base: annotations.Base(Extends) = .{},
    value: u32 = 0,
};

/// Revert callbacks are class-level instance callbacks: one field materializes
/// the comptime default, the other calls an explicit hook. Compile-only.
const RevertNode = struct {
    pub const Extends = classes.core.Node;
    base: annotations.Base(Extends) = .{},
    health: annotations.Property(i32, .{
        .usage = .exported,
        .revert = .default,
    }) = .init(100),
    mana: annotations.Property(i32, .{
        .usage = .exported,
        .revert = revertMana,
    }) = .init(50),

    fn revertMana(owner: *const @This()) i32 {
        return owner.health.value;
    }
};

const VariantOverrideOwner = struct {
    value: annotations.Property(u32, .{ .usage = .none, .type = .string }) = .init(0),
    automatic: annotations.Property(u32, .{ .usage = .none }) = .init(0),
};

fn check(comptime condition: bool, comptime message: []const u8) void {
    if (!condition) @compileError("registration property tests: " ++ message);
}

/// Test-side equivalent of the backend's private `requiredVariantType`: an
/// explicit `.type` override wins, otherwise the declared value type is mapped
/// through `conversion.variantType`.
fn effectiveVariantType(comptime desc: annotations.property.PropertyDescriptor) interface.VariantType {
    if (desc.type) |variant_type| return variant_type;
    return conversion.variantType(desc.value_type) orelse
        @compileError(std.fmt.comptimePrint(
            "Property '{s}' has no Variant type for declared type '{s}'.",
            .{ desc.field_name, @typeName(desc.value_type) },
        ));
}

fn visibleDescriptorCount(comptime T: type) usize {
    var count: usize = 0;
    for (annotations.property.descriptors(T)) |desc| {
        if (annotations.property.usageBits(desc.usage) != 0) count += 1;
    }
    return count;
}

fn checkDescriptor(
    comptime desc: annotations.property.PropertyDescriptor,
    comptime field_name: []const u8,
    comptime godot_name: []const u8,
    comptime expected_type: interface.VariantType,
) void {
    check(std.mem.eql(u8, desc.field_name, field_name), "unexpected property field name for '" ++ field_name ++ "'");
    check(std.mem.eql(u8, desc.godot_name, godot_name), "unexpected engine property name for '" ++ field_name ++ "'");
    check(
        effectiveVariantType(desc) == expected_type,
        "unexpected Variant type for property '" ++ field_name ++ "'",
    );
}

fn checkDescriptors() void {
    @setEvalBranchQuota(500_000);

    check(registration_property.hasPropertyFields(TestNode), "a class with Property fields must report them");
    check(registration_property.hasPropertyFields(HiddenOnly), "a class with only hidden Property fields still declares properties");
    check(!registration_property.hasPropertyFields(NoProperties), "a class without Property fields must report none");

    // Descriptor table built once: each `Property` wrapper construction runs
    // option normalization at comptime, and repeating it per check would blow
    // the branch quota for larger fixture classes.
    const descs = comptime annotations.property.descriptors(TestNode);
    checkDescriptor(descs[0], "health", "health", .int);
    checkDescriptor(descs[1], "speed", "speed", .float);
    checkDescriptor(descs[2], "hidden", "hidden", .int);
    checkDescriptor(descs[3], "position", "position", .vector2);
    checkDescriptor(descs[4], "alias", "HealthBar", .int);
    checkDescriptor(descs[5], "label", "label", .string);
    checkDescriptor(descs[6], "tag", "tag", .string_name);
    checkDescriptor(descs[7], "mode", "mode", .int);
    checkDescriptor(descs[8], "flags", "flags", .int);
    checkDescriptor(descs[9], "target", "target", .object);
    checkDescriptor(descs[10], "resource", "resource", .object);
    // `Ref(Resource)` is an object property whose hint and class name come from
    // its conversion engine representation.
    check(descs[10].hint == enums.PropertyHint.resource_type, "Ref(Resource) must use the resource picker hint");
    check(std.mem.eql(u8, descs[10].hint_string, "Resource"), "Ref(Resource) hint string");
    check(descs[10].class_name != null and std.mem.eql(u8, descs[10].class_name.?, "Resource"), "Ref(Resource) class name");
    checkDescriptor(descs[11], "owner_node", "owner_node", .object);
    checkDescriptor(descs[12], "optional_ref", "optional_ref", .object);
    checkDescriptor(descs[13], "extension_ref", "extension_ref", .object);
    checkDescriptor(descs[14], "cur", "cur", .int);
    checkDescriptor(descs[15], "ratio", "ratio", .float);
    checkDescriptor(descs[16], "pending", "pending", .int);
    checkDescriptor(descs[17], "hooked", "hooked", .string_name);

    check(std.mem.eql(u8, reflect.classNameOf(?*classes.core.Node), "Node"), "engine Node property class name");
    check(std.mem.eql(u8, reflect.classNameOf(?*classes.core.Resource), "Resource"), "engine Resource property class name");
    check(std.mem.eql(u8, reflect.classNameOf(*TestRefCounted), "TestRefCounted"), "extension property class name");
    check(reflect.classNameOf(f32).len == 0, "non-object properties have an empty class name");

    const overrides = annotations.property.descriptors(VariantOverrideOwner);
    check(overrides[0].type == .string, ".type override must be preserved");
    check(overrides[1].type == null, "automatic Variant type must stay null");
    check(effectiveVariantType(overrides[0]) == .string, "type override must win");
    check(effectiveVariantType(overrides[1]) == .int, "automatic Variant type must fall back to typeFor");

    // Typed containers: hint metadata comes from the annotation layer and the
    // backend keeps it as-is, with the engine container's (empty) class name.
    const containers = comptime annotations.property.descriptors(ContainerNode);
    check(containers[0].hint == enums.PropertyHint.array_type, "Array property must list the Array hint");
    check(std.mem.eql(u8, containers[0].hint_string, "2/0:"), "Array property hint string");
    check(containers[0].class_name == null, "Array property must not derive a class name");
    check(effectiveVariantType(containers[0]) == .array, "Array property must keep the array Variant type");
    check(containers[1].hint == enums.PropertyHint.dictionary_type, "Dictionary property must list the Dictionary hint");
    check(std.mem.eql(u8, containers[1].hint_string, "4/0:;2/0:"), "Dictionary property hint string");
    check(containers[1].class_name == null, "Dictionary property must not derive a class name");
    check(effectiveVariantType(containers[1]) == .dictionary, "Dictionary property must keep the dictionary Variant type");
    check(std.mem.eql(u8, conversion.engineClassName(builtins.Array), ""), "Array properties must keep the backend's empty class name");
    check(std.mem.eql(u8, conversion.engineClassName(builtins.Dictionary), ""), "Dictionary properties must keep the backend's empty class name");
}

fn checkLayout() void {
    // Without a marker the property entry order is visible field declaration
    // order; hidden fields stay out of the list but are registered separately.
    const plain = comptime annotations.property.layout(IndexedNode);
    check(plain.len == 4, "a no-marker layout lists the visible fields only");
    switch (plain[0]) {
        .field => |index| check(index == 0, "no-marker layout must follow field declaration order (1)"),
        .section => @compileError("registration property tests: expected a field entry"),
    }
    switch (plain[1]) {
        .field => |index| check(index == 1, "no-marker layout must follow field declaration order (2)"),
        .section => @compileError("registration property tests: expected a field entry"),
    }
    switch (plain[2]) {
        .field => |index| check(index == 2, "no-marker layout must follow field declaration order (3)"),
        .section => @compileError("registration property tests: expected a field entry"),
    }
    switch (plain[3]) {
        .field => |index| check(index == 3, "no-marker layout must follow field declaration order (4)"),
        .section => @compileError("registration property tests: expected a field entry"),
    }
    check(visibleDescriptorCount(IndexedNode) == plain.len, "the no-marker layout length must equal the visible field count");

    // With a marker the layout interleaves sections and fields depth-first.
    const grouped = comptime annotations.property.layout(TestGrouped);
    check(grouped.len == 4, "section headers count as layout entries");
    switch (grouped[0]) {
        .section => |section| {
            check(section.depth == 0, "top-level group depth must be 0");
            check(std.mem.eql(u8, section.name, "Combat"), "top-level group name");
            check(std.mem.eql(u8, section.prefix, "combat/"), "top-level group prefix");
            check(!section.is_subgroup, "top-level group must not be a subgroup");
        },
        .field => @compileError("registration property tests: expected a group first"),
    }
    switch (grouped[1]) {
        .field => |index| check(index == 0, "first section emits its health field"),
        .section => @compileError("registration property tests: expected the health field"),
    }
    switch (grouped[2]) {
        .section => |section| {
            check(section.depth == 2, "explicit subgroup depth must override the nesting depth");
            check(std.mem.eql(u8, section.name, "Vitals"), "subgroup name");
            check(std.mem.eql(u8, section.prefix, "vitals/"), "subgroup prefix");
            check(section.is_subgroup, "nested group must be a subgroup");
        },
        .field => @compileError("registration property tests: expected the subgroup entry"),
    }
    switch (grouped[3]) {
        .field => |index| check(index == 1, "nested section emits its stamina field"),
        .section => @compileError("registration property tests: expected the stamina field"),
    }

    // Engine group hint string: slice 0 is the field-name prefix, slice 1 the
    // inspector indent depth; either part is omitted when empty/zero.
    check(std.mem.eql(u8, registration_property.sectionPrefix(.{
        .name = "Combat",
        .depth = 0,
        .prefix = "",
        .is_subgroup = false,
    }), ""), "plain top-level group prefix");
    check(std.mem.eql(u8, registration_property.sectionPrefix(.{
        .name = "Live",
        .depth = 0,
        .prefix = "live/",
        .is_subgroup = false,
    }), "live/"), "prefixed top-level group prefix");
    check(std.mem.eql(u8, registration_property.sectionPrefix(.{
        .name = "Vitals",
        .depth = 1,
        .prefix = "",
        .is_subgroup = true,
    }), ",1"), "depth-only subgroup prefix");
    check(std.mem.eql(u8, registration_property.sectionPrefix(.{
        .name = "Crit",
        .depth = 2,
        .prefix = "crit/",
        .is_subgroup = true,
    }), "crit/,2"), "prefixed subgroup prefix");
}

fn checkRegistrationAnalysis() void {
    var class_name: builtins.StringName = undefined;
    inline for (.{
        TestNode,
        HiddenOnly,
        TestGrouped,
        IndexedNode,
        MixedSurface,
        ContainerNode,
        ReadOnlyNode,
        ClearedNode,
        OwnedValueNode,
        TestRefCounted,
        RevertNode,
        VariantOverrideOwner,
        NoProperties,
    }) |T| {
        _ = registration_property.hasPropertyFields(T);
        // Compile-only analysis of the static backend: generated accessors were
        // registered before the properties, and both dispatchers need an
        // initialized engine.
        registration_property.registerAccessors(T, null, &class_name);
        registration_property.registerProperties(T, null, &class_name);
    }

    // Namespace conflicts are a class-level preflight in `member_names.zig`,
    // invoked by `classdb.postRegistrationCallback`; this module only analyzes
    // the property family's registration.
}

/// Revert callbacks: the name table is engine-free, while the two callbacks need
/// an engine StringName/Variant at runtime. Analyze the callback bodies, never
/// execute them.
fn checkRevertCallbacks() void {
    @setEvalBranchQuota(500_000);
    check(registration_property.hasRevertFields(RevertNode), "a class with `.revert` fields must report them");
    check(!registration_property.hasRevertFields(TestNode), "a class without `.revert` fields must report none");
    check(!registration_property.hasRevertFields(NoProperties), "a class without Property fields has no reverts");

    // Callback selection belongs to the property backend: the pair is null for a
    // class with no revert fields and carries both callbacks otherwise. `Registry`
    // only composes it into the creation info.
    const revert = registration_property.revertCallbacks(RevertNode);
    check(@TypeOf(revert) == registration_property.RevertCallbacks, "revertCallbacks returns the RevertCallbacks pair");
    check(revert.can_revert != null and revert.get_revert != null, "a class with `.revert` fields exposes both callbacks");
    const no_revert = registration_property.revertCallbacks(TestNode);
    check(no_revert.can_revert == null and no_revert.get_revert == null, "a class without `.revert` fields exposes no callbacks");

    const revert_fields = annotations.property.findRevertFields(RevertNode);
    check(revert_fields.len == 2, "registration revert field count");
    check(std.mem.eql(u8, revert_fields[0].godot_name, "health"), "registration revert engine name 1");
    check(std.mem.eql(u8, revert_fields[1].godot_name, "mana"), "registration revert engine name 2");

    // Engine-free callback core: the borrowed value the get-revert adapter copies
    // into the engine-owned Variant.
    var node: RevertNode = .{};
    node.health.value = 7;
    check(annotations.property.revertValue(RevertNode, "health", &node) == 100, "registration default revert value");
    check(annotations.property.revertValue(RevertNode, "mana", &node) == 7, "registration custom revert value");
}

fn checkRevertCallbackPaths() void {
    // Engine calls: analyzed, never executed.
    const can_revert = registration_property.PropertyCanRevert(RevertNode);
    const get_revert = registration_property.PropertyGetRevert(RevertNode);
    var class_name: builtins.StringName = undefined;
    var variant: builtins.Variant = undefined;
    _ = can_revert.?(null, &class_name);
    _ = get_revert.?(null, &class_name, &variant);
}

fn checkLifetime() void {
    @setEvalBranchQuota(500_000);

    // Best-effort ownership classification. The policy itself is owned by the
    // annotation layer: known managed builtins are deinitialized and reassigned,
    // `RefCounted` pointers are retained/released, everything else is assigned
    // as-is.
    check(builtins.isManaged(builtins.String), "String is a managed builtin for the best-effort setter");
    check(builtins.isManaged(builtins.StringName), "StringName is a managed builtin for the best-effort setter");
    check(builtins.isManaged(builtins.PackedStringArray), "packed arrays are managed builtins for the best-effort setter");
    check(!builtins.isManaged(builtins.Vector2), "plain value builtins are assigned by value");
    check(!builtins.isManaged(builtins.Variant), "Variant is assigned by value");
    check(!builtins.isManaged(i32), "scalars are assigned by value");
    check(reflect.isRefCountedPointer(?*classes.core.Resource), "Resource pointers are refcounted");
    check(reflect.isRefCountedPointer(*TestRefCounted), "extension RefCounted pointers are refcounted");
    check(reflect.isRefCountedPointer(?*const classes.core.RefCounted), "optional const RefCounted pointers are refcounted");
    check(!reflect.isRefCountedPointer(?*classes.core.Node), "Node pointers are not refcounted and are assigned as-is");

    // Custom `.deinit` hooks come from the annotation layer; the opt-in
    // free-instance cleanup resolves and calls them. `.best_effort` is not a
    // custom hook.
    check(annotations.property.hasCustomDeinit(@FieldType(TestNode, "hooked")), "custom .deinit must be discoverable on a registration fixture");
    check(!annotations.property.hasCustomDeinit(@FieldType(TestNode, "label")), "best-effort cleanup reports no custom hook");
    const hook_fn = annotations.property.deinitFn(TestNode, "hooked") orelse
        @compileError("registration property tests: custom .deinit must resolve to a callable hook");
    check(@TypeOf(hook_fn) == fn (*TestNode, *builtins.StringName) void, "custom .deinit hook must take the owner and the value pointer");
    check(annotations.property.deinitFn(TestNode, "label") == null, "best-effort cleanup exposes no custom hook");

    // Descriptor validation runs for every descriptor from the registration
    // entries, not only for visible ones, so a hidden `Property(Variant, ...)`
    // field is a compile error too. These fixture classes use supported types;
    // an unsupported hidden type is a negative compile check that cannot be
    // analyzed here. `Variant.typeFor(Variant) == null` states the underlying
    // reason.
    check(builtins.Variant.typeFor(builtins.Variant) == null, "Variant must remain an unsupported property value type");
}

/// Descriptor capability validation: a property only checks the capabilities its
/// surface uses. `.best_effort` storage needs readable, writable, and cleanable
/// hooks; a read-only property skips the writable decode.
fn checkCapabilityValidation() void {
    @setEvalBranchQuota(500_000);

    const cleared = comptime annotations.property.descriptors(ClearedNode);
    check(cleared.len == 1, "custom-cleanup property descriptor");
    check(std.mem.eql(u8, cleared[0].field_name, "value"), "custom-cleanup property field name");
    check(effectiveVariantType(cleared[0]) == .int, "custom-cleanup property Variant type");
    check(cleared[0].hint == enums.PropertyHint.none, "hidden custom-cleanup property hint");
    check(annotations.property.isWritable(ClearedNode, "value"), "best-effort property must expose a setter");

    const read_only = comptime annotations.property.descriptors(ReadOnlyNode);
    check(read_only.len == 1, "read-only property descriptor");
    check(effectiveVariantType(read_only[0]) == .int, "read-only property Variant type");
    check(!annotations.property.isWritable(ReadOnlyNode, "value"), "read-only property must expose no setter");
}

fn checkRuntimePaths() void {
    // Runtime class validation for engine object targets (`asDeclared`): the
    // Variant values are never read because this function is never called.
    var variant: builtins.Variant = undefined;
    _ = variant.asDeclared(?*classes.core.Node);
    _ = variant.asDeclared(*const classes.core.Node);
    _ = variant.asDeclared(?*const classes.core.RefCounted);
    _ = variant.asDeclared(*TestRefCounted);

    // Best-effort setter ownership branches: known managed builtin, `RefCounted`
    // object pointer, and plain assignment for a borrowed non-RefCounted object
    // pointer. The fixture instances are `undefined` on purpose: this function
    // is never called.
    annotations.property.setterFn(TestNode, "label").?(@as(*TestNode, undefined), @as(builtins.String, undefined));
    annotations.property.setterFn(TestNode, "tag").?(@as(*TestNode, undefined), @as(builtins.StringName, undefined));
    annotations.property.setterFn(TestNode, "resource").?(@as(*TestNode, undefined), @as(godot.ownership.Ref(classes.core.Resource), undefined));
    annotations.property.setterFn(TestNode, "optional_ref").?(@as(*TestNode, undefined), @as(godot.ownership.Ref(classes.core.RefCounted), undefined));
    annotations.property.setterFn(TestNode, "extension_ref").?(@as(*TestNode, undefined), @as(godot.ownership.Ref(TestRefCounted), undefined));
    annotations.property.setterFn(TestNode, "target").?(@as(*TestNode, undefined), @as(?*classes.core.Node, null));
    annotations.property.setterFn(TestNode, "position").?(@as(*TestNode, undefined), builtins.Vector2.zero);
    annotations.property.setterFn(TestNode, "health").?(@as(*TestNode, undefined), 0);

    // Opt-in class cleanup (`ClassOptions.auto_property_cleanup`): the
    // free-instance callback runs this helper for the class. It observes the
    // custom `.deinit` hook, owned builtins, and `RefCounted` references.
    annotations.deinitPropertyFields(TestNode, @as(*TestNode, undefined));
    annotations.deinitPropertyFields(TestRefCounted, @as(*TestRefCounted, undefined));
}

test "property descriptors, indexes, and layout order" {
    comptime {
        checkDescriptors();
        checkLayout();
    }
}

test "Variant type overrides and ownership classification" {
    comptime checkLifetime();
}

test "runtime property registration analyzes without engine calls" {
    _ = &checkRegistrationAnalysis;
    _ = &checkRuntimePaths;
}

test "property capability validation follows the property surface" {
    comptime checkCapabilityValidation();
}

test "revert fields and callbacks analyze without engine calls" {
    comptime checkRevertCallbacks();
    _ = &checkRevertCallbackPaths;
}

test "best-effort release delegates to the conversion cleanup hook" {
    var node: ClearedNode = .{};
    clear_count = 0;
    decoy_deinit_count = 0;

    const set = annotations.property.setterFn(ClearedNode, "value").?;
    set(&node, .{ .payload = 7 });
    // Replacing the stored value releases the previous one through `.cleanup`.
    try std.testing.expectEqual(@as(usize, 1), clear_count);
    try std.testing.expectEqual(@as(usize, 0), decoy_deinit_count);
    try std.testing.expectEqual(@as(i32, 7), node.value.value.payload);

    // The property lifecycle releases the remaining stored value the same way.
    annotations.deinitPropertyFields(ClearedNode, &node);
    try std.testing.expectEqual(@as(usize, 2), clear_count);
    try std.testing.expectEqual(@as(usize, 0), decoy_deinit_count);
}

const std = @import("std");

const godot = @import("../../godot.zig");
const annotations = godot.annotations;
const builtins = godot.builtins;
const classes = godot.classes;
const enums = godot.enums;
const interface = godot.bindings.interface;
const reflect = godot.reflect;
const registration_property = godot.registration.property;
const conversion = @import("../../conversion.zig");
