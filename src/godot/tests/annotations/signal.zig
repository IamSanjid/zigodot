//! `Signal` declaration discovery, typed emit, and shared connect-core coverage.

const Fixture = struct {
    pub const Extends = godot.classes.core.Node;
    /// A nested namespace with declarations is not a Signal marker.
    pub const Nested = struct {
        pub const MAX_HEALTH = 100;
    };
    pub const HealthChanged = godot.annotations.Signal("health_changed", .{
        .{ "health", i32 },
        .{ "source", ?*godot.classes.core.Node },
    });
    pub const Pinged = godot.annotations.Signal("pinged", .{});

    pub fn methods(self: *const @This()) void {
        _ = self;
    }
};

/// A lookalike without the marker must not be discovered as a signal.
const LookalikeOwner = struct {
    pub const Lookalike = struct {
        pub const name = "pinged";
        pub const args = .{.{ "health", i32 }};
    };
};

/// A nested namespace is not a Signal marker.
const NamespaceOwner = struct {
    pub const Nested = struct {
        pub const MAX_HEALTH = 100;
    };
};

fn checkSignalDeclaration() void {
    const markers = godot.annotations.findSignals(Fixture);
    if (markers.len != 2) @compileError("findSignals must report every flat Signal declaration");
    if (!std.mem.eql(u8, markers[0].name, "health_changed")) @compileError("the engine name is the first Signal argument");
    const HealthArgs = markers[0].args;
    if (comptime HealthArgs.len != 2) @compileError("signal arguments must be preserved");
    if (!std.mem.eql(u8, HealthArgs[0][0], "health")) @compileError("signal argument names are preserved");
    if (comptime HealthArgs[0][1] != i32) @compileError("signal argument types must be preserved");
    if (!std.mem.eql(u8, HealthArgs[1][0], "source")) @compileError("signal argument names are preserved");
    if (comptime HealthArgs[1][1] != ?*godot.classes.core.Node) @compileError("object argument types must be preserved");
    if (!std.mem.eql(u8, markers[1].name, "pinged")) @compileError("argument-less signals must be discoverable");
    if (comptime markers[1].args.len != 0) @compileError("argument-less signals must report no arguments");

    if (godot.annotations.findSignals(LookalikeOwner).len != 0) @compileError("a lookalike is not a Signal marker");
    if (godot.annotations.findSignals(NamespaceOwner).len != 0) @compileError("a nested namespace is not a Signal marker");

    if (Fixture.HealthChanged.marker != godot.annotations.marker.Kind.signal)
        @compileError("Signal markers must declare marker.Kind.signal");
    if (Fixture.Pinged.marker != godot.annotations.marker.Kind.signal)
        @compileError("every Signal marker must declare marker.Kind.signal");
    if (godot.annotations.marker.kindOf(LookalikeOwner.Lookalike) != null)
        @compileError("a Signal lookalike must not declare an annotation marker");
    if (godot.annotations.marker.is(LookalikeOwner.Lookalike, .signal))
        @compileError("a Signal lookalike must not claim the signal kind");
    if (godot.annotations.marker.is(Fixture.HealthChanged, .constants))
        @compileError("Signal markers must not identify as another family");
}

/// Emit coverage: a real Base marker over a real engine class, so the owner
/// resolution and both argument forms are analyzed.
const EmitFixture = struct {
    pub const Extends = godot.classes.core.Node;
    base: godot.annotations.Base(Extends) = .{},
    pub const HealthChanged = godot.annotations.Signal("health_changed", .{
        .{ "health", i32 },
        .{ "source", ?*godot.classes.core.Node },
    });
    pub const Pinged = godot.annotations.Signal("pinged", .{});
    /// `Variant` is the untyped argument exception: `.nil` metadata, transparent
    /// emit storage.
    pub const Anything = godot.annotations.Signal("anything", .{
        .{ "payload", godot.builtins.Variant },
    });
};

/// Custom converter argument: the declared Zig type is `Duration`; the engine
/// representation (`i32`) is derived through the conversion layer by both emit
/// and registration.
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

/// Converter to an object pointer: registration must expose the engine class
/// name (`Node`) rather than the converter type's empty class name.
const NodeRef = struct {
    node: ?*godot.classes.core.Node,

    pub const GodotConversion = godot.annotations.Conversion(.{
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

const ConversionFixture = struct {
    pub const Extends = godot.classes.core.Node;
    base: godot.annotations.Base(Extends) = .{},
    pub const DurationChanged = godot.annotations.Signal("duration_changed", .{
        .{ "duration", Duration },
    });
    pub const NodeChanged = godot.annotations.Signal("node_changed", .{
        .{ "node", NodeRef },
    });
};

/// RefCounted argument coverage: the raw pointer and the `Ref` converter both
/// emit borrowed Variant views; the caller keeps its reference alive for dispatch.
const RefCountedFixture = struct {
    pub const Extends = godot.classes.core.Node;
    base: godot.annotations.Base(Extends) = .{},
    pub const ResourceChanged = godot.annotations.Signal("resource_changed", .{
        .{ "resource", ?*godot.classes.core.Resource },
        .{ "owned", godot.ownership.Ref(godot.classes.core.Resource) },
    });
};

/// Typed container wrapper argument: a declared conversion type whose Variant
/// path registers as an Array; engine calls stay analysis-only.
const ContainerFixture = struct {
    pub const Extends = godot.classes.core.Node;
    base: godot.annotations.Base(Extends) = .{},
    pub const NumbersChanged = godot.annotations.Signal("numbers_changed", .{
        .{ "numbers", godot.collections.Array(i32) },
    });
};

fn checkEmitPath() void {
    // The registration bodies are analyzed, never executed: `StringName`
    // construction needs an initialized engine.
    _ = godot.registration.classdb.postRegistrationCallback(EmitFixture);
    _ = godot.registration.classdb.postRegistrationCallback(ConversionFixture);

    var fixture: EmitFixture = .{};
    _ = EmitFixture.HealthChanged.emit(&fixture, .{ 10, &fixture });
    _ = EmitFixture.HealthChanged.emit(&fixture, .{ 10, null });
    _ = EmitFixture.Pinged.emit(&fixture, .{});
    _ = EmitFixture.Anything.emit(&fixture, .{godot.builtins.Variant.nil});
}

/// Compile-only coverage of the declared-Zig-type conversion contract.
fn checkConversionPath() void {
    var fixture: ConversionFixture = .{};
    _ = ConversionFixture.DurationChanged.emit(&fixture, .{Duration{ .millis = 42 }});
    _ = ConversionFixture.NodeChanged.emit(&fixture, .{NodeRef{ .node = null }});

    if (comptime conversion.engineType(Duration) != i32)
        @compileError("a signal argument must derive its engine type through conversion");
    if (comptime conversion.variantType(Duration) != .int)
        @compileError("a signal argument must derive its Variant type through conversion");
    // The same contextual gate registration and emit use.
    conversion.checkReadable(
        Duration,
        .variant,
        "Signal 'duration_changed' argument 'duration'",
    );

    // Converter emit passes the borrowed `to_engine` view to a borrowed Variant;
    // no owning converter temporary is created.
    if (comptime !conversion.canBorrowVariant(Duration))
        @compileError("scalar-engine converter signal arguments must emit borrowed views");
    if (comptime !conversion.canBorrowVariant(NodeRef))
        @compileError("object-engine converter signal arguments must emit borrowed views");

    // Registration derives the class name from the converter's engine type.
    if (comptime !std.mem.eql(u8, conversion.engineClassName(NodeRef), "Node"))
        @compileError("a converter signal argument must expose its engine class name");
}

fn checkContainerPath() void {
    // Registration and emit bodies are analyzed, never executed.
    _ = godot.registration.classdb.postRegistrationCallback(ContainerFixture);

    var fixture: ContainerFixture = .{};
    _ = ContainerFixture.NumbersChanged.emit(&fixture, .{godot.collections.Array(i32).init()});

    // A wrapper argument is Variant-path only; its metadata follows the engine
    // container the wrapper converts to.
    const Container = godot.collections.Array(i32);
    if (comptime conversion.canBorrowVariant(Container))
        @compileError("managed-engine converters must emit an owning Variant destination");
    if (comptime conversion.variantType(Container) != .array)
        @compileError("a wrapper signal argument must register as an Array Variant");
    conversion.checkReadable(Container, .variant, "Signal 'numbers_changed' argument 'numbers'");
}

fn checkRefCountedArgumentPath() void {
    // Registration and emit bodies are analyzed, never executed.
    _ = godot.registration.classdb.postRegistrationCallback(RefCountedFixture);

    var fixture: RefCountedFixture = .{};
    _ = RefCountedFixture.ResourceChanged.emit(&fixture, .{
        null,
        godot.ownership.Ref(godot.classes.core.Resource).empty,
    });
}

// Typed connect coverage: spec shapes, handler signatures, both object paths,
// and the Connection handle. Engine calls are analyzed, never executed.
const ConnectFixture = struct {
    pub const Extends = godot.classes.core.Node;
    base: godot.annotations.Base(Extends) = .{},
    calls: i32 = 0,
    pub const HealthChanged = godot.annotations.Signal("health_changed", .{
        .{ "health", i32 },
        .{ "source", ?*godot.classes.core.Node },
    });
    pub const Pinged = godot.annotations.Signal("pinged", .{});
};

const ConnectContext = struct {
    calls: i32 = 0,
};

fn onConnectHealth(ctx: *ConnectContext, health: i32, source: ?*godot.classes.core.Node) void {
    _ = health;
    _ = source;
    ctx.calls += 1;
}

fn onConnectPing(ctx: *ConnectContext) void {
    ctx.calls += 1;
}

fn memberConnectHealth(self: *ConnectFixture, health: i32, source: ?*godot.classes.core.Node) void {
    _ = health;
    _ = source;
    self.calls += 1;
}

fn memberConnectPing(self: *ConnectFixture) void {
    self.calls += 1;
}

fn onConnectChildEntered(ctx: *ConnectContext, node: ?*godot.classes.core.Node) void {
    _ = node;
    ctx.calls += 1;
}

fn memberConnectChildEntered(self: *ConnectFixture, node: ?*godot.classes.core.Node) void {
    _ = node;
    self.calls += 1;
}

fn onConnectRangeValue(ctx: *ConnectContext, value: f64) void {
    _ = value;
    ctx.calls += 1;
}

fn memberConnectRangeValue(self: *ConnectFixture, value: f64) void {
    _ = value;
    self.calls += 1;
}

fn onConnectHealthAppended(
    ctx: *ConnectContext,
    health: i32,
    source: ?*godot.classes.core.Node,
    appended: ?*godot.classes.core.Object,
) void {
    _ = health;
    _ = source;
    _ = appended;
    ctx.calls += 1;
}

fn memberConnectHealthAppended(
    self: *ConnectFixture,
    health: i32,
    source: ?*godot.classes.core.Node,
    appended: ?*godot.classes.core.Object,
) void {
    _ = health;
    _ = source;
    _ = appended;
    self.calls += 1;
}

/// Opaque-callable connect takes runtime flags: `reference_counted` selects the
/// erased handle's variant at runtime; one-shot ownership stays with the engine.
fn checkOpaqueRuntimeFlags(
    owner: *godot.classes.core.Node,
    callable: godot.builtins.Callable,
    connect_options: godot.classes.core.Object.ConnectOptions,
) void {
    var connection = SharedSignalFixture.HealthChanged.connect(owner, callable, connect_options) catch return;
    switch (connection) {
        .plain, .reference => {},
    }
    _ = connection.signalName();
    _ = connection.ownerId();
    _ = connection.isConnected();
    connection.disconnect();
    connection.deinit();
}

fn checkConnectPath() void {
    const allocator = std.testing.allocator;
    var fixture: ConnectFixture = .{};

    // Opaque callable: the connection retains its own reference, so the caller
    // deinitializes the original after connect.
    var callable = godot.builtins.Callable.fromClosure(
        allocator,
        ConnectContext{},
        onConnectHealth,
        .{},
    ) catch unreachable;
    var direct = ConnectFixture.HealthChanged.connect(&fixture, callable, .{}) catch unreachable;
    callable.deinit();
    direct.disconnect();
    direct.disconnect();
    direct.deinit();

    // Closure options: object-less, a zero-argument signal, and the optional
    // `.object` field that selects the object-bound constructor.
    var zero = ConnectFixture.Pinged.connectClosure(&fixture, allocator, .{
        .context = ConnectContext{},
        .handler = onConnectPing,
        .callable_options = .{ .name = "test.ping" },
    }, .{}) catch unreachable;
    zero.deinit();

    var health = ConnectFixture.HealthChanged.connectClosure(&fixture, allocator, .{
        .context = ConnectContext{},
        .handler = onConnectHealth,
        .object = null,
    }, .{}) catch unreachable;
    health.disconnect();
    health.deinit();

    // Member forms: object-less and the object-bound path.
    var member = ConnectFixture.HealthChanged.connectMemberFunction(
        &fixture,
        allocator,
        &fixture,
        memberConnectHealth,
        .{},
        .{},
    ) catch unreachable;
    member.deinit();

    var member_object = ConnectFixture.Pinged.connectMemberFunctionWithObject(
        &fixture,
        allocator,
        &fixture,
        memberConnectPing,
        null,
        .{ .name = "test.member_ping" },
        .{},
    ) catch unreachable;
    member_object.deinit();

    // Connect options are the engine Object connect options.
    var deferred = ConnectFixture.Pinged.connectClosure(&fixture, allocator, .{
        .context = ConnectContext{},
        .handler = onConnectPing,
    }, .{ .flags = .{ .deferred = true } }) catch unreachable;
    deferred.deinit();

    // The instance-bound handle resolves the mutable engine base once; flat and
    // bound forms share the same mutable-owner rule.
    var bound = godot.signal(&fixture, .Pinged).connectClosure(
        allocator,
        .{
            .context = ConnectContext{},
            .handler = onConnectPing,
        },
        .{},
    ) catch unreachable;
    bound.deinit();

    // Typed flags are comptime and all accepted; the handle stays erased. Only
    // `append_source_object` changes handler arity, and `persist` may warn.
    var erased_plain: signal_core.Connection = ConnectFixture.Pinged.connectClosure(&fixture, allocator, .{
        .context = ConnectContext{},
        .handler = onConnectPing,
    }, .{ .flags = .{ .deferred = true, .one_shot = true } }) catch unreachable;
    erased_plain.deinit();

    var erased_reference: signal_core.Connection = ConnectFixture.HealthChanged.connectMemberFunction(
        &fixture,
        allocator,
        &fixture,
        memberConnectHealth,
        .{},
        .{ .flags = .{ .reference_counted = true } },
    ) catch unreachable;
    erased_reference.deinit();

    // Typed flags stay comptime: `reference_counted` with `one_shot` selects a
    // `.reference` handle while the engine owns the one-shot unit; `persist` is
    // accepted and the shared `openConnection` warns when the connection cannot
    // serialize.
    var erased_one_shot_reference: signal_core.Connection = ConnectFixture.HealthChanged.connectMemberFunction(
        &fixture,
        allocator,
        &fixture,
        memberConnectHealth,
        .{},
        .{ .flags = .{ .reference_counted = true, .one_shot = true } },
    ) catch unreachable;
    erased_one_shot_reference.deinit();

    // append_source_object appends the emitting object after the signal
    // arguments, so the trailing handler parameter is the engine Object.
    var appended_closure = ConnectFixture.HealthChanged.connectClosure(&fixture, allocator, .{
        .context = ConnectContext{},
        .handler = onConnectHealthAppended,
    }, .{ .flags = .{ .append_source_object = true } }) catch unreachable;
    appended_closure.deinit();

    var appended_member = ConnectFixture.HealthChanged.connectMemberFunction(
        &fixture,
        allocator,
        &fixture,
        memberConnectHealthAppended,
        .{},
        .{ .flags = .{ .append_source_object = true } },
    ) catch unreachable;
    appended_member.deinit();
}

/// Typed `persist`: accepted by both forms, while the handle variant still
/// follows the remaining flags. Analyzed only; the shared warning is not asserted.
fn checkTypedPersistConnectPath(owner: *ConnectFixture) void {
    var plain = ConnectFixture.Pinged.connectClosure(owner, std.testing.allocator, .{
        .context = ConnectContext{},
        .handler = onConnectPing,
        .callable_options = .{ .name = "test.persist_closure" },
    }, .{ .flags = .{ .persist = true } }) catch return;
    switch (plain) {
        .plain => {},
        .reference => |reference| {
            _ = reference.released;
        },
    }
    plain.deinit();

    var reference = ConnectFixture.HealthChanged.connectMemberFunction(
        owner,
        std.testing.allocator,
        owner,
        memberConnectHealth,
        .{ .name = "test.persist_member" },
        .{ .flags = .{ .persist = true, .reference_counted = true } },
    ) catch return;
    switch (reference) {
        .plain => {},
        .reference => |handle| {
            _ = handle.released;
        },
    }
    reference.deinit();
}

/// The exported handle shape: one erased union for every signal, with private
/// metadata and the reference release gate.
fn checkConnectionApi() void {
    const Connection = signal_core.Connection;
    if (comptime @TypeOf(Connection) != type)
        @compileError("Connection must be one non-generic type, not a comptime-signal-name factory");
    const info = @typeInfo(Connection).@"union";
    if (comptime info.tag_type == null) @compileError("Connection must be a tagged union");
    if (comptime info.field_names.len != 2)
        @compileError("Connection must declare exactly the plain and reference variants");
    if (comptime !std.mem.eql(u8, info.field_names[0], "plain") or
        !std.mem.eql(u8, info.field_names[1], "reference"))
        @compileError("Connection variants must be plain and reference, in order");
    if (comptime @FieldType(Connection, "plain") != Connection.Plain)
        @compileError("Connection.plain must carry Connection.Plain");
    if (comptime @FieldType(Connection, "reference") != Connection.Reference)
        @compileError("Connection.reference must carry Connection.Reference");
    if (comptime @hasField(Connection, "name"))
        @compileError("Connection must not store a signal-name field");
    if (comptime @hasDecl(Connection, "ReferenceOneShot"))
        @compileError("Connection must keep one-shot in engine connect flags, not a ReferenceOneShot variant");

    // The metadata stays private: it carries the owned callable, and a raw copy
    // does not retain, so inspection is limited to the payload accessors.
    if (comptime @hasDecl(Connection, "Metadata"))
        @compileError("Connection.Metadata must stay private; inspect a handle through signalName/ownerId/isConnected");
    if (comptime @hasDecl(Connection, "metadata"))
        @compileError("Connection.metadata must stay private; it returns a callable-bearing metadata copy");

    const plain_info = @typeInfo(Connection.Plain).@"struct";
    if (comptime plain_info.field_names.len != 1 or
        !std.mem.eql(u8, plain_info.field_names[0], "metadata"))
        @compileError("Connection.Plain must carry exactly the nested metadata");

    const Metadata = @FieldType(Connection.Plain, "metadata");
    if (comptime @TypeOf(Metadata) != type)
        @compileError("Connection metadata must be a struct type");
    const metadata_info = @typeInfo(Metadata).@"struct";
    if (comptime metadata_info.field_names.len != 3)
        @compileError("Connection metadata must store exactly the signal name, the owner instance id, and the callable");
    if (comptime !std.mem.eql(u8, metadata_info.field_names[0], "signal_name") or
        !std.mem.eql(u8, metadata_info.field_names[1], "owner_id") or
        !std.mem.eql(u8, metadata_info.field_names[2], "callable"))
        @compileError("Connection metadata must store exactly signal_name, owner_id, and callable");
    if (comptime @FieldType(Metadata, "signal_name") != godot.builtins.StringName)
        @compileError("Connection metadata must cache the static engine StringName");
    if (comptime @FieldType(Metadata, "owner_id") != godot.bindings.interface.ObjectInstanceID)
        @compileError("Connection must track the owner by instance id, not the owner pointer");
    if (comptime @FieldType(Metadata, "callable") != godot.builtins.Callable)
        @compileError("Connection must store one owned callable");
    if (comptime @hasField(Metadata, "name") or @hasField(Metadata, "owner") or
        @hasField(Metadata, "connected") or @hasField(Metadata, "released"))
        @compileError("Connection metadata must not store a name, owner pointer, liveness flag, or released marker");
    if (comptime @FieldType(Connection.Reference, "metadata") != Metadata)
        @compileError("every Connection variant must carry the same metadata");

    const reference_info = @typeInfo(Connection.Reference).@"struct";
    if (comptime reference_info.field_names.len != 2)
        @compileError("Connection.Reference must store the nested metadata and its released gate");
    if (comptime !std.mem.eql(u8, reference_info.field_names[0], "metadata"))
        @compileError("Connection.Reference must start with the nested metadata");
    if (comptime !std.mem.eql(u8, reference_info.field_names[1], "released"))
        @compileError("Connection.Reference must end with its released gate");
    if (comptime @FieldType(Connection.Reference, "released") != bool)
        @compileError("Connection.Reference.released must be a bool");
    if (comptime (reference_info.field_attrs[1].defaultValue(bool) orelse true) != false)
        @compileError("Connection.Reference.released must default to false");
    if (comptime @hasField(Connection.Reference, "flags") or
        @hasField(Connection.Reference, "one_shot"))
        @compileError("Connection.Reference must not store one-shot or flags state; the engine owns the one-shot unit");
    if (comptime @hasField(Connection.Reference, "name") or @hasField(Connection.Reference, "owner") or
        @hasField(Connection.Reference, "connected"))
        @compileError("Connection.Reference must not store a name, owner pointer, or liveness flag");

    if (comptime !@hasDecl(Connection, "disconnect")) @compileError("Connection must expose disconnect");
    if (comptime !@hasDecl(Connection, "deinit")) @compileError("Connection must expose deinit");
    if (comptime !@hasDecl(Connection, "isConnected")) @compileError("Connection must expose isConnected");
    if (comptime @TypeOf(Connection.isConnected) != fn (*const Connection) bool)
        @compileError("Connection.isConnected must be a *const Connection -> bool query");
    if (comptime @hasDecl(Connection, "isReleased"))
        @compileError("Connection must expose engine liveness as isConnected, not isReleased");
    if (comptime !@hasDecl(Connection, "signalName")) @compileError("Connection must expose signalName");
    if (comptime @TypeOf(Connection.signalName) != fn (*const Connection) godot.builtins.StringName)
        @compileError("Connection.signalName must return the cached static StringName");
    if (comptime !@hasDecl(Connection, "ownerId")) @compileError("Connection must expose ownerId");
    if (comptime @hasDecl(Connection, "release"))
        @compileError("Connection must expose cleanup through deinit, not a separate release");
    if (comptime godot.annotations.Connection != Connection)
        @compileError("annotations.Connection must re-export the shared signal core Connection");
    if (comptime ConnectFixture.HealthChanged.ConnectOptions != godot.classes.core.Object.ConnectOptions)
        @compileError("Signal.ConnectOptions must be the engine Object connect options");

    var connection: Connection = undefined;
    connection.disconnect();
    connection.deinit();
}

/// Shared core coverage: `signal.Signal` is the unified descriptor; the marker
/// re-exports it and the connect forms return the same erased handle.
const SharedSignalFixture = struct {
    pub const Extends = godot.classes.core.Node;
    base: godot.annotations.Base(Extends) = .{},
    calls: i32 = 0,
    pub const HealthChanged = signal_core.Signal("health_changed", .{
        .{ "health", i32 },
        .{ "source", ?*godot.classes.core.Node },
    });
};

fn memberSharedSignalHealth(self: *SharedSignalFixture, health: i32, source: ?*godot.classes.core.Node) void {
    _ = health;
    _ = source;
    self.calls += 1;
}

fn checkSharedSignalApi() void {
    const Descriptor = signal_core.Signal("x", .{.{ "value", i32 }});
    if (comptime Descriptor != godot.annotations.Signal("x", .{.{ "value", i32 }}))
        @compileError("annotations.Signal must re-export the shared signal core Signal");
    if (comptime !@hasDecl(Descriptor, "connect")) @compileError("Signal must expose connect");
    if (comptime !@hasDecl(Descriptor, "connectClosure"))
        @compileError("Signal must expose connectClosure");
    if (comptime !@hasDecl(Descriptor, "connectMemberFunction"))
        @compileError("Signal must expose connectMemberFunction");
    if (comptime !@hasDecl(Descriptor, "connectMemberFunctionWithObject"))
        @compileError("Signal must expose connectMemberFunctionWithObject");
    if (comptime !@hasDecl(Descriptor, "emit")) @compileError("Signal must expose typed emit");
    if (comptime Descriptor.marker != godot.annotations.marker.Kind.signal)
        @compileError("Signal must claim the signal annotation marker identity");
    if (comptime !std.mem.eql(u8, Descriptor.name, "x"))
        @compileError("Signal must expose its comptime signal name");
    if (comptime Descriptor.args.len != 1)
        @compileError("Signal must expose its declared argument list");

    // The extension marker re-exports the same erased handle, and the shared
    // factory's connect forms return it.
    if (comptime godot.annotations.Connection != signal_core.Connection)
        @compileError("annotations.Connection must re-export the shared signal core Connection");
}

fn checkSharedSignalConnectPath() void {
    const allocator = std.testing.allocator;
    var fixture: SharedSignalFixture = .{};

    var callable = godot.builtins.Callable.fromClosure(
        allocator,
        ConnectContext{},
        onConnectHealth,
        .{},
    ) catch unreachable;
    var direct: signal_core.Connection =
        SharedSignalFixture.HealthChanged.connect(&fixture, callable, .{}) catch unreachable;
    callable.deinit();
    direct.disconnect();
    direct.deinit();

    var closure = SharedSignalFixture.HealthChanged.connectClosure(&fixture, allocator, .{
        .context = ConnectContext{},
        .handler = onConnectHealth,
    }, .{}) catch unreachable;
    closure.deinit();

    var member = SharedSignalFixture.HealthChanged.connectMemberFunction(
        &fixture,
        allocator,
        &fixture,
        memberSharedSignalHealth,
        .{},
        .{},
    ) catch unreachable;
    member.deinit();
}

/// Engine-class owner resolution through the same core path; analyzed only.
fn checkSharedSignalEngineOwner(owner: *godot.classes.core.Node, callable: godot.builtins.Callable) void {
    var connection = SharedSignalFixture.HealthChanged.connect(owner, callable, .{}) catch unreachable;
    connection.deinit();
}

/// Generated engine-class signals: codegen emits one `signal.Signal` descriptor
/// per engine signal, with the same identity, emit, and connect forms. Analyzed only.
fn checkGeneratedEngineSignals() void {
    const Node = godot.classes.core.Node;

    inline for (.{ Node.Ready, Node.Renamed, Node.ChildEnteredTree }) |Generated| {
        if (comptime !@hasDecl(Generated, "name"))
            @compileError("a generated engine signal must expose its engine name");
        if (comptime !@hasDecl(Generated, "args"))
            @compileError("a generated engine signal must expose its argument list");
        if (comptime !@hasDecl(Generated, "connect"))
            @compileError("a generated engine signal must expose connect");
        if (comptime !@hasDecl(Generated, "connectClosure"))
            @compileError("a generated engine signal must expose connectClosure");
        if (comptime !@hasDecl(Generated, "connectMemberFunction"))
            @compileError("a generated engine signal must expose connectMemberFunction");
        if (comptime !@hasDecl(Generated, "connectMemberFunctionWithObject"))
            @compileError("a generated engine signal must expose connectMemberFunctionWithObject");
        if (comptime Generated.ConnectOptions != godot.classes.core.Object.ConnectOptions)
            @compileError("a generated engine signal must expose the engine connect options");
        if (comptime Generated.marker != godot.annotations.marker.Kind.signal)
            @compileError("a generated engine signal must carry the unified Signal marker identity");
        if (comptime !@hasDecl(Generated, "emit"))
            @compileError("a generated engine signal must carry the unified typed emit");
    }

    // Generated descriptors are the unified descriptor type itself, so the
    // extension marker and generated output share one implementation.
    if (comptime Node.Ready != signal_core.Signal("ready", .{}))
        @compileError("a generated engine signal must be the unified Signal descriptor");
    if (comptime Node.Renamed != signal_core.Signal("renamed", .{}))
        @compileError("a generated engine signal must be the unified Signal descriptor");
    if (comptime Node.ChildEnteredTree != signal_core.Signal("child_entered_tree", .{.{ "node", ?*Node }}))
        @compileError("a generated engine signal must be the unified Signal descriptor");

    if (comptime !std.mem.eql(u8, Node.Ready.name, "ready"))
        @compileError("Node.Ready must keep the generated engine name");
    if (comptime !std.mem.eql(u8, Node.Renamed.name, "renamed"))
        @compileError("Node.Renamed must keep the generated engine name");
    if (comptime !std.mem.eql(u8, Node.ChildEnteredTree.name, "child_entered_tree"))
        @compileError("Node.ChildEnteredTree must keep the generated engine name");

    if (comptime Node.Ready.args.len != 0) @compileError("Node.Ready must declare no arguments");
    if (comptime Node.Renamed.args.len != 0) @compileError("Node.Renamed must declare no arguments");
    if (comptime Node.ChildEnteredTree.args.len != 1)
        @compileError("Node.ChildEnteredTree must declare its engine argument");
    if (comptime !std.mem.eql(u8, Node.ChildEnteredTree.args[0][0], "node"))
        @compileError("Node.ChildEnteredTree must keep the generated argument name");
    if (comptime Node.ChildEnteredTree.args[0][1] != ?*Node)
        @compileError("Node.ChildEnteredTree must declare its generated optional argument type");

    // Engine signal arguments travel as engine Variants, where an API `float`
    // is a `double`: a generated float argument is Variant `f64` regardless of
    // the build's public `real_t`.
    if (comptime godot.classes.core.Range.ValueChanged !=
        signal_core.Signal("value_changed", .{.{ "value", f64 }}))
        @compileError("a generated float engine signal must be the unified Signal descriptor with an f64 argument");
    if (comptime godot.classes.core.Range.ValueChanged.args.len != 1)
        @compileError("Range.ValueChanged must declare its engine argument");
    if (comptime !std.mem.eql(u8, godot.classes.core.Range.ValueChanged.args[0][0], "value"))
        @compileError("Range.ValueChanged must keep the generated argument name");
    if (comptime godot.classes.core.Range.ValueChanged.args[0][1] != f64)
        @compileError("a generated float engine signal argument must be the Variant f64 type");
    if (comptime godot.classes.core.XRController3D.InputFloatChanged.args[1][1] != f64)
        @compileError("a generated float engine signal argument must be the Variant f64 type");
    if (comptime godot.classes.core.OpenXRInterface.RefreshRateChanged.args[0][1] != f64)
        @compileError("a generated float engine signal argument must be the Variant f64 type");

    // A class with only inherited descriptors still owns the instance-bound
    // `signal` method, and its descriptors alias the declaring ancestor.
    const ScriptLanguage = godot.classes.core.ScriptLanguage;
    const Object = godot.classes.core.Object;
    if (comptime !@hasDecl(ScriptLanguage, "signal"))
        @compileError("a class with only inherited signals must expose the shared signal method");
    if (comptime @TypeOf(ScriptLanguage.signal) != @TypeOf(signal_core.signal))
        @compileError("the generated signal method must be the shared signal core function");
    if (comptime ScriptLanguage.ScriptChanged != Object.ScriptChanged)
        @compileError("an inherited engine signal must alias the ancestor descriptor");
    if (comptime ScriptLanguage.PropertyListChanged != Object.PropertyListChanged)
        @compileError("an inherited engine signal must alias the ancestor descriptor");
}

/// Inherited-only signals bind through the shared `signal` method resolved on
/// the ancestor descriptor. Analyzed only.
fn checkInheritedSignalAlias(owner: *godot.classes.core.ScriptLanguage) void {
    _ = owner.signal(.ScriptChanged);
    _ = owner.signal(.PropertyListChanged);
}

/// Generated descriptors connect through the same core: zero-argument closure
/// and member forms, plus the generated `?*Node` argument form. Analyzed only.
fn checkGeneratedEngineSignalConnectPath() void {
    const allocator = std.testing.allocator;
    var fixture: ConnectFixture = .{};

    var closure = godot.classes.core.Node.Renamed.connectClosure(&fixture, allocator, .{
        .context = ConnectContext{},
        .handler = onConnectPing,
    }, .{}) catch unreachable;
    closure.deinit();

    var member = godot.classes.core.Node.Ready.connectMemberFunction(
        &fixture,
        allocator,
        &fixture,
        memberConnectPing,
        .{},
        .{},
    ) catch unreachable;
    member.deinit();

    var child_closure = godot.classes.core.Node.ChildEnteredTree.connectClosure(&fixture, allocator, .{
        .context = ConnectContext{},
        .handler = onConnectChildEntered,
    }, .{}) catch unreachable;
    child_closure.deinit();

    var child_member = godot.classes.core.Node.ChildEnteredTree.connectMemberFunction(
        &fixture,
        allocator,
        &fixture,
        memberConnectChildEntered,
        .{},
        .{},
    ) catch unreachable;
    child_member.deinit();

    var callable = godot.builtins.Callable.fromClosure(
        allocator,
        ConnectContext{},
        onConnectPing,
        .{},
    ) catch unreachable;
    var direct: signal_core.Connection =
        godot.classes.core.Node.ChildEnteredTree.connect(&fixture, callable, .{}) catch unreachable;
    callable.deinit();
    direct.deinit();

    // A generated float engine signal takes Variant-correct `f64` handlers and
    // emits an `f64` value; analyzed only.
    const range_owner: *godot.classes.core.Range = undefined;
    var range_closure = godot.classes.core.Range.ValueChanged.connectClosure(range_owner, allocator, .{
        .context = ConnectContext{},
        .handler = onConnectRangeValue,
    }, .{}) catch unreachable;
    range_closure.deinit();

    var range_member = godot.classes.core.Range.ValueChanged.connectMemberFunction(
        range_owner,
        allocator,
        &fixture,
        memberConnectRangeValue,
        .{},
        .{},
    ) catch unreachable;
    range_member.deinit();

    var range_callable = godot.builtins.Callable.fromClosure(
        allocator,
        ConnectContext{},
        onConnectRangeValue,
        .{},
    ) catch unreachable;
    var range_direct = godot.classes.core.Range.ValueChanged.connect(range_owner, range_callable, .{}) catch unreachable;
    range_callable.deinit();
    range_direct.deinit();

    _ = godot.classes.core.Range.ValueChanged.emit(range_owner, .{@as(f64, 1.5)});
}

comptime {
    checkSignalDeclaration();
    _ = &checkEmitPath;
    _ = &checkConversionPath;
    _ = &checkContainerPath;
    _ = &checkRefCountedArgumentPath;
    _ = &checkConnectPath;
    _ = &checkTypedPersistConnectPath;
    _ = &checkOpaqueRuntimeFlags;
    _ = &checkConnectionApi;
    _ = &checkSharedSignalApi;
    _ = &checkSharedSignalConnectPath;
    _ = &checkSharedSignalEngineOwner;
    checkGeneratedEngineSignals();
    _ = &checkInheritedSignalAlias;
    _ = &checkGeneratedEngineSignalConnectPath;
}

test "signals are discovered in declaration order" {
    const markers = comptime godot.annotations.findSignals(Fixture);
    try std.testing.expectEqual(@as(usize, 2), markers.len);
    try std.testing.expectEqualStrings("health_changed", markers[0].name);
    try std.testing.expectEqualStrings("pinged", markers[1].name);
}

test "converter signal arguments keep their declared Zig type" {
    const markers = comptime godot.annotations.findSignals(ConversionFixture);
    try std.testing.expectEqual(@as(usize, 2), markers.len);
    try std.testing.expectEqualStrings("duration_changed", markers[0].name);
    const args = markers[0].args;
    try std.testing.expectEqual(@as(usize, 1), args.len);
    try std.testing.expectEqualStrings("duration", args[0][0]);
    try std.testing.expectEqual(Duration, args[0][1]);
    try std.testing.expectEqualStrings("node_changed", markers[1].name);
    try std.testing.expectEqual(NodeRef, markers[1].args[0][1]);
}

test "RefCounted signal arguments are borrowed Variant views" {
    const args = RefCountedFixture.ResourceChanged.args;
    try std.testing.expect(conversion.canBorrowVariant(args[0][1]));
    try std.testing.expect(conversion.canBorrowVariant(args[1][1]));
}

test "wrapper signal arguments expose Array Variant metadata" {
    const markers = comptime godot.annotations.findSignals(ContainerFixture);
    try std.testing.expectEqual(@as(usize, 1), markers.len);
    try std.testing.expectEqualStrings("numbers_changed", markers[0].name);
    try std.testing.expectEqual(godot.collections.Array(i32), markers[0].args[0][1]);
    try std.testing.expect(conversion.support(godot.collections.Array(i32)).variant);
    try std.testing.expectEqual(
        godot.bindings.interface.VariantType.array,
        conversion.variantType(godot.collections.Array(i32)).?,
    );
}

test "released reference handle skips the engine disconnect" {
    // Engine-free: a handle already marked released returns before building an
    // engine name, resolving the owner, or decrementing; the flag stays set.
    var connection: signal_core.Connection = .{ .reference = .{
        .metadata = .{
            .signal_name = std.mem.zeroes(godot.builtins.StringName),
            .owner_id = 0,
            .callable = std.mem.zeroes(godot.builtins.Callable),
        },
    } };
    try std.testing.expect(!connection.reference.released);
    connection.reference.released = true;
    connection.disconnect();
    try std.testing.expect(connection.reference.released);
}

test "connection metadata is read from the active variant payload" {
    // Engine-free: `signalName`/`ownerId` read the active payload, so each
    // variant returns its own values. The zeroed callables own nothing.
    const plain: signal_core.Connection = .{ .plain = .{ .metadata = .{
        .signal_name = std.mem.zeroes(godot.builtins.StringName),
        .owner_id = 11,
        .callable = std.mem.zeroes(godot.builtins.Callable),
    } } };
    const reference: signal_core.Connection = .{ .reference = .{
        .metadata = .{
            .signal_name = std.mem.zeroes(godot.builtins.StringName),
            .owner_id = 22,
            .callable = std.mem.zeroes(godot.builtins.Callable),
        },
        .released = true,
    } };

    try std.testing.expectEqual(@as(godot.bindings.interface.ObjectInstanceID, 11), plain.ownerId());
    try std.testing.expectEqual(@as(godot.bindings.interface.ObjectInstanceID, 22), reference.ownerId());
}

const std = @import("std");

const godot = @import("../../godot.zig");
const conversion = @import("../../conversion.zig");
const signal_core = @import("../../signal.zig");
