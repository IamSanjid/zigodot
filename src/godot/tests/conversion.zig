//! Contract checks and compile-only coverage for `conversion.zig`.
//!
//! Compile-only analysis instantiates every encode/decode/borrow/transfer
//! primitive; the runtime tests only touch scalar Variant and ptrcall slots and
//! the scalar-engine probes, which need no engine initialization.

/// Scalar engine type; both conversion functions are exercised by the analysis
/// and by the scalar runtime round-trips below.
const Duration = struct {
    millis: i32,

    pub const GodotConversion = Conversion(.{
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

    fn fromEngine(millis: i32) Duration {
        return .{ .millis = millis };
    }
};

/// Managed-builtin engine type: `to_engine` aliases the engine value,
/// `take_to_engine` moves it out, `from_engine` adopts the owned value, and
/// `cleanup` releases an adopted handle.
const Label = struct {
    value: godot.builtins.String,

    pub const GodotConversion = Conversion(.{
        .engine = godot.builtins.String,
        .to_engine = toEngine,
        .take_to_engine = takeToEngine,
        .from_engine = fromEngine,
        .cleanup = deinit,
    });

    fn toEngine(self: *const Label) *const godot.builtins.String {
        return &self.value;
    }

    fn takeToEngine(self: *Label) godot.builtins.String {
        return self.value;
    }

    fn fromEngine(value: godot.builtins.String) Label {
        return .{ .value = value };
    }

    pub fn deinit(self: *Label) void {
        self.value.deinit();
    }
};

/// Optional non-RefCounted object-pointer engine type; the borrowed form is the
/// pointer itself, so call-scoped decode is allowed.
const NodeRef = struct {
    node: ?*godot.classes.core.Node,

    pub const GodotConversion = Conversion(.{
        .engine = ?*godot.classes.core.Node,
        .to_engine = toEngine,
        .take_to_engine = takeToEngine,
        .from_engine = fromEngine,
    });

    fn toEngine(self: *const NodeRef) ?*godot.classes.core.Node {
        return self.node;
    }

    fn takeToEngine(self: *NodeRef) ?*godot.classes.core.Node {
        return self.node;
    }

    fn fromEngine(node: ?*godot.classes.core.Node) NodeRef {
        return .{ .node = node };
    }
};

/// Optional RefCounted engine type: a storage/result converter whose
/// `from_engine` retains, whose `take_to_engine` transfers the reference, and
/// whose `cleanup` releases the retained reference.
const ResourceRef = struct {
    resource: ?*godot.classes.core.RefCounted,

    pub const GodotConversion = Conversion(.{
        .engine = ?*godot.classes.core.RefCounted,
        .to_engine = toEngine,
        .take_to_engine = takeToEngine,
        .from_engine = fromEngine,
        .cleanup = deinit,
    });

    fn toEngine(self: *const ResourceRef) ?*godot.classes.core.RefCounted {
        return self.resource;
    }

    fn takeToEngine(self: *ResourceRef) ?*godot.classes.core.RefCounted {
        const resource = self.resource;
        self.resource = null;
        return resource;
    }

    fn fromEngine(resource: ?*godot.classes.core.RefCounted) ResourceRef {
        godot.ownership.retainRefCounted(?*godot.classes.core.RefCounted, resource);
        return .{ .resource = resource };
    }

    pub fn deinit(self: *ResourceRef) void {
        godot.ownership.releaseRefCounted(?*godot.classes.core.RefCounted, self.resource);
        self.resource = null;
    }
};

/// Converter whose engine representation is a managed builtin. It owns the
/// adopted handle and releases it through `cleanup`; only transfer/result and
/// stored positions may use it.
const Numbers = struct {
    inner: godot.builtins.Array,

    pub const GodotConversion = Conversion(.{
        .engine = godot.builtins.Array,
        .to_engine = toEngine,
        .take_to_engine = takeToEngine,
        .from_engine = fromEngine,
        .cleanup = deinit,
    });

    fn toEngine(self: *const Numbers) *const godot.builtins.Array {
        return &self.inner;
    }

    fn takeToEngine(self: *Numbers) godot.builtins.Array {
        return self.inner;
    }

    fn fromEngine(engine: godot.builtins.Array) Numbers {
        return .{ .inner = engine };
    }

    pub fn deinit(self: *Numbers) void {
        self.inner.deinit();
    }
};

/// Scalar-engine converter counting transfer/cleanup calls: the adapters call
/// `take_to_engine` once and never release a method/virtual result.
var probe_take_count: usize = 0;
var probe_deinit_count: usize = 0;

const TransferProbe = struct {
    value: i32,

    pub const GodotConversion = Conversion(.{
        .engine = i32,
        .to_engine = toEngine,
        .take_to_engine = takeToEngine,
        .from_engine = fromEngine,
        .cleanup = deinit,
    });

    fn toEngine(self: *const TransferProbe) i32 {
        return self.value;
    }

    fn takeToEngine(self: *TransferProbe) i32 {
        probe_take_count += 1;
        return self.value;
    }

    fn fromEngine(value: i32) TransferProbe {
        return .{ .value = value };
    }

    pub fn deinit(self: *TransferProbe) void {
        _ = self;
        probe_deinit_count += 1;
    }
};

/// Converter whose engine representation is a managed builtin and which declares
/// a call-scoped borrowed view: `.from_borrowed` aliases the engine handle for a
/// method argument, while `.from_engine` adopts and `.cleanup` releases an owned
/// handle.
const ArrayView = struct {
    inner: godot.builtins.Array,

    pub const GodotConversion = Conversion(.{
        .engine = godot.builtins.Array,
        .to_engine = toEngine,
        .take_to_engine = takeToEngine,
        .from_engine = fromEngine,
        .from_borrowed = fromBorrowed,
        .cleanup = deinit,
    });

    fn toEngine(self: *const ArrayView) *const godot.builtins.Array {
        return &self.inner;
    }

    fn takeToEngine(self: *ArrayView) godot.builtins.Array {
        return self.inner;
    }

    fn fromEngine(engine: godot.builtins.Array) ArrayView {
        return .{ .inner = engine };
    }

    fn fromBorrowed(engine: *const godot.builtins.Array) ArrayView {
        return .{ .inner = engine.* };
    }

    /// Releases an owned handle; a borrowed view must never be deinitialized.
    pub fn deinit(self: *ArrayView) void {
        self.inner.deinit();
    }
};

/// Scalar-engine converter with a call-scoped borrowed view: every decode path is
/// engine-free, so the dispatch itself is executable.
const ScalarView = struct {
    value: i32,

    pub const GodotConversion = Conversion(.{
        .engine = i32,
        .from_borrowed = fromBorrowed,
        .from_engine = fromEngine,
    });

    fn fromBorrowed(borrowed: i32) ScalarView {
        return .{ .value = borrowed };
    }

    fn fromEngine(engine: i32) ScalarView {
        return .{ .value = engine };
    }
};

/// Converter release counter: `cleanup` is the framework release hook, whatever
/// its function name.
var cleanup_count: usize = 0;

const CleanupProbe = struct {
    value: i32,

    pub const GodotConversion = Conversion(.{
        .engine = i32,
        .to_engine = toEngine,
        .from_engine = fromEngine,
        .cleanup = clear,
    });

    fn toEngine(self: *const CleanupProbe) i32 {
        return self.value;
    }

    fn fromEngine(value: i32) CleanupProbe {
        return .{ .value = value };
    }

    fn clear(self: *CleanupProbe) void {
        _ = self;
        cleanup_count += 1;
    }
};

/// Canonical scalar classifications for borrowed-Variant coverage.
const Mode = enum(i32) { idle, running = 3 };

const Flags = bitpack struct(u32) {
    first: bool = false,
    padding0: u31 = 0,
};

/// Extension class used to analyze engine-base resolution in ptrcall paths.
const ExtensionNode = struct {
    pub const Extends = godot.classes.core.Node;

    base: godot.annotations.Base(Extends) = .{},
};

/// Virtual fixture with raw-pointer parameters; this is the shape generated
/// virtuals use for buffers (C pointer chains for engine-owned slots).
const PacketPeer = struct {
    pub const Extends = godot.classes.core.PacketPeerExtension;

    base: godot.annotations.Base(Extends) = .{},

    pub fn _getAvailablePacketCount(_: *const @This()) i32 {
        return 0;
    }

    pub fn _getMaxPacketSize(_: *const @This()) i32 {
        return 0;
    }

    pub fn _getPacket(_: *@This(), _: [*c][*c]const u8, _: *i32) godot.enums.Error {
        return .ok;
    }

    pub fn _putPacket(_: *@This(), _: *u8, _: i32) godot.enums.Error {
        return .ok;
    }
};

/// Compile-only virtual fixture with a `RefCounted` return: the generated
/// virtual signature is a raw borrowed pointer (`?*Class`), matching the
/// outgoing ABI, and the slot retains its own reference.
const EffectFixture = struct {
    pub const Extends = godot.classes.core.AudioEffect;

    base: godot.annotations.Base(Extends) = .{},

    pub fn _instantiate(_: *@This()) ?*godot.classes.core.AudioEffectInstance {
        return null;
    }
};

/// Compile-only virtual fixture with a managed-builtin return: the callback
/// moves the implementation result into the engine slot.
const WarningsFixture = struct {
    pub const Extends = godot.classes.core.Node;

    base: godot.annotations.Base(Extends) = .{},

    pub fn _getConfigurationWarnings(_: *const @This()) godot.builtins.PackedStringArray {
        return undefined;
    }
};

/// Compile-only virtual fixture declaring an owned `Ref` result through
/// `MethodResult`: the wrapper's engine type must match the generated raw
/// pointer virtual signature, and the slot adopts the transferred reference.
const EffectWrapperFixture = struct {
    pub const Extends = godot.classes.core.AudioEffect;

    base: godot.annotations.Base(Extends) = .{},

    pub fn _instantiate(_: *@This()) godot.annotations.MethodResult(
        godot.ownership.Ref(godot.classes.core.AudioEffectInstance),
    ) {
        return .{ .take = godot.classes.core.AudioEffectInstance.construct() };
    }
};

/// Compile-only virtual fixture declaring a managed-builtin result through
/// `MethodResult`: the slot adopts the implementation result.
const WarningsWrapperFixture = struct {
    pub const Extends = godot.classes.core.Node;

    base: godot.annotations.Base(Extends) = .{},

    pub fn _getConfigurationWarnings(_: *const @This()) godot.annotations.MethodResult(
        godot.builtins.PackedStringArray,
    ) {
        return .{ .take = undefined };
    }
};

const Plain = struct {
    value: u32 = 0,
};

/// Compile-only property integration: the property backend must use the
/// converter's engine type instead of `Variant.typeFor(Duration)`.
const DurationOwner = struct {
    pub const Extends = godot.classes.core.Node;

    base: godot.annotations.Base(Extends) = .{},
    duration: godot.annotations.Property(Duration, .{
        .usage = .exported,
    }) = .init(.{ .millis = 1 }),
};

/// Object-engine converter; exercises property-list class-name derivation.
const NodeRefOwner = struct {
    pub const Extends = godot.classes.core.Node;

    base: godot.annotations.Base(Extends) = .{},
    node: godot.annotations.Property(NodeRef, .{
        .usage = .exported,
    }) = .init(.{ .node = null }),
};

fn analyzePropertyBackend() void {
    var class_name: godot.builtins.StringName = undefined;
    // Compile-only registration analysis: every registration call dispatches
    // through an initialized engine, and accessors must precede properties.
    _ = godot.registration.property.hasPropertyFields(DurationOwner);
    godot.registration.property.registerAccessors(DurationOwner, null, &class_name);
    godot.registration.property.registerProperties(DurationOwner, null, &class_name);
    godot.registration.property.registerAccessors(NodeRefOwner, null, &class_name);
    godot.registration.property.registerProperties(NodeRefOwner, null, &class_name);
}

fn analyzeVirtuals() void {
    _ = comptime godot.registration.virtuals.collect(PacketPeer, PacketPeer.Extends);
    // A RefCounted-returning override validates against the generated raw
    // borrowed-pointer virtual signature and analyzes the slot's reference
    // rules. Never executed.
    _ = comptime godot.registration.virtuals.collect(EffectFixture, EffectFixture.Extends);
    // A managed-builtin return analyzes the result transfer into the slot.
    // Never executed.
    _ = comptime godot.registration.virtuals.collect(WarningsFixture, WarningsFixture.Extends);
    // Wrapper forms: a `MethodResult` engine type must match the generated
    // virtual return, and the callback analyzes the tagged transfer. Never
    // executed.
    _ = comptime godot.registration.virtuals.collect(EffectWrapperFixture, EffectWrapperFixture.Extends);
    _ = comptime godot.registration.virtuals.collect(
        WarningsWrapperFixture,
        WarningsWrapperFixture.Extends,
    );
}

/// Return type of a generated engine method.
fn engineMethodReturnType(comptime Method: anytype) type {
    return godot.reflect.FunctionReturnType(Method);
}

/// Return and parameter types of a generated virtual function-pointer type.
fn virtualFnReturnType(comptime FnPtr: type) type {
    return switch (@typeInfo(FnPtr)) {
        .pointer => |pointer| switch (@typeInfo(pointer.child)) {
            .@"fn" => |info| info.return_type orelse @compileError(
                "generated virtual must not return void here",
            ),
            else => @compileError("generated virtual metadata must be a function pointer"),
        },
        else => @compileError("generated virtual metadata must be a pointer type"),
    };
}

fn virtualFnParamType(comptime FnPtr: type, comptime index: usize) type {
    return switch (@typeInfo(FnPtr)) {
        .pointer => |pointer| switch (@typeInfo(pointer.child)) {
            .@"fn" => |info| info.param_types[index].?,
            else => @compileError("generated virtual metadata must be a function pointer"),
        },
        else => @compileError("generated virtual metadata must be a pointer type"),
    };
}

/// Compile-only return-shape contract: `RefCounted` engine-method results are
/// owning `ownership.Ref(Class)` values, virtual returns and other object
/// results stay raw borrowed pointers, and constructors return the class's typed
/// ownership handle; virtual arguments are unchanged.
fn checkGeneratedReturnShapes() void {
    if (comptime engineMethodReturnType(godot.classes.core.Resource.construct) !=
        godot.ownership.Ref(godot.classes.core.Resource))
    {
        @compileError("Resource.construct must return ownership.Ref(Resource)");
    }
    if (comptime engineMethodReturnType(godot.classes.core.Node.construct) !=
        godot.ownership.Owned(godot.classes.core.Node))
    {
        @compileError("Node.construct must return ownership.Owned(Node)");
    }
    if (comptime engineMethodReturnType(godot.classes.core.ResourceLoader.MemberFunctions.load) !=
        godot.ownership.Ref(godot.classes.core.Resource))
    {
        @compileError("ResourceLoader.load must return ownership.Ref(Resource)");
    }
    if (comptime engineMethodReturnType(godot.classes.core.Resource.MemberFunctions.duplicate) !=
        godot.ownership.Ref(godot.classes.core.Resource))
    {
        @compileError("Resource.duplicate must return ownership.Ref(Resource)");
    }
    if (comptime engineMethodReturnType(godot.classes.core.Node.MemberFunctions.getParent) !=
        ?*godot.classes.core.Node)
    {
        @compileError("Node.getParent must stay a raw borrowed ?*Node");
    }

    const Instantiate = godot.classes.core.AudioEffect.Virtual.Required._instantiate;
    if (comptime virtualFnReturnType(Instantiate) != ?*godot.classes.core.AudioEffectInstance) {
        @compileError("AudioEffect._instantiate virtual must stay a raw borrowed ?*AudioEffectInstance");
    }
    const Input = godot.classes.core.Node.Virtual.Optional._input;
    if (comptime virtualFnParamType(Input, 1) != *godot.classes.core.InputEvent) {
        @compileError("Node._input virtual arguments must stay raw borrowed pointers");
    }
}

fn expectSupport(comptime T: type, comptime variant: bool, comptime ptrcall: bool) void {
    const actual = comptime conversion.support(T);
    if (actual.variant != variant or actual.ptrcall != ptrcall) {
        @compileError("Unexpected conversion support for " ++ @typeName(T));
    }
}

fn expectEngineType(comptime T: type, comptime Expected: type) void {
    const actual = comptime conversion.engineType(T) orelse
        @compileError("Expected an engine type for " ++ @typeName(T));
    if (actual != Expected) @compileError("Unexpected engine type for " ++ @typeName(T));
}

fn expectNoEngineType(comptime T: type) void {
    if (comptime conversion.engineType(T) != null) {
        @compileError("Expected no engine type for " ++ @typeName(T));
    }
}

fn expectVariantType(comptime T: type, comptime Expected: ?interface.VariantType) void {
    if (comptime conversion.variantType(T) != Expected) {
        @compileError("Unexpected Variant type for " ++ @typeName(T));
    }
}

fn expectBorrowable(comptime T: type, comptime expected: bool) void {
    if (comptime conversion.canBorrowVariant(T) != expected) {
        @compileError("Unexpected Variant borrowability for " ++ @typeName(T));
    }
}

fn expectCallScoped(comptime T: type, comptime expected: bool) void {
    if (comptime conversion.supportsCallScoped(T) != expected) {
        @compileError("Unexpected call-scoped borrowability for " ++ @typeName(T));
    }
}

fn expectCanBorrow(comptime T: type, comptime expected: bool) void {
    if (comptime godot.builtins.Variant.canBorrow(T) != expected) {
        @compileError("Unexpected Variant wrap capability for " ++ @typeName(T));
    }
}

fn expectBorrowedForm(comptime Engine: type, comptime Expected: type) void {
    if (comptime conversion.BorrowedForm(Engine) != Expected) {
        @compileError("Unexpected borrowed engine form for " ++ @typeName(Engine));
    }
}

fn expectHook(comptime Fn: type, comptime Param: type, comptime Return: type) void {
    const info = switch (@typeInfo(Fn)) {
        .@"fn" => |fn_info| fn_info,
        else => @compileError("conversion hook must be a function, found: " ++ @typeName(Fn)),
    };
    if (info.is_generic or info.attrs.varargs or info.param_types.len != 1 or
        info.param_types[0] != Param or (info.return_type orelse void) != Return)
    {
        @compileError(std.fmt.comptimePrint(
            "conversion hook must take one '{s}' and return '{s}'; found: {s}",
            .{ @typeName(Param), @typeName(Return), @typeName(Fn) },
        ));
    }
}

fn expectNullHook(comptime hook: anytype) void {
    if (comptime @TypeOf(hook) != @TypeOf(null)) {
        @compileError("conversion hook must be omitted (null), found: " ++ @typeName(@TypeOf(hook)));
    }
}

/// A marker reconstructs from its declared members, including `null` for the
/// hooks it omitted.
fn expectMarkerIdentity(comptime Marker: type) void {
    const Rebuilt = Conversion(.{
        .engine = Marker.Engine,
        .to_engine = Marker.toEngine,
        .take_to_engine = Marker.takeToEngine,
        .from_engine = Marker.fromEngine,
        .from_borrowed = Marker.fromBorrowed,
        .cleanup = Marker.cleanup,
    });
    if (comptime Rebuilt != Marker) {
        @compileError("Conversion marker identity must survive reconstruction: " ++ @typeName(Marker));
    }
}

fn checkContract() void {
    @setEvalBranchQuota(1_000_000);
    // Direct support: scalars, builtins, Variant, and object pointers.
    expectSupport(i32, true, true);
    expectSupport(f64, true, true);
    expectSupport(bool, true, true);
    expectSupport(godot.builtins.String, true, true);
    expectSupport(godot.builtins.Vector2, true, true);
    expectSupport(godot.builtins.Variant, true, true);
    expectSupport(*godot.classes.core.Node, true, true);
    expectSupport(*const godot.classes.core.Node, true, true);
    expectSupport(?*godot.classes.core.Node, true, true);
    expectSupport(?*godot.classes.core.RefCounted, true, true);
    expectSupport(*i32, false, true);
    expectSupport(*u8, false, true);
    expectSupport(?*anyopaque, false, true);

    // Custom support follows a valid marker's directly supported engine type.
    expectSupport(Duration, true, true);
    expectSupport(Label, true, true);
    expectSupport(NodeRef, true, true);
    expectSupport(ResourceRef, true, true);
    expectSupport(*ExtensionNode, true, true);
    expectSupport(?*ExtensionNode, true, true);

    // `void` is not a value type; unsupported scalar widths, plain structs, and
    // bare class types (which must be used as pointers) have no conversion.
    expectSupport(void, false, false);
    expectSupport(i128, false, false);
    expectSupport(Plain, false, false);
    expectSupport([*]u8, false, false);
    expectSupport(godot.classes.core.Node, false, false);
    expectSupport(godot.classes.core.RefCounted, false, false);
    expectSupport(godot.ownership.Owned(godot.classes.core.Node), false, false);

    expectEngineType(i32, i32);
    expectEngineType(godot.builtins.String, godot.builtins.String);
    expectEngineType(godot.builtins.Variant, godot.builtins.Variant);
    expectEngineType(*godot.classes.core.Node, *godot.classes.core.Node);
    expectEngineType(?*godot.classes.core.Node, ?*godot.classes.core.Node);
    expectEngineType(*i32, *i32);
    expectEngineType(?*anyopaque, ?*anyopaque);
    expectEngineType(Duration, i32);
    expectEngineType(Label, godot.builtins.String);
    expectEngineType(NodeRef, ?*godot.classes.core.Node);
    expectEngineType(ResourceRef, ?*godot.classes.core.RefCounted);
    expectEngineType(*ExtensionNode, *ExtensionNode);
    expectEngineType(?*ExtensionNode, ?*ExtensionNode);

    expectNoEngineType(void);
    expectNoEngineType(i128);
    expectNoEngineType(Plain);

    expectVariantType(i32, .int);
    expectVariantType(f64, .float);
    expectVariantType(bool, .bool);
    expectVariantType(godot.builtins.String, .string);
    expectVariantType(godot.builtins.Vector2, .vector2);
    expectVariantType(*godot.classes.core.Node, .object);
    expectVariantType(?*godot.classes.core.Node, .object);
    expectVariantType(?*godot.classes.core.RefCounted, .object);
    expectVariantType(*i32, null);
    expectVariantType(?*anyopaque, null);
    expectVariantType(godot.builtins.Variant, null);
    expectVariantType(Duration, .int);
    expectVariantType(Label, .string);
    expectVariantType(NodeRef, .object);
    expectVariantType(ResourceRef, .object);
    expectVariantType(*ExtensionNode, .object);
    expectVariantType(?*ExtensionNode, .object);
    expectVariantType(void, null);
    expectVariantType(Plain, null);

    // Call-scoped view converters support both paths through their engine type.
    expectSupport(ScalarView, true, true);
    expectSupport(ArrayView, true, true);
    expectSupport(CleanupProbe, true, true);
    expectEngineType(ArrayView, godot.builtins.Array);
    expectEngineType(ScalarView, i32);
    expectVariantType(ArrayView, .array);
    expectVariantType(ScalarView, .int);

    // Valid types must pass the contextual gates without errors.
    conversion.checkSupported(i32, .variant, "test scalar variant");
    conversion.checkSupported(i32, .ptrcall, "test scalar ptrcall");
    conversion.checkSupported(*i32, .ptrcall, "test raw pointer ptrcall");
    conversion.checkSupported(?*anyopaque, .ptrcall, "test opaque pointer ptrcall");
    conversion.checkSupported(?*ExtensionNode, .ptrcall, "test extension pointer ptrcall");
    conversion.checkBoth(godot.builtins.Variant, "test Variant");
    conversion.checkBoth(Duration, "test Duration");
    conversion.checkBoth(Label, "test Label");
    conversion.checkBoth(NodeRef, "test NodeRef");
    conversion.checkBoth(ResourceRef, "test ResourceRef");
    conversion.checkBoth(?*ExtensionNode, "test extension pointer");

    // Capability gates: each requires only the hooks its intent uses.
    conversion.checkReadable(i32, .variant, "test readable scalar");
    conversion.checkReadable(Duration, .variant, "test readable value converter");
    conversion.checkReadable(ArrayView, .variant, "test readable view converter");
    conversion.checkWritable(Duration, .variant, "test writable value converter");
    conversion.checkWritable(Label, .variant, "test writable managed converter");
    conversion.checkCleanable(Duration, "test cleanable value converter");
    conversion.checkCleanable(Label, "test cleanable managed converter");
    conversion.checkTransferable(Duration, .variant, "test transferable value converter");
    conversion.checkTransferable(Label, .ptrcall, "test transferable managed converter");

    expectOwnership(godot.builtins.String, true);
    expectOwnership(godot.builtins.PackedByteArray, true);
    expectOwnership(godot.builtins.Variant, true);
    expectOwnership(?*godot.classes.core.RefCounted, true);
    expectOwnership(?*godot.classes.core.Node, false);
    expectOwnership(i32, false);
    expectOwnership(godot.builtins.Vector2, false);
    expectOwnership(Duration, false);
    expectOwnership(ScalarView, false);
    expectOwnership(NodeRef, false);
    expectOwnership(Label, true);
    expectOwnership(ResourceRef, true);
    expectOwnership(Numbers, true);
    expectOwnership(TransferProbe, true);
    expectOwnership(godot.ownership.Ref(godot.classes.core.Resource), true);
    expectOwnership(godot.collections.Array(i32), true);
    expectOwnership(godot.collections.Dictionary(godot.builtins.String, i32), true);
    expectOwnership(ArrayView, true);

    if (comptime !std.mem.eql(u8, conversion.engineClassName(NodeRef), "Node")) {
        @compileError("NodeRef property class name must resolve through its engine type");
    }
}

fn expectOwnership(comptime T: type, comptime expected: bool) void {
    if (comptime conversion.requiresOwnership(T) != expected) {
        @compileError("Unexpected ownership requirement for " ++ @typeName(T));
    }
}

/// The borrowed engine form and every hook shape: managed and packed builtins
/// alias as `*const Engine`, all other representations stay by value;
/// `take_to_engine` consumes the declared value and `from_engine` takes the
/// owned engine value.
fn checkHookContract() void {
    @setEvalBranchQuota(1_000_000);

    expectBorrowedForm(i32, i32);
    expectBorrowedForm(f64, f64);
    expectBorrowedForm(Mode, Mode);
    expectBorrowedForm(Flags, Flags);
    expectBorrowedForm(Plain, Plain);
    expectBorrowedForm(?*anyopaque, ?*anyopaque);
    expectBorrowedForm(godot.builtins.Variant, godot.builtins.Variant);
    expectBorrowedForm(godot.builtins.Vector2, godot.builtins.Vector2);
    expectBorrowedForm(godot.builtins.Transform3D, godot.builtins.Transform3D);
    expectBorrowedForm(godot.builtins.RID, godot.builtins.RID);
    expectBorrowedForm(godot.builtins.String, *const godot.builtins.String);
    expectBorrowedForm(godot.builtins.StringName, *const godot.builtins.StringName);
    expectBorrowedForm(godot.builtins.NodePath, *const godot.builtins.NodePath);
    expectBorrowedForm(godot.builtins.Callable, *const godot.builtins.Callable);
    expectBorrowedForm(godot.builtins.Signal, *const godot.builtins.Signal);
    expectBorrowedForm(godot.builtins.Array, *const godot.builtins.Array);
    expectBorrowedForm(godot.builtins.Dictionary, *const godot.builtins.Dictionary);
    expectBorrowedForm(godot.builtins.PackedByteArray, *const godot.builtins.PackedByteArray);
    expectBorrowedForm(godot.builtins.PackedStringArray, *const godot.builtins.PackedStringArray);
    expectBorrowedForm(?*godot.classes.core.Node, ?*godot.classes.core.Node);

    const IntArray = godot.collections.Array(i32);
    const Scores = godot.collections.Dictionary(godot.builtins.String, i32);
    const ResourceHandle = godot.ownership.Ref(godot.classes.core.Resource);

    expectHook(@TypeOf(Duration.GodotConversion.toEngine), *const Duration, i32);
    expectHook(@TypeOf(Duration.GodotConversion.takeToEngine), *Duration, i32);
    expectHook(@TypeOf(Duration.GodotConversion.fromEngine), i32, Duration);

    expectHook(@TypeOf(Label.GodotConversion.toEngine), *const Label, *const godot.builtins.String);
    expectHook(@TypeOf(Label.GodotConversion.takeToEngine), *Label, godot.builtins.String);
    expectHook(@TypeOf(Label.GodotConversion.fromEngine), godot.builtins.String, Label);

    expectHook(@TypeOf(NodeRef.GodotConversion.toEngine), *const NodeRef, ?*godot.classes.core.Node);
    expectHook(@TypeOf(NodeRef.GodotConversion.takeToEngine), *NodeRef, ?*godot.classes.core.Node);
    expectHook(@TypeOf(NodeRef.GodotConversion.fromEngine), ?*godot.classes.core.Node, NodeRef);

    expectHook(
        @TypeOf(ResourceRef.GodotConversion.toEngine),
        *const ResourceRef,
        ?*godot.classes.core.RefCounted,
    );
    expectHook(
        @TypeOf(ResourceRef.GodotConversion.takeToEngine),
        *ResourceRef,
        ?*godot.classes.core.RefCounted,
    );
    expectHook(@TypeOf(Numbers.GodotConversion.toEngine), *const Numbers, *const godot.builtins.Array);
    expectHook(@TypeOf(Numbers.GodotConversion.takeToEngine), *Numbers, godot.builtins.Array);
    expectHook(@TypeOf(Numbers.GodotConversion.fromEngine), godot.builtins.Array, Numbers);

    expectHook(
        @TypeOf(ResourceHandle.GodotConversion.toEngine),
        *const ResourceHandle,
        ?*godot.classes.core.Resource,
    );
    expectHook(
        @TypeOf(ResourceHandle.GodotConversion.takeToEngine),
        *ResourceHandle,
        ?*godot.classes.core.Resource,
    );
    expectHook(
        @TypeOf(ResourceHandle.GodotConversion.fromEngine),
        ?*godot.classes.core.Resource,
        ResourceHandle,
    );
    expectHook(@TypeOf(IntArray.GodotConversion.toEngine), *const IntArray, *const godot.builtins.Array);
    expectHook(@TypeOf(IntArray.GodotConversion.takeToEngine), *IntArray, godot.builtins.Array);
    expectHook(@TypeOf(IntArray.GodotConversion.fromEngine), godot.builtins.Array, IntArray);
    expectHook(
        @TypeOf(Scores.GodotConversion.toEngine),
        *const Scores,
        *const godot.builtins.Dictionary,
    );
    expectHook(
        @TypeOf(Scores.GodotConversion.takeToEngine),
        *Scores,
        godot.builtins.Dictionary,
    );
    expectHook(@TypeOf(Scores.GodotConversion.fromEngine), godot.builtins.Dictionary, Scores);

    // Optional hooks: ownership and view converters declare them; a value
    // converter leaves them null.
    expectHook(@TypeOf(Label.GodotConversion.cleanup), *Label, void);
    expectHook(@TypeOf(ResourceRef.GodotConversion.cleanup), *ResourceRef, void);
    expectHook(@TypeOf(Numbers.GodotConversion.cleanup), *Numbers, void);
    expectHook(@TypeOf(TransferProbe.GodotConversion.cleanup), *TransferProbe, void);
    expectHook(@TypeOf(ResourceHandle.GodotConversion.cleanup), *ResourceHandle, void);
    expectHook(@TypeOf(IntArray.GodotConversion.fromBorrowed), *const godot.builtins.Array, IntArray);
    expectHook(@TypeOf(IntArray.GodotConversion.cleanup), *IntArray, void);
    expectHook(@TypeOf(Scores.GodotConversion.fromBorrowed), *const godot.builtins.Dictionary, Scores);
    expectHook(@TypeOf(Scores.GodotConversion.cleanup), *Scores, void);
    expectHook(@TypeOf(ArrayView.GodotConversion.fromBorrowed), *const godot.builtins.Array, ArrayView);
    expectHook(@TypeOf(ArrayView.GodotConversion.cleanup), *ArrayView, void);
    expectHook(@TypeOf(ScalarView.GodotConversion.fromBorrowed), i32, ScalarView);
    expectHook(@TypeOf(CleanupProbe.GodotConversion.cleanup), *CleanupProbe, void);

    // An omitted hook holds null, not a hand-written substitute.
    expectNullHook(Duration.GodotConversion.fromBorrowed);
    expectNullHook(Duration.GodotConversion.cleanup);
    expectNullHook(NodeRef.GodotConversion.fromBorrowed);
    expectNullHook(NodeRef.GodotConversion.cleanup);
    expectNullHook(Label.GodotConversion.fromBorrowed);
    expectNullHook(ScalarView.GodotConversion.toEngine);
    expectNullHook(ScalarView.GodotConversion.cleanup);
    expectNullHook(ResourceHandle.GodotConversion.fromBorrowed);

    // Every marker, omitted hooks included, keeps its type identity.
    expectMarkerIdentity(Duration.GodotConversion);
    expectMarkerIdentity(Label.GodotConversion);
    expectMarkerIdentity(NodeRef.GodotConversion);
    expectMarkerIdentity(ResourceRef.GodotConversion);
    expectMarkerIdentity(Numbers.GodotConversion);
    expectMarkerIdentity(TransferProbe.GodotConversion);
    expectMarkerIdentity(ResourceHandle.GodotConversion);
    expectMarkerIdentity(IntArray.GodotConversion);
    expectMarkerIdentity(Scores.GodotConversion);
    expectMarkerIdentity(ArrayView.GodotConversion);
    expectMarkerIdentity(ScalarView.GodotConversion);
    expectMarkerIdentity(CleanupProbe.GodotConversion);
}

/// Borrowed-Variant classification: `borrowVariant` accepts only a direct type
/// with an inline or pointer Variant representation, or a converter whose engine
/// representation has no owned storage.
fn checkBorrowContract() void {
    @setEvalBranchQuota(1_000_000);

    // Direct borrowable types: canonical scalars, builtins, and object
    // pointers. A `RefCounted` pointer borrows too: the view pins no reference,
    // so the caller keeps its own alive for the call.
    expectBorrowable(i32, true);
    expectBorrowable(Mode, true);
    expectBorrowable(Flags, true);
    expectBorrowable(godot.builtins.Vector2, true);
    expectBorrowable(godot.builtins.String, true);
    expectBorrowable(godot.builtins.Array, true);
    expectBorrowable(godot.builtins.Dictionary, true);
    expectBorrowable(godot.builtins.Variant, true);
    expectBorrowable(*godot.classes.core.Node, true);
    expectBorrowable(?*godot.classes.core.Node, true);
    expectBorrowable(?*godot.classes.core.RefCounted, true);
    expectBorrowable(?*godot.classes.core.Resource, true);
    expectBorrowable(?*ExtensionNode, true);

    // Converters borrow without owned engine storage: scalar and object-engine
    // converters qualify (`Ref` included); a managed-builtin engine does not.
    expectBorrowable(Duration, true);
    expectBorrowable(NodeRef, true);
    expectBorrowable(ResourceRef, true);
    expectBorrowable(godot.ownership.Ref(godot.classes.core.Resource), true);
    expectBorrowable(Label, false);
    expectBorrowable(godot.collections.Array(i32), false);
    expectBorrowable(Numbers, false);
    // A borrowed view hook is a decode capability, not a Variant borrow: the
    // managed-engine view has no borrowed Variant form.
    expectBorrowable(ArrayView, false);
    expectBorrowable(ScalarView, false);

    // Heap-backed builtins and packed arrays stay owned.
    expectBorrowable(godot.builtins.Transform3D, false);
    expectBorrowable(godot.builtins.AABB, false);
    expectBorrowable(godot.builtins.PackedByteArray, false);

    // `canBorrow` classifies the direct types the same way.
    expectCanBorrow(godot.builtins.Variant, true);
    expectCanBorrow(godot.builtins.String, true);
    expectCanBorrow(godot.builtins.Vector3, true);
    expectCanBorrow(?*godot.classes.core.Node, true);
    expectCanBorrow(godot.builtins.Transform3D, false);
    expectCanBorrow(godot.builtins.Basis, false);
    expectCanBorrow(godot.builtins.PackedByteArray, false);
    expectCanBorrow(*i32, false);
    expectCanBorrow(?*anyopaque, false);
}

/// Call-scoped borrowed capability: direct types qualify, and a converter
/// qualifies only when the decoded value and its engine do not own storage. The
/// call-surface checks (method/callable diagnostics) live in `tests/call.zig`.
fn checkCallScopedContract() void {
    @setEvalBranchQuota(1_000_000);

    // Direct types: call-scoped borrowed; the adapters release nothing.
    expectCallScoped(i32, true);
    expectCallScoped(godot.builtins.String, true);
    expectCallScoped(godot.builtins.Array, true);
    expectCallScoped(godot.builtins.PackedByteArray, true);
    expectCallScoped(godot.builtins.Variant, true);
    expectCallScoped(?*godot.classes.core.Node, true);
    expectCallScoped(?*godot.classes.core.RefCounted, true);
    expectCallScoped(*i32, true);
    expectCallScoped(?*anyopaque, true);

    // Converters: a declared `.from_borrowed` view is call-scoped borrowed; a
    // value converter needs a borrow-like engine representation and no
    // `.cleanup`, and an owning converter is rejected.
    expectCallScoped(Duration, true);
    expectCallScoped(NodeRef, true);
    expectCallScoped(ScalarView, true);
    expectCallScoped(ArrayView, true);
    expectCallScoped(godot.collections.Array(i32), true);
    expectCallScoped(godot.collections.Dictionary(godot.builtins.String, i32), true);
    expectCallScoped(Label, false);
    expectCallScoped(ResourceRef, false);
    expectCallScoped(Numbers, false);
    expectCallScoped(TransferProbe, false);
    expectCallScoped(godot.ownership.Ref(godot.classes.core.Resource), false);
}

/// The public `godot.conversion` facade is query-only: it aliases the
/// classification queries and exposes no check, decode/encode, release, or
/// marker internals.
fn checkPublicFacade() void {
    @setEvalBranchQuota(1_000_000);

    const facade = godot.conversion;
    if (facade.Path != conversion.Path) @compileError("the facade must alias the Path query type");
    if (facade.Support != conversion.Support) @compileError("the facade must alias the Support query type");

    // Query answers match the internal classification.
    const available = facade.support(i32);
    if (!available.variant or !available.ptrcall) {
        @compileError("facade.support must report both conversion paths for i32");
    }
    if (comptime facade.engineType(Duration) != i32) {
        @compileError("facade.engineType must resolve a converter's engine type");
    }
    if (comptime facade.variantType(Duration) != .int) {
        @compileError("facade.variantType must resolve a converter's Variant type");
    }
    if (!std.mem.eql(u8, facade.engineClassName(NodeRef), "Node")) {
        @compileError("facade.engineClassName must resolve a converter's engine class name");
    }
    if (comptime !facade.canBorrowVariant(i32)) {
        @compileError("facade.canBorrowVariant must accept a borrowable direct type");
    }
    if (comptime facade.canBorrowVariant(Label)) {
        @compileError("facade.canBorrowVariant must reject an owned storage converter");
    }
    if (comptime !facade.requiresOwnership(godot.builtins.String)) {
        @compileError("facade.requiresOwnership must classify managed builtins");
    }
    if (comptime !facade.canReleaseValue(godot.builtins.String)) {
        @compileError("facade.canReleaseValue must classify direct release capability");
    }
    if (comptime !facade.supportsCallScoped(i32)) {
        @compileError("facade.supportsCallScoped must accept a direct type");
    }
    if (comptime facade.supportsCallScoped(godot.ownership.Ref(godot.classes.core.Resource))) {
        @compileError("facade.supportsCallScoped must reject an owning converter");
    }

    // Internal policy and lifecycle entry points stay off the facade.
    inline for (.{
        "checkSupported",
        "checkBoth",
        "checkReadable",
        "checkWritable",
        "checkCleanable",
        "checkTransferable",
        "checkCallArgument",
        "checkEngineArgument",
        "decodeBorrowed",
        "decodeOwnedVariant",
        "decodePtrcallSlot",
        "decodeOwnedPtrcallSlot",
        "encodeVariant",
        "encodeResultVariant",
        "encodePtrcallSlot",
        "encodeBorrowedPtrcallSlot",
        "encodeMethodResultVariant",
        "encodeMethodResultPtrcall",
        "releaseValue",
        "replaceValue",
        "borrowVariant",
        "variantTypeOrNil",
        "BorrowedForm",
    }) |name| {
        if (@hasDecl(facade, name)) @compileError(std.fmt.comptimePrint(
            "the public conversion facade must not expose '{s}'",
            .{name},
        ));
    }
}

// Compile-only coverage; analyzed on every build.
fn analyzeEncodeVariant(comptime T: type) void {
    var variant: godot.builtins.Variant = undefined;
    conversion.encodeVariant(T, @as(T, undefined), &variant);
}

// Compile-only coverage; analyzed on every build.
fn analyzeEncodeResultVariant(comptime T: type) void {
    var value: T = undefined;
    var variant: godot.builtins.Variant = undefined;
    conversion.encodeResultVariant(T, &value, &variant);
}

// Compile-only coverage; analyzed on every build.
fn analyzeDecodeOwnedVariant(comptime T: type) void {
    var variant: godot.builtins.Variant = undefined;
    _ = conversion.decodeOwnedVariant(T, &variant);
}

// Compile-only coverage; analyzed on every build.
fn analyzeDecodeBorrowed(comptime T: type) void {
    var variant: godot.builtins.Variant = undefined;
    _ = conversion.decodeBorrowed(T, &variant);
}

/// Compile-only coverage; signal emit instantiates it for every borrowable
/// argument type.
fn analyzeBorrowVariant(comptime T: type) void {
    var variant: godot.builtins.Variant = undefined;
    conversion.borrowVariant(T, @as(T, undefined), &variant);
}

// Compile-only coverage; analyzed on every build.
fn analyzeDecodePtrcallSlot(comptime T: type) void {
    _ = conversion.decodePtrcallSlot(T, null);
}

// Compile-only coverage; analyzed on every build.
fn analyzeEncodePtrcallSlot(comptime T: type) void {
    var value: T = undefined;
    conversion.encodePtrcallSlot(T, &value, null);
}

// Compile-only coverage; analyzed on every build.
fn analyzeEncodeBorrowedPtrcallSlot(comptime T: type) void {
    conversion.encodeBorrowedPtrcallSlot(T, @as(T, undefined), null);
}

/// Compile-only coverage of the storage release hooks: a converter runs its
/// `.cleanup`, direct managed values and `Variant` deinit, and plain values do
/// nothing. Never executed.
fn analyzeReleaseValue(comptime T: type) void {
    var value: T = undefined;
    conversion.releaseValue(T, &value);
    conversion.replaceValue(T, &value, undefined);
}

/// Typed collection wrappers convert through their marker's engine builtin:
/// borrowed for arguments, adopted on decode, moved out on transfer, and
/// released through `cleanup`. Analyzed on every build and never executed.
fn analyzeContainerPrimitives() void {
    analyzeEncodeVariant(collections.Array(i32));
    analyzeDecodeBorrowed(collections.Array(i32));
    analyzeDecodeOwnedVariant(collections.Array(i32));
    analyzeEncodePtrcallSlot(collections.Array(i32));
    analyzeEncodeBorrowedPtrcallSlot(collections.Array(i32));
    analyzeEncodeResultVariant(collections.Array(i32));
    analyzeReleaseValue(collections.Array(i32));
    analyzeEncodeVariant(collections.Dictionary(godot.builtins.String, i32));
    analyzeDecodeBorrowed(collections.Dictionary(godot.builtins.String, i32));
    analyzeDecodeOwnedVariant(collections.Dictionary(godot.builtins.String, i32));
    analyzeEncodePtrcallSlot(collections.Dictionary(godot.builtins.String, i32));
    analyzeEncodeBorrowedPtrcallSlot(collections.Dictionary(godot.builtins.String, i32));
    analyzeEncodeResultVariant(collections.Dictionary(godot.builtins.String, i32));
    analyzeReleaseValue(collections.Dictionary(godot.builtins.String, i32));
}

/// Every managed and packed builtin result transfers its handle: the Variant
/// path adopts it, the ptrcall slot moves its bytes, and the direct decode
/// still aliases the payload.
fn analyzeManagedResultTransfers() void {
    inline for (.{
        godot.builtins.String,
        godot.builtins.StringName,
        godot.builtins.NodePath,
        godot.builtins.Callable,
        godot.builtins.Signal,
        godot.builtins.Array,
        godot.builtins.Dictionary,
        godot.builtins.PackedByteArray,
        godot.builtins.PackedInt32Array,
        godot.builtins.PackedInt64Array,
        godot.builtins.PackedFloat32Array,
        godot.builtins.PackedFloat64Array,
        godot.builtins.PackedStringArray,
        godot.builtins.PackedVector2Array,
        godot.builtins.PackedVector3Array,
        godot.builtins.PackedColorArray,
        godot.builtins.PackedVector4Array,
    }) |Managed| {
        analyzeEncodeResultVariant(Managed);
        analyzeEncodePtrcallSlot(Managed);
        analyzeDecodeBorrowed(Managed);
    }
    analyzeEncodeResultVariant(godot.builtins.Variant);
    analyzeEncodePtrcallSlot(godot.builtins.Variant);
}

// Compile-only coverage; analyzed on every build.
fn analyzeCoverage() void {
    analyzeEncodeVariant(i32);
    analyzeEncodeVariant(godot.builtins.String);
    analyzeEncodeVariant(godot.builtins.Variant);
    analyzeEncodeVariant(*godot.classes.core.Node);
    analyzeEncodeVariant(?*godot.classes.core.RefCounted);
    analyzeEncodeVariant(Duration);
    analyzeEncodeVariant(Label);
    analyzeEncodeVariant(NodeRef);
    analyzeEncodeVariant(ResourceRef);
    analyzeEncodeVariant(Numbers);
    analyzeEncodeVariant(TransferProbe);
    analyzeEncodeVariant(ArrayView);

    analyzeEncodeResultVariant(i32);
    analyzeEncodeResultVariant(Mode);
    analyzeEncodeResultVariant(godot.builtins.Vector2);
    analyzeEncodeResultVariant(godot.builtins.Transform3D);
    analyzeEncodeResultVariant(*godot.classes.core.Node);
    analyzeEncodeResultVariant(?*godot.classes.core.RefCounted);
    analyzeEncodeResultVariant(?*ExtensionNode);
    analyzeEncodeResultVariant(Duration);
    analyzeEncodeResultVariant(Label);
    analyzeEncodeResultVariant(NodeRef);
    analyzeEncodeResultVariant(ResourceRef);
    analyzeEncodeResultVariant(Numbers);
    analyzeEncodeResultVariant(godot.ownership.Ref(godot.classes.core.Resource));

    analyzeEncodePtrcallSlot(i32);
    analyzeEncodePtrcallSlot(godot.builtins.String);
    analyzeEncodePtrcallSlot(godot.builtins.Variant);
    analyzeEncodePtrcallSlot(*godot.classes.core.Node);
    analyzeEncodePtrcallSlot(?*godot.classes.core.RefCounted);
    analyzeEncodePtrcallSlot(*i32);
    analyzeEncodePtrcallSlot(?*anyopaque);
    analyzeEncodePtrcallSlot(*u8);
    analyzeEncodePtrcallSlot(?*ExtensionNode);
    analyzeEncodePtrcallSlot(Duration);
    analyzeEncodePtrcallSlot(Label);
    analyzeEncodePtrcallSlot(NodeRef);
    analyzeEncodePtrcallSlot(ResourceRef);
    analyzeEncodePtrcallSlot(Numbers);
    analyzeEncodePtrcallSlot(godot.ownership.Ref(godot.classes.core.Resource));

    analyzeDecodePtrcallSlot(i32);
    analyzeDecodePtrcallSlot(godot.builtins.String);
    analyzeDecodePtrcallSlot(godot.builtins.Variant);
    analyzeDecodePtrcallSlot(*godot.classes.core.Node);
    analyzeDecodePtrcallSlot(?*godot.classes.core.RefCounted);
    analyzeDecodePtrcallSlot(*i32);
    analyzeDecodePtrcallSlot(?*anyopaque);
    analyzeDecodePtrcallSlot(*u8);
    analyzeDecodePtrcallSlot(?*ExtensionNode);
    analyzeDecodePtrcallSlot(Duration);
    analyzeDecodePtrcallSlot(NodeRef);

    analyzeBorrowVariant(i32);
    analyzeBorrowVariant(Mode);
    analyzeBorrowVariant(Flags);
    analyzeBorrowVariant(godot.builtins.Vector2);
    analyzeBorrowVariant(godot.builtins.String);
    analyzeBorrowVariant(godot.builtins.Array);
    analyzeBorrowVariant(godot.builtins.Dictionary);
    analyzeBorrowVariant(godot.builtins.Variant);
    analyzeBorrowVariant(*godot.classes.core.Node);
    analyzeBorrowVariant(?*godot.classes.core.Node);
    analyzeBorrowVariant(?*ExtensionNode);
    analyzeBorrowVariant(Duration);
    analyzeBorrowVariant(NodeRef);

    // Borrowed-copy ptrcall destinations need only `.to_engine`.
    analyzeEncodeBorrowedPtrcallSlot(Duration);
    analyzeEncodeBorrowedPtrcallSlot(Label);
    analyzeEncodeBorrowedPtrcallSlot(NodeRef);
    analyzeEncodeBorrowedPtrcallSlot(ArrayView);

    // Release hooks: converter cleanup, direct managed deinit, and no-ops.
    analyzeReleaseValue(i32);
    analyzeReleaseValue(godot.builtins.String);
    analyzeReleaseValue(godot.builtins.PackedByteArray);
    analyzeReleaseValue(godot.builtins.Variant);
    analyzeReleaseValue(?*godot.classes.core.Node);
    analyzeReleaseValue(Duration);
    analyzeReleaseValue(Label);
    analyzeReleaseValue(ResourceRef);
    analyzeReleaseValue(Numbers);
    analyzeReleaseValue(ArrayView);
    analyzeReleaseValue(godot.ownership.Ref(godot.classes.core.Resource));

    analyzeContainerPrimitives();
}

/// Compile-only coverage of the decode intents for every representative
/// declared type: owned decode for storage/result converters, borrowed decode
/// for call-scoped views and borrow-like engine representations.
fn analyzeDecodeCoverage() void {
    analyzeDecodeBorrowed(i32);
    analyzeDecodeBorrowed(Mode);
    analyzeDecodeBorrowed(Flags);
    analyzeDecodeBorrowed(godot.builtins.Vector2);
    analyzeDecodeBorrowed(godot.builtins.Transform3D);
    analyzeDecodeBorrowed(godot.builtins.String);
    analyzeDecodeBorrowed(godot.builtins.StringName);
    analyzeDecodeBorrowed(godot.builtins.Array);
    analyzeDecodeBorrowed(godot.builtins.Dictionary);
    analyzeDecodeBorrowed(godot.builtins.PackedByteArray);
    analyzeDecodeBorrowed(godot.builtins.Variant);
    analyzeDecodeBorrowed(*godot.classes.core.Node);
    analyzeDecodeBorrowed(?*godot.classes.core.Node);
    analyzeDecodeBorrowed(?*godot.classes.core.RefCounted);
    analyzeDecodeBorrowed(Duration);
    analyzeDecodeBorrowed(NodeRef);
    analyzeDecodeBorrowed(ScalarView);
    analyzeDecodeBorrowed(ArrayView);

    analyzeDecodeOwnedVariant(i32);
    analyzeDecodeOwnedVariant(godot.builtins.String);
    analyzeDecodeOwnedVariant(godot.builtins.PackedByteArray);
    analyzeDecodeOwnedVariant(godot.builtins.Variant);
    analyzeDecodeOwnedVariant(?*godot.classes.core.Node);
    analyzeDecodeOwnedVariant(?*godot.classes.core.RefCounted);
    analyzeDecodeOwnedVariant(Duration);
    analyzeDecodeOwnedVariant(Label);
    analyzeDecodeOwnedVariant(NodeRef);
    analyzeDecodeOwnedVariant(ResourceRef);
    analyzeDecodeOwnedVariant(Numbers);
    analyzeDecodeOwnedVariant(godot.ownership.Ref(godot.classes.core.Resource));
    analyzeDecodeOwnedVariant(ScalarView);
    analyzeDecodeOwnedVariant(ArrayView);
    analyzeDecodeOwnedVariant(collections.Array(i32));
    analyzeDecodeOwnedVariant(collections.Dictionary(godot.builtins.String, i32));

    analyzeDecodePtrcallSlot(ScalarView);
    analyzeDecodePtrcallSlot(ArrayView);
}

comptime {
    checkContract();
    checkHookContract();
    checkBorrowContract();
    checkCallScopedContract();
    checkPublicFacade();
    checkGeneratedReturnShapes();
    _ = &analyzeCoverage;
    _ = &analyzeDecodeCoverage;
    _ = &analyzeManagedResultTransfers;
    _ = &analyzePropertyBackend;
    _ = &analyzeVirtuals;
}

test "scalars and Duration round-trip through Variant and ptr slots" {
    var variant: godot.builtins.Variant = undefined;

    conversion.encodeVariant(i32, 7, &variant);
    try std.testing.expectEqual(interface.VariantType.int, variant.tag);
    try std.testing.expectEqual(@as(?i32, 7), conversion.decodeOwnedVariant(i32, &variant));
    try std.testing.expectEqual(@as(?i32, 7), conversion.decodeBorrowed(i32, &variant));

    conversion.encodeVariant(Duration, Duration{ .millis = 42 }, &variant);
    try std.testing.expectEqual(interface.VariantType.int, variant.tag);
    try std.testing.expectEqual(@as(?i32, 42), conversion.decodeBorrowed(i32, &variant));
    const duration = conversion.decodeBorrowed(Duration, &variant).?;
    try std.testing.expectEqual(@as(i32, 42), duration.millis);
    const owned_duration = conversion.decodeOwnedVariant(Duration, &variant).?;
    try std.testing.expectEqual(@as(i32, 42), owned_duration.millis);

    var slot: i64 = 0;
    var value: i32 = -3;
    conversion.encodePtrcallSlot(i32, &value, @ptrCast(&slot));
    try std.testing.expectEqual(@as(i32, -3), conversion.decodePtrcallSlot(i32, @ptrCast(&slot)));

    var converted = Duration{ .millis = 9 };
    conversion.encodePtrcallSlot(Duration, &converted, @ptrCast(&slot));
    try std.testing.expectEqual(
        @as(i32, 9),
        conversion.decodePtrcallSlot(Duration, @ptrCast(&slot)).millis,
    );
}

test "decodeBorrowed bit-copies a direct Variant" {
    var variant = godot.builtins.Variant.initDeclared(i32, 5);
    const borrowed = conversion.decodeBorrowed(godot.builtins.Variant, &variant).?;
    try std.testing.expectEqual(interface.VariantType.int, borrowed.tag);
    try std.testing.expectEqual(@as(?i32, 5), borrowed.as(i32));
}

test "borrowVariant borrows scalar and nil Variant views" {
    // Borrowed views need no engine and must never be deinitialized.
    var borrowed: godot.builtins.Variant = undefined;

    conversion.borrowVariant(i32, 7, &borrowed);
    try std.testing.expectEqual(interface.VariantType.int, borrowed.tag);
    try std.testing.expectEqual(@as(?i32, 7), borrowed.as(i32));

    conversion.borrowVariant(Duration, Duration{ .millis = 42 }, &borrowed);
    try std.testing.expectEqual(interface.VariantType.int, borrowed.tag);
    try std.testing.expectEqual(@as(?i32, 42), borrowed.as(i32));

    conversion.borrowVariant(?*godot.classes.core.Node, null, &borrowed);
    try std.testing.expectEqual(interface.VariantType.nil, borrowed.tag);

    // A nullable value that is null becomes nil even for a non-optional
    // declared object type, matching `encodeVariant`.
    const no_node: ?*godot.classes.core.Node = null;
    conversion.borrowVariant(*godot.classes.core.Node, no_node, &borrowed);
    try std.testing.expectEqual(interface.VariantType.nil, borrowed.tag);
}

test "encodeResultVariant moves a direct Variant payload" {
    var result = godot.builtins.Variant.initDeclared(i32, 17);
    var out: godot.builtins.Variant = undefined;
    conversion.encodeResultVariant(godot.builtins.Variant, &result, &out);

    try std.testing.expectEqual(interface.VariantType.int, out.tag);
    try std.testing.expectEqual(@as(?i32, 17), out.as(i32));
    // The payload moved: the source is nil and must not be deinitialized.
    try std.testing.expectEqual(interface.VariantType.nil, result.tag);
}

test "method results transfer without a result deinit" {
    probe_take_count = 0;
    probe_deinit_count = 0;

    var result = TransferProbe{ .value = 7 };
    var variant: godot.builtins.Variant = undefined;
    conversion.encodeResultVariant(TransferProbe, &result, &variant);
    try std.testing.expectEqual(@as(?i32, 7), variant.as(i32));
    try std.testing.expectEqual(@as(usize, 1), probe_take_count);

    var slot: i64 = 0;
    var ptr_result = TransferProbe{ .value = 9 };
    conversion.encodePtrcallSlot(TransferProbe, &ptr_result, @ptrCast(&slot));
    try std.testing.expectEqual(@as(i64, 9), slot);
    try std.testing.expectEqual(@as(usize, 2), probe_take_count);

    // The adapters never deinit an implementation result.
    try std.testing.expectEqual(@as(usize, 0), probe_deinit_count);
}

test "encodePtrcallSlot transfers direct Variant payload bytes" {
    var source = godot.builtins.Variant.initDeclared(i32, 23);
    var slot: godot.builtins.Variant = godot.builtins.Variant.nil;
    conversion.encodePtrcallSlot(godot.builtins.Variant, &source, @ptrCast(&slot));

    try std.testing.expectEqual(interface.VariantType.int, slot.tag);
    try std.testing.expectEqual(@as(?i32, 23), slot.as(i32));
}

test "decode intents adopt or alias the engine value" {
    var variant: godot.builtins.Variant = undefined;
    conversion.encodeVariant(i32, 5, &variant);

    // The owned intent hands the engine value to the declared type; the
    // borrowed intent decodes it without taking ownership.
    const owned = conversion.decodeOwnedVariant(Duration, &variant).?;
    try std.testing.expectEqual(@as(i32, 5), owned.millis);
    const borrowed = conversion.decodeBorrowed(Duration, &variant).?;
    try std.testing.expectEqual(@as(i32, 5), borrowed.millis);
}

test "from_borrowed drives the call-scoped decode" {
    var variant = godot.builtins.Variant.initDeclared(i32, 11);
    const borrowed = conversion.decodeBorrowed(ScalarView, &variant).?;
    try std.testing.expectEqual(@as(i32, 11), borrowed.value);

    var slot: i64 = 26;
    const slot_value = conversion.decodePtrcallSlot(ScalarView, @ptrCast(&slot));
    try std.testing.expectEqual(@as(i32, 26), slot_value.value);

    // A value converter without `.from_borrowed` decodes through `from_engine`.
    const duration = conversion.decodeBorrowed(Duration, &variant).?;
    try std.testing.expectEqual(@as(i32, 11), duration.millis);
}

test "releaseValue and replaceValue run the cleanup hook" {
    cleanup_count = 0;

    var value = CleanupProbe{ .value = 3 };
    conversion.releaseValue(CleanupProbe, &value);
    try std.testing.expectEqual(@as(usize, 1), cleanup_count);

    // The custom-named hook runs on replacement, before the new value is stored.
    var replaced = CleanupProbe{ .value = 5 };
    conversion.replaceValue(CleanupProbe, &replaced, .{ .value = 8 });
    try std.testing.expectEqual(@as(usize, 2), cleanup_count);
    try std.testing.expectEqual(@as(i32, 8), replaced.value);

    // A value converter without cleanup and a plain value own nothing.
    var duration = Duration{ .millis = 1 };
    conversion.replaceValue(Duration, &duration, .{ .millis = 2 });
    try std.testing.expectEqual(@as(i32, 2), duration.millis);
    var scalar: i32 = 4;
    conversion.replaceValue(i32, &scalar, 9);
    try std.testing.expectEqual(@as(i32, 9), scalar);
}

test "public conversion facade answers queries without an engine" {
    const facade = godot.conversion;
    const available = comptime facade.support(i32);
    const duration_variant_type = comptime facade.variantType(Duration).?;
    const node_ref_class_name = comptime facade.engineClassName(NodeRef);

    try std.testing.expect(available.variant);
    try std.testing.expect(available.ptrcall);
    try std.testing.expectEqual(interface.VariantType.int, duration_variant_type);
    try std.testing.expectEqualStrings("Node", node_ref_class_name);
    try std.testing.expect(comptime facade.canBorrowVariant(i32));
    try std.testing.expect(comptime !facade.canBorrowVariant(Label));
    try std.testing.expect(comptime facade.requiresOwnership(godot.builtins.String));
    try std.testing.expect(comptime facade.canReleaseValue(godot.builtins.String));
    try std.testing.expect(comptime facade.supportsCallScoped(i32));
    try std.testing.expect(comptime !facade.supportsCallScoped(godot.ownership.Ref(godot.classes.core.Resource)));
}

const std = @import("std");

const godot = @import("../godot.zig");
const Conversion = godot.annotations.Conversion;
const collections = godot.collections;
const interface = godot.bindings.interface;
const conversion = @import("../conversion.zig");
