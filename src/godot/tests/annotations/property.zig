//! `Property` / `PropertyGroups` options, discovery, descriptors, accessors,
//! lifetime, layout, and type-derived hints.
//!
//! These checks are compile-only: the functions below run from `comptime`
//! blocks or are referenced for semantic analysis.
//!
//! A duplicate engine name is a compile error and therefore cannot be exercised
//! here; `descriptors` reports it with both conflicting field names. The
//! `.read_only = true` + custom `.set` conflict and malformed `.init`
//! initializers (not an `Init` type, or a mismatched `InitFor`) are compile
//! errors for the same reason; `normalizeOptions` reports them.

fn usageBits(flags: godot.enums.PropertyUsageFlags) u32 {
    return @bitCast(flags);
}

fn check(comptime condition: bool, comptime message: []const u8) void {
    if (!condition) @compileError("property tests: " ++ message);
}

const UsageOwner = struct {
    from_literal: godot.annotations.Property(u32, .{ .usage = .none }) = .init(0),
    from_flags: godot.annotations.Property(u32, .{ .usage = .{ .storage = true } }) = .init(0),
    from_value: godot.annotations.Property(u32, .{ .usage = .default }) = .init(0),
};

const VariantTypeOwner = struct {
    literal: godot.annotations.Property(u32, .{ .usage = .none, .type = .string }) = .init(0),
    explicit: godot.annotations.Property(f32, .{ .usage = .none, .type = godot.bindings.interface.VariantType.float }) = .init(0),
    automatic: godot.annotations.Property(u32, .{ .usage = .none }) = .init(0),
};

const CheckOwner = struct {
    plain: u32 = 0,
    count: godot.annotations.Property(u32, .{ .usage = .none }) = .init(0),
    health: godot.annotations.Property(i32, .{
        .usage = .{ .storage = true, .editor = true },
        .hint = .range,
        .hint_string = "0,100",
        .name = "Health",
        .get = getHealth,
        .set = setHealth,
    }) = .init(100),
    ratio: godot.annotations.Property(f32, .{
        .usage = .default,
        .get = getRatio,
    }) = .init(1.0),
    tag: godot.annotations.Property(u32, .{ .usage = .{ .storage = true } }) = .init(0),

    fn getHealth(self: *@This()) i32 {
        return self.health.value;
    }

    fn setHealth(self: *@This(), value: i32) void {
        self.health.value = value;
    }

    fn getRatio(self: *const @This()) f32 {
        return self.ratio.value;
    }
};

const NamingOwner = struct {
    healthBar: godot.annotations.Property(u32, .{ .usage = .exported }) = .init(0),
};

/// Revert metadata: the declared comptime default, an explicit hook, a hidden
/// field, and a field without `.revert`.
const RevertOwner = struct {
    health: godot.annotations.Property(i32, .{
        .usage = .exported,
        .revert = .default,
    }) = .init(100),
    mana: godot.annotations.Property(i32, .{
        .usage = .exported,
        .name = "ManaPool",
        .revert = revertMana,
    }) = .init(50),
    bonus: godot.annotations.Property(u32, .{
        .usage = .none,
        .revert = .default,
    }) = .init(3),
    plain: godot.annotations.Property(i32, .{ .usage = .none }) = .init(0),

    fn revertMana(owner: *const @This()) i32 {
        return owner.health.value + 1;
    }
};

/// A custom revert hook over a managed builtin: the result is borrowed like a
/// custom getter, so an owning value type is accepted when the hook returns
/// stored storage.
const BorrowedRevertOwner = struct {
    label: godot.annotations.Property(godot.builtins.String, .{
        .usage = .exported,
        .set = .best_effort,
        .deinit = .best_effort,
        .revert = revertLabel,
    }).Init(.fromLatin1, .{"borrowed"}),

    fn revertLabel(owner: *const @This()) godot.builtins.String {
        return owner.label.value;
    }
};

/// A custom setter without a getter keeps the default getter.
const SetterOnlyOwner = struct {
    value: godot.annotations.Property(u32, .{ .usage = .none, .set = set }) = .init(1),

    fn set(self: *@This(), stored: u32) void {
        self.value.value = stored + 1;
    }
};

/// `.read_only` rejects engine sets but does not change usage flags.
const ReadOnlyOwner = struct {
    sealed: godot.annotations.Property(u32, .{
        .usage = .exported,
        .read_only = true,
    }) = .init(9),
    computed: godot.annotations.Property(f32, .{
        .usage = .none,
        .read_only = true,
        .get = getComputed,
    }) = .init(1.5),
    writable: godot.annotations.Property(u32, .{
        .usage = .none,
        .read_only = false,
        .set = setWritable,
    }) = .init(0),

    fn getComputed(self: *const @This()) f32 {
        return self.computed.value;
    }

    fn setWritable(self: *@This(), value: u32) void {
        self.writable.value = value;
    }
};

const NoProperties = struct {
    value: u32 = 0,
};

/// Lookalike marker: discovery must ignore it.
const Lookalike = struct {
    value: u32 = 0,

    pub fn isSelf(OtherT: type) bool {
        return OtherT == Lookalike;
    }
};

/// Mixed annotation kinds must not cross-classify fields.
const MixedOwner = struct {
    node: godot.annotations.OnReady(godot.classes.core.Node).Node("./ChildNode"),
    lookalike: Lookalike = .{},
    health: godot.annotations.Property(i32, .{ .usage = .exported }) = .init(0),
};

/// Same `groups` payload shape as a real marker, but no marker kind.
const PropertyGroupsLookalike = struct {
    pub const Groups = struct {
        pub const groups = .{
            .{ .name = "Nope", .fields = .{"value"} },
        };
    };
};

/// Holder-owned user value type; `.cleanup` is the framework release hook.
const DeinitProbe = struct {
    deinit_called: bool = false,
    hook_called: bool = false,
    /// Optional observation point for tests that replace the value; the flag
    /// above belongs to the replacement afterwards.
    replaced_count: ?*u32 = null,

    pub const GodotConversion = godot.annotations.Conversion(.{
        .engine = i32,
        .to_engine = toEngine,
        .take_to_engine = takeToEngine,
        .from_engine = fromEngine,
        .cleanup = deinit,
    });

    fn toEngine(self: *const @This()) i32 {
        return @intFromBool(self.deinit_called);
    }

    fn takeToEngine(self: *@This()) i32 {
        return @intFromBool(self.deinit_called);
    }

    fn fromEngine(value: i32) DeinitProbe {
        _ = value;
        return .{};
    }

    pub fn deinit(self: *@This()) void {
        self.deinit_called = true;
        if (self.replaced_count) |count| count.* += 1;
    }
};

/// Converter with a custom-named release hook: `.best_effort` delegates the
/// lifecycle to the marker `.cleanup`, not to a `deinit`-named declaration.
var cleared_count: usize = 0;

const CleanupValue = struct {
    value: i32 = 0,

    pub const GodotConversion = godot.annotations.Conversion(.{
        .engine = i32,
        .to_engine = toEngine,
        .take_to_engine = takeToEngine,
        .from_engine = fromEngine,
        .cleanup = clear,
    });

    fn toEngine(self: *const @This()) i32 {
        return self.value;
    }

    fn takeToEngine(self: *@This()) i32 {
        return self.value;
    }

    fn fromEngine(value: i32) CleanupValue {
        return .{ .value = value };
    }

    fn clear(self: *@This()) void {
        _ = self;
        cleared_count += 1;
    }
};

const CleanupOwner = struct {
    value: godot.annotations.Property(CleanupValue, .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.{}),
};

/// Custom `.deinit` overrides the best-effort cleanup and receives the owner
/// plus a pointer to the stored value.
const HookOwner = struct {
    probe: godot.annotations.Property(DeinitProbe, .{
        .usage = .none,
        .set = .best_effort,
        .deinit = deinitProbe,
    }) = .init(.{}),
    plain: godot.annotations.Property(u32, .{
        .usage = .none,
        .deinit = deinitPlain,
    }) = .init(0),
    plain_deinit_called: bool = false,
    plain_value_ok: bool = false,
    hook_owner_ok: bool = false,

    fn deinitProbe(self: *@This(), value: *DeinitProbe) void {
        value.hook_called = true;
        self.hook_owner_ok = value == &self.probe.value;
    }

    fn deinitPlain(self: *@This(), value: *u32) void {
        self.plain_deinit_called = true;
        self.plain_value_ok = value == &self.plain.value;
    }
};

fn initialProbe() DeinitProbe {
    return .{};
}

/// Partial creation cleanup: only `.best_effort` values assigned by `.init` are
/// released, and custom `.deinit` hooks never run on a partially created owner.
const InitializedCleanupOwner = struct {
    initialized: godot.annotations.Property(DeinitProbe, .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
        .init = godot.annotations.Init(DeinitProbe, initialProbe, .{}),
    }) = .init(.{}),
    defaulted: godot.annotations.Property(DeinitProbe, .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.{}),
    hooked: godot.annotations.Property(DeinitProbe, .{
        .usage = .none,
        .set = .best_effort,
        .deinit = deinitHooked,
        .init = godot.annotations.Init(DeinitProbe, initialProbe, .{}),
    }) = .init(.{}),
    hook_calls: u32 = 0,

    fn deinitHooked(self: *@This(), value: *DeinitProbe) void {
        self.hook_calls += 1;
        value.deinit_called = true;
    }
};

/// Best-effort cleanup applies even with custom accessors.
const FieldLifetimeOwner = struct {
    plain: godot.annotations.Property(u32, .{ .usage = .none }) = .init(0),
    probe: godot.annotations.Property(DeinitProbe, .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.{}),
    accessor: godot.annotations.Property(DeinitProbe, .{
        .usage = .none,
        .get = getAccessor,
        .set = setAccessor,
        .deinit = .best_effort,
    }) = .init(.{}),

    fn getAccessor(self: *const @This()) DeinitProbe {
        return self.accessor.value;
    }

    fn setAccessor(self: *@This(), value: DeinitProbe) void {
        self.accessor.value = value;
    }
};

/// `.best_effort` installs the built-in policy but is not a custom hook.
const BestEffortProbeOwner = struct {
    probe: godot.annotations.Property(DeinitProbe, .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.{}),
};

/// Compile-only best-effort engine paths: managed builtin, `Variant`, and an
/// owned `Ref`. The values are never read.
const BestEffortOwner = struct {
    string: godot.annotations.Property(godot.builtins.String, .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    variant: godot.annotations.Property(godot.builtins.Variant, .{
        .usage = .none,
        .type = .string,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(godot.builtins.Variant.nil),
    ref: godot.annotations.Property(godot.ownership.Ref(godot.classes.core.RefCounted), .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.init(null)),
};

/// Read-only managed values declare cleanup and no setter.
const ReadOnlyManagedOwner = struct {
    name: godot.annotations.Property(godot.builtins.String, .{
        .usage = .none,
        .read_only = true,
        .deinit = .best_effort,
    }) = .init(undefined),
    locked_ref: godot.annotations.Property(godot.ownership.Ref(godot.classes.core.RefCounted), .{
        .usage = .none,
        .read_only = true,
        .deinit = .best_effort,
    }) = .init(.init(null)),
};

/// Extension over `RefCounted`; helpers resolve the engine base.
const RefCountedExtension = struct {
    pub const Extends = godot.classes.core.RefCounted;
    base: godot.annotations.Base(Extends) = .{},
};

/// `.base` placeholder target.
const InitializerBase = struct {
    bonus: u32 = 3,
};

fn initialCount() u32 {
    return 40;
}

fn initialDoubled(seed: u32) u32 {
    return seed * 2;
}

fn initialFromOwner(owner: *InitializerOwner) u32 {
    return owner.seed + 1;
}

fn initialFromBase(base: *InitializerBase) u32 {
    return base.bonus;
}

/// `.init` placeholders: values, fields, owner, and base.
const InitializerOwner = struct {
    seed: u32 = 5,
    plain: godot.annotations.Property(u32, .{ .usage = .none }) = .init(11),
    count: godot.annotations.Property(u32, .{
        .usage = .none,
        .init = godot.annotations.Init(u32, initialCount, .{}),
    }) = .init(0),
    doubled: godot.annotations.Property(u32, .{
        .usage = .none,
        .init = godot.annotations.Init(u32, initialDoubled, .{.{ .field = "seed" }}),
    }) = .init(0),
    owned: godot.annotations.Property(u32, .{
        .usage = .none,
        .init = godot.annotations.Init(u32, initialFromOwner, .{.owner}),
    }) = .init(0),
    based: godot.annotations.Property(u32, .{
        .usage = .none,
        .init = godot.annotations.Init(u32, initialFromBase, .{.base}),
    }) = .init(0),
    shorthand: godot.annotations.Property(u32, .{ .usage = .none }).Init(
        initialDoubled,
        .{.{ .field = "seed" }},
    ) = .init(0),
};

/// Compile-only `.init` coverage; engine paths are analyzed, not executed.
const BuiltinInitializerOwner = struct {
    name: godot.annotations.Property(godot.builtins.StringName, .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
        .init = godot.annotations.Init(godot.builtins.StringName, .fromLatin1, .{ "probe", false }),
    }) = .init(undefined),
    count: godot.annotations.Property(u32, .{
        .usage = .none,
        .init = godot.annotations.Init(u32, initialCount, .{}),
    }) = .init(0),
};

/// Compile-only `Variant` ownership coverage.
const VariantValueOwner = struct {
    value: godot.annotations.Property(godot.builtins.Variant, .{
        .usage = .none,
        .type = .string,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(godot.builtins.Variant.nil),
};

/// Compile-only ownership coverage; engine calls are not executed. Raw object
/// pointers stay valid for non-`RefCounted` classes; owned `RefCounted` storage
/// uses `ownership.Ref`.
const RefLifetimeOwner = struct {
    engine: godot.annotations.Property(godot.ownership.Ref(godot.classes.core.RefCounted), .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.init(null)),
    extension: godot.annotations.Property(godot.ownership.Ref(RefCountedExtension), .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.init(null)),
    node: godot.annotations.Property(?*godot.classes.core.Node, .{ .usage = .none }) = .init(null),
};

fn checkVariantValueProperty() void {
    const set = godot.annotations.property.setterFn(VariantValueOwner, "value") orelse @compileError("Variant value property must have a setter");
    _ = set;
    const desc = godot.annotations.property.descriptors(VariantValueOwner)[0];
    check(desc.type == .string, "Variant value property must use the explicit type override");
}

fn checkUsageNormalization() void {
    check(usageBits(godot.enums.PropertyUsageFlags.none) == 0, ".none must be zero flags");
    check(usageBits(godot.enums.PropertyUsageFlags.default) == 6, ".default must be PROPERTY_USAGE_DEFAULT (storage + editor)");
    check(usageBits(godot.enums.PropertyUsageFlags.exported) == 6, ".exported must be storage + editor");

    const usage_descs = godot.annotations.property.descriptors(UsageOwner);
    check(usageBits(usage_descs[0].usage) == 0, "'.usage = .none' must normalize to zero flags");
    check(usageBits(usage_descs[1].usage) == 2, "anonymous flag structs must normalize into PropertyUsageFlags");
    check(usageBits(usage_descs[2].usage) == 6, "PropertyUsageFlags values must pass through unchanged");
}

fn checkVariantTypeOverride() void {
    const descs = godot.annotations.property.descriptors(VariantTypeOwner);
    check(descs[0].type == .string, ".type enum literal must normalize");
    check(descs[1].type == .float, "interface.VariantType value must pass through");
    check(descs[2].type == null, "omitted .type must stay automatic");
    check(@FieldType(VariantTypeOwner, "literal").variant_type == .string, "wrapper must expose normalized variant_type");
}

fn checkDiscovery() void {
    const names = godot.annotations.property.findPropertyFieldNames(CheckOwner);
    check(names.len == 4, "findPropertyFieldNames must collect only Property fields, in declaration order");
    check(std.mem.eql(u8, names[0], "count"), "findPropertyFieldNames must keep declaration order (1)");
    check(std.mem.eql(u8, names[1], "health"), "findPropertyFieldNames must keep declaration order (2)");
    check(std.mem.eql(u8, names[2], "ratio"), "findPropertyFieldNames must keep declaration order (3)");
    check(std.mem.eql(u8, names[3], "tag"), "findPropertyFieldNames must keep declaration order (4)");

    check(godot.annotations.property.findPropertyFieldNames(NoProperties).len == 0, "classes without Property fields must report no properties");
    check(godot.annotations.property.findPropertyFieldNames(Lookalike).len == 0, "a lookalike isSelf must not be discovered"); // Lookalike itself has no Property field
    check(godot.annotations.property.isPropertyField(@FieldType(CheckOwner, "health")), "Property wrappers must identify themselves");
    check(!godot.annotations.property.isPropertyField(u32), "scalars are not Property wrappers");
    check(!godot.annotations.property.isPropertyField(@FieldType(CheckOwner, "plain")), "plain fields are not Property wrappers");
    check(!godot.annotations.property.isPropertyField(Lookalike), "a lookalike isSelf is not a Property wrapper");
}

fn checkDescriptors() void {
    const descs = godot.annotations.property.descriptors(CheckOwner);
    check(descs.len == 4, "descriptors must cover every discovered field");
    check(std.mem.eql(u8, descs[0].field_name, "count"), "descriptor field_name must be the Zig field name");
    check(descs[0].value_type == u32, "descriptor value_type must be the wrapper PropertyFor");
    check(std.mem.eql(u8, descs[0].godot_name, "count"), "default engine name must come from the field name");
    check(std.mem.eql(u8, descs[1].godot_name, "Health"), "explicit '.name' must be used verbatim");
    check(descs[1].value_type == i32, "descriptor value_type must follow the field");
    check(descs[1].hint == godot.enums.PropertyHint.range, "'.hint = .range' must normalize to PropertyHint.range");
    check(std.mem.eql(u8, descs[1].hint_string, "0,100"), "hint_string must keep the declared bytes");
    check(descs[1].hint_string[descs[1].hint_string.len] == 0, "hint_string must be sentinel-terminated");
    check(usageBits(descs[1].usage) == usageBits(godot.enums.PropertyUsageFlags.exported), "anonymous flag struct must equal the exported preset");
    check(descs[2].hint == .none, "omitted hints default to .none");
    check(descs[2].hint_string.len == 0, "omitted hint strings default to empty");
    check(descs[2].hint_string[0] == 0, "omitted hint strings must still be sentinel-terminated");
    check(usageBits(descs[3].usage) == 2, "single anonymous flag must normalize");

    const naming_descs = godot.annotations.property.descriptors(NamingOwner);
    check(std.mem.eql(u8, naming_descs[0].godot_name, "health_bar"), "default engine names must use naming.comptimeConvert");
}

fn checkAccessors() void {
    const Health = @FieldType(CheckOwner, "health");
    check(godot.annotations.property.hasCustomGetter(Health), "custom .get must be detected");
    check(godot.annotations.property.hasCustomSetter(Health), "custom .set must be detected");
    check(!godot.annotations.property.hasCustomGetter(@FieldType(CheckOwner, "count")), "properties without .get must report no custom getter");
    check(!godot.annotations.property.hasCustomSetter(@FieldType(CheckOwner, "count")), "properties without .set must report no custom setter");
    check(godot.annotations.property.hasCustomGetter(@FieldType(CheckOwner, "ratio")), "const getters must be detected");

    const health_getter = godot.annotations.property.getterFn(CheckOwner, "health");
    const health_setter = godot.annotations.property.setterFn(CheckOwner, "health") orelse @compileError("property tests: custom setter must be discovered");
    check(@TypeOf(health_getter) == fn (*CheckOwner) i32, "custom getter thunk must take a mutable owner pointer");
    check(@TypeOf(health_setter) == fn (*CheckOwner, i32) void, "custom setter thunk must match the accessor shape");
    check(godot.annotations.property.isWritable(CheckOwner, "health"), "custom setter properties are writable");
    check(godot.annotations.property.isWritable(CheckOwner, "count"), "stored-value properties are writable by default");
    check(godot.annotations.property.isWritable(CheckOwner, "ratio"), "custom getters without setters use the default write");
    check(godot.annotations.property.setterFn(CheckOwner, "ratio") != null, "custom getters without setters expose the default setter");
    check(@TypeOf(godot.annotations.property.getterFn(CheckOwner, "ratio")) == fn (*CheckOwner) f32, "const getters must be callable through a mutable owner");
    check(@TypeOf(godot.annotations.property.getterFn(CheckOwner, "count")) == fn (*CheckOwner) u32, "default getters use the owner pointer");

    const setter_only = @FieldType(SetterOnlyOwner, "value");
    check(!godot.annotations.property.hasCustomGetter(setter_only), "setter-only properties keep the default getter");
    check(godot.annotations.property.hasCustomSetter(setter_only), "setter-only properties must report their custom setter");
    check(godot.annotations.property.isWritable(SetterOnlyOwner, "value"), "setter-only properties are writable");
    var setter_only_owner: SetterOnlyOwner = .{};
    check(godot.annotations.property.getterFn(SetterOnlyOwner, "value")(&setter_only_owner) == 1, "setter-only properties read the stored value");
    godot.annotations.property.setterFn(SetterOnlyOwner, "value").?(&setter_only_owner, 41);
    check(godot.annotations.property.getterFn(SetterOnlyOwner, "value")(&setter_only_owner) == 42, "setter-only properties call the custom setter");

    var owner: CheckOwner = .{};
    check(health_getter(&owner) == 100, "default field values must be readable through the accessor");
    health_setter(&owner, 7);
    check(health_getter(&owner) == 7, "custom accessors must see the same stored value");
    owner.health.set(&owner, 8);
    check(owner.health.get() == 8, "Property.set must call the custom setter with the owner");
    owner.ratio.set(2.5);
    check(owner.ratio.get() == 2.5, "Property.set must write the default setter path");
    godot.annotations.property.setterFn(CheckOwner, "count").?(&owner, 3);
    check(godot.annotations.property.getterFn(CheckOwner, "count")(&owner) == 3, "default setter must write the stored value");
    godot.annotations.property.setterFn(CheckOwner, "ratio").?(&owner, 2.5);
    check(godot.annotations.property.getterFn(CheckOwner, "ratio")(&owner) == 2.5, "default setter must write .value behind a custom getter");

    const Wrapper = godot.annotations.Property(i32, .{ .usage = .exported });
    var wrapper: Wrapper = .init(5);
    check(wrapper.get() == 5, "Property.get must read the stored value");
    wrapper.set(9);
    check(wrapper.get() == 9, "Property.set must write the stored value");
    check(Wrapper.PropertyFor == i32, "PropertyFor must expose the value type");
    check(usageBits(Wrapper.usage) == usageBits(godot.enums.PropertyUsageFlags.exported), "wrapper options must be normalized");
    check(Wrapper.marker == godot.annotations.marker.Kind.property, "Property wrappers must declare marker.Kind.property");
}

fn checkReadOnly() void {
    const sealed = @FieldType(ReadOnlyOwner, "sealed");
    check(sealed.read_only, "read_only must be exposed on the wrapper");
    check(!sealed.has_custom_get, ".read_only must keep the default getter");
    check(!sealed.has_custom_set, ".read_only must not declare a custom setter");
    check(godot.annotations.property.isReadOnly(ReadOnlyOwner, "sealed"), ".read_only properties must reject engine set dispatch");
    check(!godot.annotations.property.isWritable(ReadOnlyOwner, "sealed"), ".read_only properties must not be writable");
    check(godot.annotations.property.setterFn(ReadOnlyOwner, "sealed") == null, ".read_only properties expose no setter");

    var owner: ReadOnlyOwner = .{};
    check(godot.annotations.property.getterFn(ReadOnlyOwner, "sealed")(&owner) == 9, ".read_only properties keep the default getter");
    check(godot.annotations.property.getterFn(ReadOnlyOwner, "computed")(&owner) == 1.5, "read-only properties keep their custom getter");

    check(godot.annotations.property.isReadOnly(ReadOnlyOwner, "computed"), "explicit .read_only must reject the default setter");
    check(godot.annotations.property.setterFn(ReadOnlyOwner, "computed") == null, "explicit .read_only exposes no setter");

    const writable = @FieldType(ReadOnlyOwner, "writable");
    check(!writable.read_only, "read_only must normalize an explicit false");
    check(godot.annotations.property.isWritable(ReadOnlyOwner, "writable"), "explicit read_only = false must keep a custom setter writable");
    godot.annotations.property.setterFn(ReadOnlyOwner, "writable").?(&owner, 4);
    check(owner.writable.value == 4, "explicit read_only = false must dispatch the custom setter");

    // Usage flags are untouched: `.read_only` is dispatch policy, not inspector
    // metadata. The inspector flag stays an explicit usage flag.
    const descs = godot.annotations.property.descriptors(ReadOnlyOwner);
    check(descs.len == 3, "read-only checks must cover every Property field");
    check(usageBits(descs[0].usage) == usageBits(godot.enums.PropertyUsageFlags.exported), ".read_only must not change usage flags");
    const inspector_read_only = usageBits(.{ .read_only = true });
    check((usageBits(descs[0].usage) & inspector_read_only) == 0, ".read_only must not imply PropertyUsageFlags.read_only");
}

fn checkInitializers() void {
    const count = @FieldType(InitializerOwner, "count");
    check(count.has_custom_init, "has_custom_init must mirror the option");
    check(godot.annotations.property.hasCustomInitializer(count), "hasCustomInitializer must detect a declared .init");
    check(!godot.annotations.property.hasCustomInitializer(@FieldType(InitializerOwner, "plain")), "fields without .init must report no custom initializer");
    check(!count.has_custom_get and !count.has_custom_set, ".init is creation-time only and not an engine accessor");

    // Eager creation-time assignment: replace ordinary field defaults with the
    // initializer results, resolving every placeholder form.
    var owner: InitializerOwner = .{};
    var base: InitializerBase = .{};
    godot.annotations.initPropertyFields(InitializerOwner, InitializerBase, &owner, &base);
    check(owner.count.value == 40, ".init initializer results must be assigned eagerly");
    check(owner.doubled.value == 10, ".init 'field' arguments must resolve owner fields");
    check(owner.owned.value == 6, ".init 'owner' arguments must pass the owner pointer");
    check(owner.based.value == 3, ".init 'base' arguments must pass the base pointer");
    check(owner.shorthand.value == 10, ".Init(...) shorthand must add the same eager initializer");
    check(godot.annotations.property.hasCustomInitializer(@FieldType(InitializerOwner, "shorthand")), ".Init(...) shorthand must expose the initializer");
    check(owner.plain.value == 11, "initPropertyFields must leave fields without .init alone");

    var no_props: NoProperties = .{};
    var dummy_base: void = {};
    godot.annotations.initPropertyFields(NoProperties, void, &no_props, &dummy_base);
    check(no_props.value == 0, "initPropertyFields must ignore classes without Property fields");
}

fn checkMarkerIdentity() void {
    check(godot.annotations.marker.is(@FieldType(CheckOwner, "health"), .property), "Property marker kind must be property");
    check(!godot.annotations.marker.is(@FieldType(CheckOwner, "health"), .on_ready), "Property marker must not read as OnReady");
    check(!godot.annotations.marker.is(@FieldType(CheckOwner, "health"), .base), "Property marker must not read as Base");

    check(GroupedOwner.Groups.marker == godot.annotations.marker.Kind.property_groups, "PropertyGroups markers must declare marker.Kind.property_groups");
    check(godot.annotations.marker.is(GroupedOwner.Groups, .property_groups), "PropertyGroups markers must identify as the property_groups family");
    check(godot.annotations.property.findPropertyGroups(GroupedOwner).len == 1, "marker-backed PropertyGroups must be discovered");
    check(godot.annotations.marker.kindOf(PropertyGroupsLookalike.Groups) == null, "a PropertyGroups lookalike must not declare an annotation marker");
    check(godot.annotations.property.findPropertyGroups(PropertyGroupsLookalike).len == 0, "a PropertyGroups lookalike without the marker kind must not be discovered");

    const mixed_props = godot.annotations.property.findPropertyFieldNames(MixedOwner);
    const mixed_on_ready = godot.annotations.findOnReadyFieldNames(MixedOwner);
    check(mixed_props.len == 1, "mixed classes must report exactly their Property fields");
    check(std.mem.eql(u8, mixed_props[0], "health"), "mixed classes must not report OnReady fields as properties");
    check(mixed_on_ready.len == 1, "mixed classes must report exactly their OnReady fields");
    check(std.mem.eql(u8, mixed_on_ready[0], "node"), "mixed classes must not report Property fields as OnReady");
    check(!godot.annotations.property.isPropertyField(@FieldType(MixedOwner, "node")), "OnReady wrappers are not Property fields");
    check(!godot.annotations.marker.is(@FieldType(MixedOwner, "lookalike"), .property), "lookalikes must not declare a marker");
}

fn checkLifetime() void {
    // Custom `.deinit` hooks: detected, callable, and validated through
    // `descriptors` once the owning class is known.
    const hooked = @FieldType(HookOwner, "probe");
    check(godot.annotations.property.hasCustomDeinit(hooked), "custom .deinit must be detected");
    check(hooked.has_custom_deinit, "has_custom_deinit must mirror the option");
    check(!godot.annotations.property.hasCustomDeinit(@FieldType(FieldLifetimeOwner, "probe")), ".best_effort reports no custom deinit");
    const hook_fn = godot.annotations.property.deinitFn(HookOwner, "probe") orelse @compileError("property tests: custom .deinit must be discoverable");
    check(@TypeOf(hook_fn) == fn (*HookOwner, *DeinitProbe) void, "custom .deinit thunk must take the owner and the value pointer");
    check(godot.annotations.property.deinitFn(FieldLifetimeOwner, "probe") == null, ".best_effort exposes no custom deinit hook");
    _ = godot.annotations.property.descriptors(HookOwner);

    // Conditional `Property.deinit` method: a custom field takes the owner, a
    // `.best_effort` field takes none, and a `.none` field's `deinit` is `void`.
    var method_owner: HookOwner = .{};
    method_owner.probe.deinit(&method_owner);
    check(method_owner.probe.value.hook_called, "custom field .deinit must call the hook");
    check(method_owner.hook_owner_ok, "custom field .deinit must pass the owner and the field value pointer");
    method_owner.plain.deinit(&method_owner);
    check(method_owner.plain_value_ok, "custom field .deinit must pass the plain field's value pointer");
    var manual_owner: HookOwner = .{};
    hook_fn(&manual_owner, &manual_owner.probe.value);
    check(manual_owner.probe.value.hook_called, "resolved .deinit thunk must take the owner and the value pointer");
    const BestEffortField = @FieldType(FieldLifetimeOwner, "probe");
    check(@TypeOf(BestEffortField.deinit) == fn (*BestEffortField) void, ".best_effort field .deinit must take no owner");
    var best_effort_owner: FieldLifetimeOwner = .{};
    best_effort_owner.probe.deinit();
    check(best_effort_owner.probe.value.deinit_called, ".best_effort field .deinit must clean the stored value");
    const NoneField = @FieldType(CheckOwner, "count");
    check(@TypeOf(NoneField.deinit) == fn (*NoneField) void, ".none field .deinit must be a no-op callable method");

    // Custom hook overrides the best-effort cleanup.
    var hook_owner: HookOwner = .{};
    godot.annotations.deinitPropertyFields(HookOwner, &hook_owner);
    check(hook_owner.probe.value.hook_called, "custom .deinit must run");
    check(!hook_owner.probe.value.deinit_called, "custom .deinit must override the best-effort cleanup");
    check(hook_owner.plain_deinit_called, "custom .deinit must run for any value type");
    check(hook_owner.hook_owner_ok, "deinitPropertyFields must pass the owner and the field value pointer");
    check(hook_owner.plain_value_ok, "deinitPropertyFields must pass the field value pointer for plain values");

    // Best-effort cleanup: value types with `deinit`, independent of accessors.
    var field_owner: FieldLifetimeOwner = .{};
    godot.annotations.deinitPropertyFields(FieldLifetimeOwner, &field_owner);
    check(field_owner.probe.value.deinit_called, "converter values declaring cleanup must be released");
    check(field_owner.accessor.value.deinit_called, "custom accessors must not skip best-effort cleanup");

    // Non-property fields and classes without Property fields are no-ops.
    var no_props: NoProperties = .{};
    godot.annotations.deinitPropertyFields(NoProperties, &no_props);
    check(no_props.value == 0, "deinitPropertyFields must ignore non-property fields");

    // The managed-builtin allow-list is explicit and does not accept arbitrary
    // structs, even ones declaring `deinit`.
    check(godot.builtins.isManaged(godot.builtins.String), "String must be a known managed builtin");
    check(godot.builtins.isManaged(godot.builtins.StringName), "StringName must be a known managed builtin");
    check(godot.builtins.isManaged(godot.builtins.NodePath), "NodePath must be a known managed builtin");
    check(godot.builtins.isManaged(godot.builtins.Callable), "Callable must be a known managed builtin");
    check(godot.builtins.isManaged(godot.builtins.Signal), "Signal must be a known managed builtin");
    check(godot.builtins.isManaged(godot.builtins.Array), "Array must be a known managed builtin");
    check(godot.builtins.isManaged(godot.builtins.Dictionary), "Dictionary must be a known managed builtin");
    check(godot.builtins.isManaged(godot.builtins.PackedByteArray), "PackedByteArray must be a known managed builtin");
    check(godot.builtins.isManaged(godot.builtins.PackedColorArray), "PackedColorArray must be a known managed builtin");
    check(godot.builtins.isManaged(godot.builtins.PackedFloat32Array), "PackedFloat32Array must be a known managed builtin");
    check(godot.builtins.isManaged(godot.builtins.PackedFloat64Array), "PackedFloat64Array must be a known managed builtin");
    check(godot.builtins.isManaged(godot.builtins.PackedInt32Array), "PackedInt32Array must be a known managed builtin");
    check(godot.builtins.isManaged(godot.builtins.PackedInt64Array), "PackedInt64Array must be a known managed builtin");
    check(godot.builtins.isManaged(godot.builtins.PackedStringArray), "PackedStringArray must be a known managed builtin");
    check(godot.builtins.isManaged(godot.builtins.PackedVector2Array), "PackedVector2Array must be a known managed builtin");
    check(godot.builtins.isManaged(godot.builtins.PackedVector3Array), "PackedVector3Array must be a known managed builtin");
    check(godot.builtins.isManaged(godot.builtins.PackedVector4Array), "PackedVector4Array must be a known managed builtin");
    check(!godot.builtins.isManaged(godot.builtins.Vector2), "plain value builtins are not managed builtins");
    check(!godot.builtins.isManaged(godot.builtins.Variant), "Variant is not a managed builtin");
    check(!godot.builtins.isManaged(u32), "scalars are not managed builtins");
    check(!godot.builtins.isManaged(DeinitProbe), "arbitrary structs are not known managed builtins");
    check(!godot.builtins.isManaged(?*godot.classes.core.RefCounted), "RefCounted pointers are managed by references, not deinit");
}

fn checkBestEffortPolicy() void {
    // Ownership classification drives the explicit-mode requirement.
    check(godot.annotations.property.requiresExplicitOwnership(godot.builtins.String), "String owns a managed value");
    check(godot.annotations.property.requiresExplicitOwnership(godot.builtins.StringName), "StringName owns a managed value");
    check(godot.annotations.property.requiresExplicitOwnership(godot.builtins.Variant), "Variant owns its payload");
    check(godot.annotations.property.requiresExplicitOwnership(?*godot.classes.core.RefCounted), "RefCounted pointers own a reference at the helper level");
    check(godot.annotations.property.requiresExplicitOwnership(godot.ownership.Ref(godot.classes.core.Resource)), "Ref values own a reference and declare cleanup");
    check(godot.annotations.property.requiresExplicitOwnership(DeinitProbe), "converter values declaring cleanup own storage");
    check(!godot.annotations.property.requiresExplicitOwnership(i32), "scalars are trivial");
    check(!godot.annotations.property.requiresExplicitOwnership(godot.builtins.Vector2), "plain value builtins are trivial");
    check(!godot.annotations.property.requiresExplicitOwnership(?*godot.classes.core.Node), "plain object pointers are borrowed");
    check(!godot.annotations.property.requiresExplicitOwnership(NoProperties), "structs without a marker are trivial");
    check(godot.annotations.property.requiresExplicitOwnership(godot.collections.Array(i32)), "typed container handles own storage");
    check(!godot.annotations.property.requiresExplicitOwnership(ModeConverter), "value converters without cleanup are trivial");

    // `.best_effort` installs a setter and cleanup but is not a custom hook.
    const probe = @FieldType(BestEffortProbeOwner, "probe");
    check(!godot.annotations.property.hasCustomSetter(probe), ".best_effort is not a custom .set");
    check(!godot.annotations.property.hasCustomDeinit(probe), ".best_effort is not a custom .deinit");
    check(!probe.has_custom_set and !probe.has_custom_deinit, "marker custom flags must exclude .best_effort");
    check(@TypeOf(godot.annotations.property.setterFn(BestEffortProbeOwner, "probe").?) == fn (*BestEffortProbeOwner, DeinitProbe) void, ".best_effort must expose the setter thunk");
    check(godot.annotations.property.deinitFn(BestEffortProbeOwner, "probe") == null, ".best_effort exposes no custom cleanup thunk");

    // A read-only managed value declares cleanup only.
    const sealed = @FieldType(ReadOnlyManagedOwner, "name");
    check(sealed.read_only, "read-only managed values stay read-only");
    check(!godot.annotations.property.hasCustomSetter(sealed), "read-only managed values have no setter");
    check(godot.annotations.property.setterFn(ReadOnlyManagedOwner, "name") == null, "read-only managed values expose no setter");
    check(!godot.annotations.property.hasCustomDeinit(sealed), "best-effort cleanup is not a custom hook");

    // Descriptor validation resolves the field's conversion capabilities.
    _ = godot.annotations.property.descriptors(CleanupOwner);
}

/// Compile-only best-effort engine paths; managed values are never read.
fn checkBestEffortEnginePaths() void {
    const undefined_owner: *BestEffortOwner = undefined;
    godot.annotations.property.setterFn(BestEffortOwner, "string").?(undefined_owner, @as(godot.builtins.String, undefined));
    godot.annotations.property.setterFn(BestEffortOwner, "variant").?(undefined_owner, @as(godot.builtins.Variant, undefined));
    godot.annotations.property.setterFn(BestEffortOwner, "ref").?(undefined_owner, @as(godot.ownership.Ref(godot.classes.core.RefCounted), undefined));
    godot.annotations.deinitPropertyFields(BestEffortOwner, undefined_owner);
    const undefined_read_only: *ReadOnlyManagedOwner = undefined;
    godot.annotations.deinitPropertyFields(ReadOnlyManagedOwner, undefined_read_only);
}

/// Compile-only property lifetime coverage; generic RefCounted helpers are
/// covered by `tests/ownership.zig`.
fn checkOwnershipRuntimePaths() void {
    var owner: RefLifetimeOwner = .{};
    godot.annotations.deinitPropertyFields(RefLifetimeOwner, &owner);
}

/// Compile-only `.init` and creation-failure cleanup coverage.
fn checkInitializerEnginePaths() void {
    var owner: BuiltinInitializerOwner = .{};
    var dummy_base: void = {};
    godot.annotations.initPropertyFields(BuiltinInitializerOwner, void, &owner, &dummy_base);
    godot.annotations.property.deinitPropertyInitializerValues(BuiltinInitializerOwner, &owner);
}

/// Typed container properties: `.element` / `.key` / `.value` derive the
/// container hint metadata; hidden properties and explicit hints opt out.
const ContainerHintOwner = struct {
    int_array: godot.annotations.Property(godot.builtins.Array, .{
        .usage = .exported,
        .element = i32,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    node_array: godot.annotations.Property(godot.builtins.Array, .{
        .usage = .exported,
        .element = ?*godot.classes.core.Node,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    resource_array: godot.annotations.Property(godot.builtins.Array, .{
        .usage = .exported,
        .element = ?*godot.classes.core.Resource,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    object_array: godot.annotations.Property(godot.builtins.Array, .{
        .usage = .exported,
        .element = ?*godot.classes.core.Object,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    enum_array: godot.annotations.Property(godot.builtins.Array, .{
        .usage = .exported,
        .element = HintMode,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    flags_array: godot.annotations.Property(godot.builtins.Array, .{
        .usage = .exported,
        .element = HintFlags,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    variant_array: godot.annotations.Property(godot.builtins.Array, .{
        .usage = .exported,
        .element = godot.builtins.Variant,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    hidden_array: godot.annotations.Property(godot.builtins.Array, .{
        .usage = .none,
        .element = i32,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    explicit_array: godot.annotations.Property(godot.builtins.Array, .{
        .usage = .exported,
        .hint = .none,
        .hint_string = "custom",
        .element = i32,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    plain_array: godot.annotations.Property(godot.builtins.Array, .{
        .usage = .exported,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    pair_dict: godot.annotations.Property(godot.builtins.Dictionary, .{
        .usage = .exported,
        .key = godot.builtins.String,
        .value = i32,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    key_dict: godot.annotations.Property(godot.builtins.Dictionary, .{
        .usage = .exported,
        .key = godot.builtins.String,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    value_dict: godot.annotations.Property(godot.builtins.Dictionary, .{
        .usage = .exported,
        .value = i32,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    untyped_dict: godot.annotations.Property(godot.builtins.Dictionary, .{
        .usage = .exported,
        .key = godot.builtins.Variant,
        .value = godot.builtins.Variant,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    mode_converter_array: godot.annotations.Property(godot.builtins.Array, .{
        .usage = .exported,
        .element = ModeConverter,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    flags_converter_array: godot.annotations.Property(godot.builtins.Array, .{
        .usage = .exported,
        .element = FlagsConverter,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
};

fn checkContainerHints() void {
    const descs = godot.annotations.property.descriptors(ContainerHintOwner);
    check(descs.len == 16, "container-hint checks must cover every Property field");

    check(descs[0].hint == .array_type, "Array(i32) must use the Array hint");
    check(std.mem.eql(u8, descs[0].hint_string, "2/0:"), "Array(i32) hint string must encode the int element");
    check(descs[0].class_name == null, "container hints must not set a property class name");

    check(std.mem.eql(u8, descs[1].hint_string, "24/34:Node"), "Array(?*Node) hint string must use the node picker");
    check(std.mem.eql(u8, descs[2].hint_string, "24/17:Resource"), "Array(?*Resource) hint string must use the resource picker");
    check(std.mem.eql(u8, descs[3].hint_string, "24/17:Object"), "other object classes must fall back to the resource picker");
    check(std.mem.eql(u8, descs[4].hint_string, "2/2:Idle:0,Running:3"), "enum elements must keep the resolved enum hint string");
    check(std.mem.eql(u8, descs[5].hint_string, "2/6:First:1,Second:2"), "bitfield elements must keep the resolved flags hint string");

    check(descs[6].hint == .none, "a Variant element means an untyped array and must not derive a hint");
    check(std.mem.eql(u8, descs[6].hint_string, ""), "untyped arrays must keep an empty hint string");

    check(descs[7].hint == .array_type, "hidden properties keep the derived container hint");
    check(std.mem.eql(u8, descs[7].hint_string, "2/0:"), "hidden properties keep the derived container hint string");

    check(descs[8].hint == .none, "an explicit hint must win over the element-derived hint");
    check(std.mem.eql(u8, descs[8].hint_string, "custom"), "an explicit hint string must win over the element-derived hint");

    check(descs[9].hint == .none, "an Array property without '.element' must not derive a hint");
    check(std.mem.eql(u8, descs[9].hint_string, ""), "an Array property without '.element' keeps an empty hint string");

    check(descs[10].hint == .dictionary_type, "Dictionary(String, i32) must use the Dictionary hint");
    check(std.mem.eql(u8, descs[10].hint_string, "4/0:;2/0:"), "Dictionary(String, i32) hint string must join both sides");
    check(descs[10].class_name == null, "dictionary hints must not set a property class name");
    check(std.mem.eql(u8, descs[11].hint_string, "4/0:"), "a typed key with an untyped value must encode only the key spec");
    check(std.mem.eql(u8, descs[12].hint_string, ";2/0:"), "a typed value with an untyped key must keep the empty key spec");
    check(descs[13].hint == .none, "Dictionary(Variant, Variant) is untyped and must not derive a hint");
    check(std.mem.eql(u8, descs[13].hint_string, ""), "untyped dictionaries must keep an empty hint string");

    // Converter element hints follow the engine representation, not the struct
    // declared by the converter.
    check(std.mem.eql(u8, descs[14].hint_string, "2/2:Idle:0,Running:3"), "enum-engine converter elements must keep the engine enum hint");
    check(std.mem.eql(u8, descs[15].hint_string, "2/6:First:1,Second:2"), "bitfield-engine converter elements must keep the engine flags hint");
}

/// Same-class `Constants` labels flow into container element and key/value
/// hints: the owner class must be threaded through the container resolvers.
const LabeledContainerOwner = struct {
    pub const ConstantsDecl = godot.annotations.Constants(struct {
        pub const Mode = HintMode;
    }, .{
        .labels = .{ .Mode = .{ .idle = "Rest", .running = "Go" } },
    });

    modes: godot.annotations.Property(godot.builtins.Array, .{
        .usage = .exported,
        .element = HintMode,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    mode_names: godot.annotations.Property(godot.builtins.Dictionary, .{
        .usage = .exported,
        .key = HintMode,
        .value = godot.builtins.String,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    by_mode: godot.annotations.Property(godot.builtins.Dictionary, .{
        .usage = .exported,
        .key = godot.builtins.String,
        .value = HintMode,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
};

fn checkLabeledContainerHints() void {
    const descs = godot.annotations.property.descriptors(LabeledContainerOwner);
    check(descs.len == 3, "labeled-container checks must cover every Property field");

    check(descs[0].hint == .array_type, "a labeled Array element must keep the Array hint");
    check(std.mem.eql(u8, descs[0].hint_string, "2/2:Rest:0,Go:3"), "Array element labels must come from the owner Constants");
    check(descs[0].class_name == null, "container hints must not set a property class name");

    check(descs[1].hint == .dictionary_type, "a labeled Dictionary key must keep the Dictionary hint");
    check(std.mem.eql(u8, descs[1].hint_string, "2/2:Rest:0,Go:3;4/0:"), "Dictionary key labels must come from the owner Constants");

    check(descs[2].hint == .dictionary_type, "a labeled Dictionary value must keep the Dictionary hint");
    check(std.mem.eql(u8, descs[2].hint_string, "4/0:;2/2:Rest:0,Go:3"), "Dictionary value labels must come from the owner Constants");
}

/// Element converter used to pin that a wrapper property hint follows the
/// element's engine representation.
const Duration = struct {
    millis: i32,

    pub const GodotConversion = godot.annotations.Conversion(.{
        .engine = i32,
        .to_engine = toEngine,
        .take_to_engine = takeToEngine,
        .from_engine = fromEngine,
    });

    fn toEngine(self: *const Duration) i32 {
        return self.millis;
    }

    fn takeToEngine(self: *Duration) i32 {
        return self.millis;
    }

    fn fromEngine(value: i32) Duration {
        return .{ .millis = value };
    }
};

/// Element converters whose engine representation is an enum or bitfield;
/// container hints must follow the engine representation, not the struct.
const ModeConverter = struct {
    mode: HintMode,

    pub const GodotConversion = godot.annotations.Conversion(.{
        .engine = HintMode,
        .to_engine = toEngine,
        .take_to_engine = takeToEngine,
        .from_engine = fromEngine,
    });

    fn toEngine(self: *const ModeConverter) HintMode {
        return self.mode;
    }

    fn takeToEngine(self: *ModeConverter) HintMode {
        return self.mode;
    }

    fn fromEngine(mode: HintMode) ModeConverter {
        return .{ .mode = mode };
    }
};

const FlagsConverter = struct {
    flags: HintFlags,

    pub const GodotConversion = godot.annotations.Conversion(.{
        .engine = HintFlags,
        .to_engine = toEngine,
        .take_to_engine = takeToEngine,
        .from_engine = fromEngine,
    });

    fn toEngine(self: *const FlagsConverter) HintFlags {
        return self.flags;
    }

    fn takeToEngine(self: *FlagsConverter) HintFlags {
        return self.flags;
    }

    fn fromEngine(flags: HintFlags) FlagsConverter {
        return .{ .flags = flags };
    }
};

/// A converter to `Array` whose `Element` declaration is not a type; the hint
/// resolver must ignore the declaration instead of treating it as a container.
const NotATypeContainer = struct {
    engine: godot.builtins.Array,

    pub const Element = 3;

    pub const GodotConversion = godot.annotations.Conversion(.{
        .engine = godot.builtins.Array,
        .to_engine = borrowEngine,
        .take_to_engine = takeEngine,
        .from_engine = adoptFromEngine,
        .cleanup = deinit,
    });

    fn borrowEngine(self: *const NotATypeContainer) *const godot.builtins.Array {
        return &self.engine;
    }

    fn takeEngine(self: *NotATypeContainer) godot.builtins.Array {
        return self.engine;
    }

    fn adoptFromEngine(engine: godot.builtins.Array) NotATypeContainer {
        return .{ .engine = engine };
    }

    pub fn deinit(self: *NotATypeContainer) void {
        self.engine.deinit();
    }
};

/// Wrapper-typed container properties: the hint derives from the declared
/// conversion type's `Element`/`Key`/`Value` declarations. An explicit
/// `.element`/`.key`/`.value` option overrides only its own side.
const WrapperHintOwner = struct {
    numbers: godot.annotations.Property(godot.collections.Array(i32), .{
        .usage = .exported,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    durations: godot.annotations.Property(godot.collections.Array(Duration), .{
        .usage = .exported,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    scores: godot.annotations.Property(godot.collections.Dictionary(godot.builtins.String, i32), .{
        .usage = .exported,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    explicit: godot.annotations.Property(godot.collections.Array(i32), .{
        .usage = .exported,
        .hint = .none,
        .hint_string = "custom",
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    not_a_type: godot.annotations.Property(NotATypeContainer, .{
        .usage = .exported,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    key_override: godot.annotations.Property(godot.collections.Dictionary(godot.builtins.String, ?*godot.classes.core.Node), .{
        .usage = .exported,
        .key = godot.builtins.String,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
    element_override: godot.annotations.Property(godot.collections.Array(?*godot.classes.core.Node), .{
        .usage = .exported,
        .element = i32,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
};

fn checkWrapperContainerHints() void {
    const descs = godot.annotations.property.descriptors(WrapperHintOwner);
    check(descs.len == 7, "wrapper-hint checks must cover every Property field");

    check(descs[0].value_type == godot.collections.Array(i32), "wrapper properties must keep the wrapper as the value type");
    check(descs[0].hint == .array_type, "a wrapper Array(i32) property must derive the Array hint");
    check(std.mem.eql(u8, descs[0].hint_string, "2/0:"), "a wrapper Array(i32) hint must encode the declared element");
    check(descs[0].class_name == null, "wrapper container hints must not set a property class name");

    check(descs[1].hint == .array_type, "a wrapper over a converter element must still derive the Array hint");
    check(std.mem.eql(u8, descs[1].hint_string, "2/0:"), "a converter element must resolve through its engine type");

    check(descs[2].hint == .dictionary_type, "a wrapper Dictionary(String, i32) property must derive the Dictionary hint");
    check(std.mem.eql(u8, descs[2].hint_string, "4/0:;2/0:"), "a wrapper dictionary hint must join both declared sides");

    check(descs[3].hint == .none, "an explicit hint must win over the wrapper-derived hint");
    check(std.mem.eql(u8, descs[3].hint_string, "custom"), "an explicit hint string must win over the wrapper-derived hint");

    check(descs[4].hint == .none, "a non-type Element declaration must not derive a container hint");
    check(std.mem.eql(u8, descs[4].hint_string, ""), "a non-type Element declaration must keep an empty hint string");

    check(std.mem.eql(u8, descs[5].hint_string, "4/0:;24/34:Node"), "an explicit dictionary key must keep the declared value side");
    check(std.mem.eql(u8, descs[6].hint_string, "2/0:"), "an explicit array element must win over the declared element");
}

/// Owned `Ref` property storage: hints come from the conversion engine type and
/// `.best_effort` releases the stored wrapper. Engine calls are never executed.
const RefPropertyOwner = struct {
    resource: godot.annotations.Property(godot.ownership.Ref(godot.classes.core.Resource), .{
        .usage = .exported,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.init(null)),
    texture: godot.annotations.Property(godot.ownership.Ref(godot.classes.core.Texture2D), .{
        .usage = .exported,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.init(null)),
    extension: godot.annotations.Property(godot.ownership.Ref(RefCountedExtension), .{
        .usage = .exported,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.init(null)),
    node: godot.annotations.Property(?*godot.classes.core.Node, .{ .usage = .exported }) = .init(null),
};

fn checkRefProperty() void {
    const descs = godot.annotations.property.descriptors(RefPropertyOwner);
    check(descs.len == 4, "Ref property checks must cover every owner field");

    check(descs[0].value_type == godot.ownership.Ref(godot.classes.core.Resource), "Ref properties keep the owning wrapper as the value type");
    check(descs[0].hint == .resource_type, "Ref(Resource) must use the resource picker");
    check(std.mem.eql(u8, descs[0].hint_string, "Resource"), "Ref(Resource) hint string must name the engine class");
    check(descs[0].class_name != null and std.mem.eql(u8, descs[0].class_name.?, "Resource"), "Ref(Resource) class name must come from the engine class");
    check(descs[0].type == null, "Ref(Resource) keeps an automatic Variant type");
    check(conversion.variantType(descs[0].value_type) == .object, "Ref(Resource) stores the object Variant type");
    const engine_class = godot.reflect.objectClassOf(conversion.engineType(descs[0].value_type).?) orelse
        @compileError("property tests: Ref(Resource) must convert through an object pointer");
    check(engine_class == godot.classes.core.Resource, "Ref(Resource) converts through the Resource engine pointer");

    check(descs[1].hint == .resource_type, "Ref(Texture2D) must use the resource picker");
    check(std.mem.eql(u8, descs[1].hint_string, "Texture2D"), "Ref(Texture2D) hint string must name the engine class");
    check(descs[1].class_name != null and std.mem.eql(u8, descs[1].class_name.?, "Texture2D"), "Ref(Texture2D) class name");

    check(descs[2].hint == .none and std.mem.eql(u8, descs[2].hint_string, ""), "Ref over a non-Resource class has no picker hint");
    check(descs[2].class_name != null and std.mem.eql(u8, descs[2].class_name.?, "RefCountedExtension"), "Ref extension class name");

    check(descs[3].hint == .node_type, "non-RefCounted object pointers stay valid property storage");

    const set = godot.annotations.property.setterFn(RefPropertyOwner, "resource") orelse @compileError("property tests: Ref properties must have a best-effort setter");
    check(@TypeOf(set) == fn (*RefPropertyOwner, godot.ownership.Ref(godot.classes.core.Resource)) void, "best-effort Ref setter shape");
    check(godot.annotations.property.deinitFn(RefPropertyOwner, "resource") == null, "best-effort Ref cleanup is not a custom hook");
}

/// Compile-only instantiation of the best-effort ownership helpers for `Ref`
/// values; the engine calls are analyzed, never executed.
fn checkRefOwnershipPaths() void {
    const Ref = godot.ownership.Ref(godot.classes.core.Resource);
    const undefined_owner: *RefPropertyOwner = undefined;
    godot.annotations.property.setterFn(RefPropertyOwner, "resource").?(undefined_owner, @as(Ref, undefined));
    var field: Ref = undefined;
    godot.annotations.property.setBestEffort(Ref, &field, undefined);
    godot.annotations.property.deinitBestEffort(Ref, &field);
    godot.annotations.deinitPropertyFields(RefPropertyOwner, undefined_owner);
}

/// Indexed-accessor fixture: the `.index` option is engine metadata, and the
/// accessor-name helper derives `get_`/`set_` engine names from the field name.
const IndexedOwner = struct {
    plain: godot.annotations.Property(u32, .{ .usage = .exported }) = .init(1),
    indexed: godot.annotations.Property(u32, .{
        .usage = .exported,
        .index = 3,
    }) = .init(2),
    sealed_indexed: godot.annotations.Property(u32, .{
        .usage = .exported,
        .index = 5,
        .read_only = true,
    }) = .init(3),
};

fn checkIndexAndAccessorNames() void {
    const property = godot.annotations.property;

    const plain = @FieldType(IndexedOwner, "plain");
    check(plain.index == -1, "an omitted .index must mean no index (-1)");
    const indexed = @FieldType(IndexedOwner, "indexed");
    check(indexed.index == 3, "an explicit .index must be exposed on the wrapper");
    check(@FieldType(IndexedOwner, "sealed_indexed").index == 5, "a read-only field keeps its index");

    const descs = property.descriptors(IndexedOwner);
    check(descs.len == 3, "index checks must cover every Property field");
    check(descs[0].index == -1, "a descriptor without .index must report -1");
    check(descs[1].index == 3, "a descriptor must carry the declared .index");
    check(descs[2].index == 5, "a read-only descriptor must carry the declared .index");

    check(std.mem.eql(u8, property.accessorName(.get, "health"), "get_health"), "getter name of a snake field");
    check(std.mem.eql(u8, property.accessorName(.set, "health"), "set_health"), "setter name of a snake field");
    check(std.mem.eql(u8, property.accessorName(.get, "healthBar"), "get_health_bar"), "getter name converts camelCase fields");
    check(std.mem.eql(u8, property.accessorName(.set, "shorthand"), "set_shorthand"), "setter name of a plain field");

    // Field helpers are the generated-accessor bodies: getter thunk and setter
    // thunk with the declared ownership mode.
    var owner: IndexedOwner = .{};
    check(property.getFieldValue(IndexedOwner, "indexed", &owner) == 2, "getFieldValue must read the stored value");
    property.setFieldValue(IndexedOwner, "indexed", &owner, 9);
    check(owner.indexed.value == 9, "setFieldValue must write through the declared setter");
    check(property.getFieldValue(IndexedOwner, "plain", &owner) == 1, "getFieldValue must read a non-indexed field");
    property.setFieldValue(IndexedOwner, "plain", &owner, 4);
    check(owner.plain.value == 4, "setFieldValue must write a non-indexed field");
}

fn checkReverts() void {
    const property = godot.annotations.property;

    const health = @FieldType(RevertOwner, "health");
    const mana = @FieldType(RevertOwner, "mana");
    const plain = @FieldType(RevertOwner, "plain");
    check(health.revert_mode == .default, "`.revert = .default` mode");
    check(mana.revert_mode == .custom, "revert function mode");
    check(plain.revert_mode == .none, "an omitted `.revert` normalizes to none");
    check(property.hasCustomRevert(mana), "hasCustomRevert must see a function");
    check(!property.hasCustomRevert(health), "`.default` is not a custom hook");

    const revert_fields = property.findRevertFields(RevertOwner);
    check(revert_fields.len == 3, "findRevertFields must list only fields that declare `.revert`");
    check(std.mem.eql(u8, revert_fields[0].field_name, "health"), "revert table order 1");
    check(std.mem.eql(u8, revert_fields[0].godot_name, "health"), "revert table default engine name");
    check(revert_fields[0].mode == .default, "revert table default mode");
    check(std.mem.eql(u8, revert_fields[1].field_name, "mana"), "revert table order 2");
    check(std.mem.eql(u8, revert_fields[1].godot_name, "ManaPool"), "revert table explicit engine name");
    check(revert_fields[1].mode == .custom, "revert table custom mode");
    check(std.mem.eql(u8, revert_fields[2].field_name, "bonus"), "hidden revert fields are listed too");

    const hook = property.revertFn(RevertOwner, "mana") orelse
        @compileError("property tests: a custom revert hook must resolve");
    check(@TypeOf(hook) == fn (*const RevertOwner) i32, "revert hook shape");
    check(property.revertFn(RevertOwner, "health") == null, "a `.default` field exposes no hook");

    // `.custom` is not restricted to trivial types: the hook result is borrowed,
    // so a managed builtin is accepted and the callback copies it.
    check(
        property.hasCustomRevert(@FieldType(BorrowedRevertOwner, "label")),
        "a custom revert hook over a managed builtin is accepted",
    );
    const borrowed_hook = property.revertFn(BorrowedRevertOwner, "label") orelse
        @compileError("property tests: a managed-builtin revert hook must resolve");
    check(
        @TypeOf(borrowed_hook) == fn (*const BorrowedRevertOwner) godot.builtins.String,
        "custom revert hook keeps the declared value type",
    );

    const descs = property.descriptors(RevertOwner);
    check(descs[0].revert_mode == .default, "descriptor revert mode 1");
    check(descs[1].revert_mode == .custom, "descriptor revert mode 2");
    check(descs[2].revert_mode == .default and usageBits(descs[2].usage) == 0, "hidden revert descriptor");
    check(descs[3].revert_mode == .none, "descriptor without revert");

    var owner: RevertOwner = .{};
    owner.health.value = 7;
    check(property.revertValue(RevertOwner, "health", &owner) == 100, "`.default` must materialize the comptime field default");
    check(property.revertValue(RevertOwner, "mana", &owner) == 8, "a custom hook must run with the owner");
}

fn comptimeChecks() void {
    @setEvalBranchQuota(500_000);
    checkUsageNormalization();
    checkVariantTypeOverride();
    checkVariantValueProperty();
    checkDiscovery();
    checkDescriptors();
    checkAccessors();
    checkIndexAndAccessorNames();
    checkReverts();
    checkReadOnly();
    checkInitializers();
    checkMarkerIdentity();
    checkLifetime();
    checkBestEffortPolicy();
    checkRefProperty();
    checkGroups();
    checkGroupOptions();
    checkNestedDepthZeroFamily();
    checkNoMarkerLayout();
    checkEnumHints();
    checkContainerHints();
    checkLabeledContainerHints();
    checkWrapperContainerHints();
}

const GroupedOwner = struct {
    pub const Groups = godot.annotations.PropertyGroups(.{
        .{
            .name = "Combat",
            .fields = .{"health"},
            .groups = .{
                .{
                    .name = "Vitals",
                    .fields = .{"stamina"},
                    .groups = .{
                        .{ .name = "Crit", .fields = .{"crit"} },
                    },
                },
            },
        },
    });

    health: godot.annotations.Property(i32, .{ .usage = .exported }) = .init(100),
    stamina: godot.annotations.Property(f32, .{ .usage = .exported }) = .init(50),
    crit: godot.annotations.Property(i32, .{ .usage = .exported }) = .init(5),
};

fn checkGroups() void {
    const entries = godot.annotations.property.layout(GroupedOwner);
    check(entries.len == 6, "PropertyGroups layout must emit nested section and field entries");
    switch (entries[0]) {
        .section => |section| {
            check(section.depth == 0, "top-level group depth must be 0");
            check(std.mem.eql(u8, section.name, "Combat"), "top-level group name");
            check(section.prefix.len == 0, "a group without .prefix must have an empty prefix");
            check(!section.is_subgroup, "a top-level group must not be a subgroup");
        },
        .field => @compileError("property tests: expected a group entry first"),
    }
    switch (entries[1]) {
        .field => |index| check(index == 0, "first group field must be the health descriptor"),
        .section => @compileError("property tests: expected the health field entry"),
    }
    switch (entries[2]) {
        .section => |section| {
            check(section.depth == 1, "nested group depth must be 1");
            check(std.mem.eql(u8, section.name, "Vitals"), "nested group name");
            check(section.prefix.len == 0, "a nested group without .prefix must have an empty prefix");
            check(section.is_subgroup, "a nested group must be a subgroup");
        },
        .field => @compileError("property tests: expected the nested group entry"),
    }
    switch (entries[3]) {
        .field => |index| check(index == 1, "nested group field must be the stamina descriptor"),
        .section => @compileError("property tests: expected the stamina field entry"),
    }
    switch (entries[4]) {
        .section => |section| {
            check(section.depth == 2, "nested subgroup depth must be 2");
            check(std.mem.eql(u8, section.name, "Crit"), "nested subgroup name");
            check(section.prefix.len == 0, "a nested subgroup without .prefix must have an empty prefix");
            check(section.is_subgroup, "a nested subgroup must be a subgroup");
        },
        .field => @compileError("property tests: expected the nested subgroup entry"),
    }
    switch (entries[5]) {
        .field => |index| check(index == 2, "nested subgroup field must be the crit descriptor"),
        .section => @compileError("property tests: expected the crit field entry"),
    }
}

const GroupOptionsOwner = struct {
    pub const Groups = godot.annotations.PropertyGroups(.{
        .{
            .name = "Combat",
            .prefix = "combat/",
            .depth = 3,
            .fields = .{"health"},
            .groups = .{
                .{ .name = "Vitals", .prefix = "vitals/", .fields = .{"stamina"} },
                .{ .name = "Crit", .depth = 7, .fields = .{"crit"} },
            },
        },
    });

    health: godot.annotations.Property(i32, .{
        .usage = .exported,
        .name = "combat/health",
    }) = .init(100),
    stamina: godot.annotations.Property(f32, .{
        .usage = .exported,
        .name = "vitals/stamina",
    }) = .init(50),
    crit: godot.annotations.Property(i32, .{ .usage = .exported }) = .init(5),
};

fn checkGroupOptions() void {
    const entries = godot.annotations.property.layout(GroupOptionsOwner);
    check(entries.len == 6, "group prefix/depth layout must emit nested section and field entries");
    switch (entries[0]) {
        .section => |section| {
            check(std.mem.eql(u8, section.name, "Combat"), "prefixed top-level group name");
            check(section.depth == 3, "explicit .depth must override the top-level group depth");
            check(std.mem.eql(u8, section.prefix, "combat/"), "explicit .prefix must reach the section");
            check(section.prefix.ptr[section.prefix.len] == 0, ".prefix must be copied to a sentinel string");
            check(!section.is_subgroup, "explicit .depth must not change the top-level section family");
        },
        .field => @compileError("property tests: expected the prefixed group entry"),
    }
    switch (entries[1]) {
        .field => |index| check(index == 0, "prefixed group field must be the health descriptor"),
        .section => @compileError("property tests: expected the prefixed group field entry"),
    }
    switch (entries[2]) {
        .section => |section| {
            check(std.mem.eql(u8, section.name, "Vitals"), "prefixed nested group name");
            check(section.depth == 1, "a nested group without .depth keeps its nesting depth");
            check(std.mem.eql(u8, section.prefix, "vitals/"), "nested .prefix must reach the section");
            check(section.is_subgroup, "a nested group stays a subgroup");
        },
        .field => @compileError("property tests: expected the prefixed nested group entry"),
    }
    switch (entries[3]) {
        .field => |index| check(index == 1, "prefixed nested group field must be the stamina descriptor"),
        .section => @compileError("property tests: expected the prefixed nested group field entry"),
    }
    switch (entries[4]) {
        .section => |section| {
            check(std.mem.eql(u8, section.name, "Crit"), "depth-only nested group name");
            check(section.depth == 7, "explicit .depth must override the nested group depth");
            check(section.prefix.len == 0, "a nested group without .prefix keeps an empty prefix");
            check(section.is_subgroup, "an explicit .depth must not change the nested section family");
        },
        .field => @compileError("property tests: expected the depth-only nested group entry"),
    }
    switch (entries[5]) {
        .field => |index| check(index == 2, "depth-only group field must be the crit descriptor"),
        .section => @compileError("property tests: expected the depth-only group field entry"),
    }
}

/// A nested section with `.depth = 0` only overrides the indent; it stays a
/// subgroup.
const NestedDepthZeroOwner = struct {
    pub const Groups = godot.annotations.PropertyGroups(.{
        .{
            .name = "Combat",
            .fields = .{"health"},
            .groups = .{
                .{ .name = "Vitals", .depth = 0, .fields = .{"stamina"} },
            },
        },
    });

    health: godot.annotations.Property(i32, .{ .usage = .exported }) = .init(100),
    stamina: godot.annotations.Property(f32, .{ .usage = .exported }) = .init(50),
};

fn checkNestedDepthZeroFamily() void {
    const entries = godot.annotations.property.layout(NestedDepthZeroOwner);
    check(entries.len == 4, "nested depth-zero layout must emit both sections and their fields");
    switch (entries[2]) {
        .section => |section| {
            check(section.depth == 0, "a nested `.depth = 0` must override the indent");
            check(section.is_subgroup, "a nested `.depth = 0` must stay a subgroup");
        },
        .field => @compileError("property tests: expected the depth-zero nested section"),
    }
}

fn checkNoMarkerLayout() void {
    const entries = godot.annotations.property.layout(CheckOwner);
    check(entries.len == 3, "layout must keep only visible fields when no marker exists");
    switch (entries[0]) {
        .field => |index| check(index == 1, "no-marker layout must keep field declaration order (1)"),
        .section => @compileError("property tests: unexpected section without a marker"),
    }
    switch (entries[1]) {
        .field => |index| check(index == 2, "no-marker layout must keep field declaration order (2)"),
        .section => @compileError("property tests: unexpected section without a marker"),
    }
    switch (entries[2]) {
        .field => |index| check(index == 3, "no-marker layout must keep field declaration order (3)"),
        .section => @compileError("property tests: unexpected section without a marker"),
    }
}

const HintMode = enum(i32) { idle, running = 3 };
const HintFlags = bitpack struct(u32) {
    first: bool = false,
    second: bool = false,
    _pad0: u30 = 0,
};

const UnregisteredMode = enum(i32) { idle, running = 3 };
const OtherMode = enum(i32) { alpha, beta = 2 };

const OtherConstantsOwner = struct {
    pub const ConstantsDecl = godot.annotations.Constants(struct {
        pub const Mode = OtherMode;
    }, .{});
};

const NodeExtension = struct {
    pub const Extends = godot.classes.core.Node;
    pub const GodotClassName = "CustomNode";
    base: godot.annotations.Base(Extends) = .{},
};

const ResourceExtension = struct {
    pub const Extends = godot.classes.core.Resource;
    pub const GodotClassName = "CustomResource";
    base: godot.annotations.Base(Extends) = .{},
};

const HintOwner = struct {
    pub const ConstantsDecl = godot.annotations.Constants(struct {
        pub const Mode = HintMode;
        pub const Flags = HintFlags;
    }, .{});

    mode: godot.annotations.Property(HintMode, .{ .usage = .exported }) = .init(.idle),
    flags: godot.annotations.Property(HintFlags, .{ .usage = .exported }) = .init(.{}),
    hidden_mode: godot.annotations.Property(HintMode, .{ .usage = .none }) = .init(.idle),
    explicit_mode: godot.annotations.Property(HintMode, .{
        .usage = .exported,
        .hint = .none,
        .hint_string = "Idle,Running",
    }) = .init(.idle),
    unregistered: godot.annotations.Property(UnregisteredMode, .{ .usage = .exported }) = .init(.idle),
    cross_class: godot.annotations.Property(OtherMode, .{ .usage = .exported }) = .init(.alpha),
    node: godot.annotations.Property(?*godot.classes.core.Node, .{ .usage = .exported }) = .init(null),
    resource: godot.annotations.Property(godot.ownership.Ref(godot.classes.core.Resource), .{
        .usage = .exported,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.init(null)),
    plain_object: godot.annotations.Property(?*godot.classes.core.Object, .{ .usage = .exported }) = .init(null),
    ref_counted: godot.annotations.Property(godot.ownership.Ref(godot.classes.core.RefCounted), .{
        .usage = .exported,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.init(null)),
    node_ext: godot.annotations.Property(?*NodeExtension, .{ .usage = .exported }) = .init(null),
    resource_ext: godot.annotations.Property(godot.ownership.Ref(ResourceExtension), .{
        .usage = .exported,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.init(null)),
    ref_ext: godot.annotations.Property(godot.ownership.Ref(RefCountedExtension), .{
        .usage = .exported,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(.init(null)),
};

fn checkEnumHints() void {
    const descs = godot.annotations.property.descriptors(HintOwner);
    check(descs[0].hint == .@"enum", "Constants enum type must set the enum hint");
    check(std.mem.eql(u8, descs[0].hint_string, "Idle:0,Running:3"), "enum hint string");
    check(descs[0].usage.class_is_enum, "enum hint must set CLASS_IS_ENUM");
    check(descs[0].class_name != null and std.mem.eql(u8, descs[0].class_name.?, "HintOwner.Mode"), "enum class name");

    check(descs[1].hint == .flags, "Constants bitfield type must set the flags hint");
    check(std.mem.eql(u8, descs[1].hint_string, "First:1,Second:2"), "bitfield hint string");
    check(descs[1].usage.class_is_bitfield, "bitfield hint must set CLASS_IS_BITFIELD");
    check(descs[1].class_name != null and std.mem.eql(u8, descs[1].class_name.?, "HintOwner.Flags"), "bitfield class name");

    check(descs[2].hint == .@"enum", "hidden enum property keeps its derived hint");
    check(std.mem.eql(u8, descs[2].hint_string, "Idle:0,Running:3"), "hidden enum hint string");
    check(descs[2].class_name != null and std.mem.eql(u8, descs[2].class_name.?, "HintOwner.Mode"), "hidden enum keeps its class name");
    check(usageBits(descs[2].usage) == 0, "hidden enum property must stay hidden");

    check(descs[3].hint == .none, "explicit hint must disable automatic enum wiring");
    check(std.mem.eql(u8, descs[3].hint_string, "Idle,Running"), "explicit hint string must be kept");
    check(descs[3].class_name == null, "explicit hint must not add an enum class name");
    check(usageBits(descs[3].usage) == usageBits(.{ .storage = true, .editor = true }), "explicit hint must not add enum usage bits");

    check(descs[4].hint == .@"enum", "unregistered enum type must still get the enum hint");
    check(std.mem.eql(u8, descs[4].hint_string, "Idle:0,Running:3"), "unregistered enum hint string");
    check(descs[4].class_name == null, "unregistered enum must not claim a class name");
    check(!descs[4].usage.class_is_enum, "unregistered enum must not set CLASS_IS_ENUM");

    check(descs[5].hint == .@"enum", "cross-class enum type must get the enum hint");
    check(std.mem.eql(u8, descs[5].hint_string, "Alpha:0,Beta:2"), "cross-class enum hint string");
    check(descs[5].class_name == null, "cross-class enum must not claim this class's enum name");
    check(!descs[5].usage.class_is_enum, "cross-class enum must not set CLASS_IS_ENUM");

    check(descs[6].hint == .node_type, "Node pointers must get the node picker hint");
    check(std.mem.eql(u8, descs[6].hint_string, "Node"), "Node hint string");
    check(descs[6].class_name != null and std.mem.eql(u8, descs[6].class_name.?, "Node"), "Node class name");

    check(descs[7].hint == .resource_type, "Ref(Resource) must derive the resource picker hint");
    check(std.mem.eql(u8, descs[7].hint_string, "Resource"), "Ref(Resource) hint string");
    check(descs[7].class_name != null and std.mem.eql(u8, descs[7].class_name.?, "Resource"), "Ref(Resource) class name");
    check(descs[7].type == null, "Ref(Resource) keeps an automatic Variant type");
    check(conversion.variantType(descs[7].value_type) == .object, "Ref(Resource) stores the object Variant type");

    check(descs[8].hint == .none, "plain object pointers must not get a picker hint");
    check(std.mem.eql(u8, descs[8].hint_string, ""), "plain object pointers keep an empty hint string");
    check(descs[8].class_name != null and std.mem.eql(u8, descs[8].class_name.?, "Object"), "plain object class name");

    check(descs[9].hint == .none, "Ref(RefCounted) must not get a picker hint");
    check(descs[9].class_name != null and std.mem.eql(u8, descs[9].class_name.?, "RefCounted"), "Ref(RefCounted) class name");

    check(descs[10].hint == .node_type, "extension Node pointers must get the node picker hint");
    check(std.mem.eql(u8, descs[10].hint_string, "CustomNode"), "extension Node hint string uses GodotClassName");
    check(descs[10].class_name != null and std.mem.eql(u8, descs[10].class_name.?, "CustomNode"), "extension Node class name");

    check(descs[11].hint == .resource_type, "Ref over an extension Resource must get the resource picker hint");
    check(std.mem.eql(u8, descs[11].hint_string, "CustomResource"), "extension Resource hint string uses GodotClassName");
    check(descs[11].class_name != null and std.mem.eql(u8, descs[11].class_name.?, "CustomResource"), "extension Resource class name");

    check(descs[12].hint == .none, "Ref over a non-Resource extension must not get a picker hint");
    check(descs[12].class_name != null and std.mem.eql(u8, descs[12].class_name.?, "RefCountedExtension"), "extension RefCounted class name");
}

comptime {
    comptimeChecks();
    _ = &checkBestEffortEnginePaths;
    _ = &checkOwnershipRuntimePaths;
    _ = &checkRefOwnershipPaths;
    _ = &checkInitializerEnginePaths;
}

test "Property.set honors the declared set mode" {
    cleared_count = 0;
    var owner: CleanupOwner = .{};
    owner.value.set(.{ .value = 7 });
    try std.testing.expectEqual(@as(usize, 1), cleared_count);
    try std.testing.expectEqual(@as(i32, 7), owner.value.get().value);

    const Plain = godot.annotations.Property(u32, .{ .usage = .none });
    var plain: Plain = .init(1);
    plain.set(2);
    try std.testing.expectEqual(@as(u32, 2), plain.get());

    var raw: Plain = .init(3);
    raw.setRaw(4);
    try std.testing.expectEqual(@as(u32, 4), raw.get());
}

test "best-effort setter releases the replaced struct value" {
    var owner: BestEffortProbeOwner = .{};
    const set = godot.annotations.property.setterFn(BestEffortProbeOwner, "probe").?;

    // The replaced value's `deinit` runs before the replacement is stored, so
    // the field reports the fresh value afterwards.
    var replaced: u32 = 0;
    owner.probe.value = .{ .replaced_count = &replaced };
    set(&owner, .{});
    try std.testing.expectEqual(@as(u32, 1), replaced);
    try std.testing.expect(!owner.probe.value.deinit_called);

    godot.annotations.deinitPropertyFields(BestEffortProbeOwner, &owner);
    try std.testing.expect(owner.probe.value.deinit_called);

    // The direct helper follows the same replacement contract.
    var direct_replaced: u32 = 0;
    var direct: DeinitProbe = .{ .replaced_count = &direct_replaced };
    godot.annotations.property.setBestEffort(DeinitProbe, &direct, .{});
    try std.testing.expectEqual(@as(u32, 1), direct_replaced);
    try std.testing.expect(!direct.deinit_called);
    godot.annotations.property.deinitBestEffort(DeinitProbe, &direct);
    try std.testing.expect(direct.deinit_called);
}

test "revert values come from the hook or the comptime field default" {
    var owner: RevertOwner = .{};
    owner.health.value = 11;
    try std.testing.expectEqual(@as(i32, 100), godot.annotations.property.revertValue(RevertOwner, "health", &owner));
    try std.testing.expectEqual(@as(i32, 12), godot.annotations.property.revertValue(RevertOwner, "mana", &owner));
}

test "creation-failure cleanup releases only initialized best-effort values" {
    var owner: InitializedCleanupOwner = .{};
    var initialized_count: u32 = 0;
    var defaulted_count: u32 = 0;
    owner.initialized.value = .{ .replaced_count = &initialized_count };
    owner.defaulted.value = .{ .replaced_count = &defaulted_count };

    godot.annotations.property.deinitPropertyInitializerValues(InitializedCleanupOwner, &owner);

    try std.testing.expectEqual(@as(u32, 1), initialized_count);
    try std.testing.expect(owner.initialized.value.deinit_called);
    try std.testing.expectEqual(@as(u32, 0), defaulted_count);
    try std.testing.expect(!owner.defaulted.value.deinit_called);
    try std.testing.expectEqual(@as(u32, 0), owner.hook_calls);
    try std.testing.expect(!owner.hooked.value.deinit_called);
}

test "conditional Property.deinit method shapes" {
    // A custom hook receives the owner and a pointer to the stored value.
    var custom_owner: HookOwner = .{};
    custom_owner.probe.deinit(&custom_owner);
    try std.testing.expect(custom_owner.probe.value.hook_called);
    try std.testing.expect(custom_owner.hook_owner_ok);
    custom_owner.plain.deinit(&custom_owner);
    try std.testing.expect(custom_owner.plain_deinit_called);
    try std.testing.expect(custom_owner.plain_value_ok);

    // `.best_effort` cleans the stored value and takes no owner.
    var best_effort_owner: FieldLifetimeOwner = .{};
    best_effort_owner.probe.deinit();
    try std.testing.expect(best_effort_owner.probe.value.deinit_called);
    try std.testing.expect(!best_effort_owner.accessor.value.deinit_called);

    // `.none` is a callable no-op method.
    var none_owner: CheckOwner = .{};
    none_owner.count.deinit();
    try std.testing.expectEqual(@as(u32, 0), none_owner.count.get());

    // The bulk cleanup helper dispatches the same two-argument hook.
    var hook_owner: HookOwner = .{};
    godot.annotations.deinitPropertyFields(HookOwner, &hook_owner);
    try std.testing.expect(hook_owner.probe.value.hook_called);
    try std.testing.expect(hook_owner.hook_owner_ok);
    try std.testing.expect(!hook_owner.probe.value.deinit_called);
    try std.testing.expect(hook_owner.plain_value_ok);
}

test "best-effort lifecycle delegates to the marker cleanup hook" {
    cleared_count = 0;
    var owner: CleanupOwner = .{};
    const set = godot.annotations.property.setterFn(CleanupOwner, "value").?;

    set(&owner, .{ .value = 7 });
    try std.testing.expectEqual(@as(usize, 1), cleared_count);
    try std.testing.expectEqual(@as(i32, 7), owner.value.value.value);

    godot.annotations.deinitPropertyFields(CleanupOwner, &owner);
    try std.testing.expectEqual(@as(usize, 2), cleared_count);
}

const std = @import("std");

const godot = @import("../../godot.zig");
const conversion = @import("../../conversion.zig");
