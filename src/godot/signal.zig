//! Shared `Signal` descriptor core: the erased `Connection` handle, typed emit,
//! the typed connect forms, and their compile-time checks. Extension
//! `annotations.Signal` markers and generated engine-class signal descriptors
//! are this descriptor; registration and discovery stay with the surfaces that
//! own them.

/// One owned erased signal connection handle: a borrowed static signal-name
/// literal, the owner instance id, and one owned callable. Raw copies must
/// never be deinitialized.
pub const Connection = union(enum) {
    plain: Plain,
    reference: Reference,

    /// State every variant shares; private because copying the callable does not retain it.
    const Metadata = struct {
        /// Static engine name for the signal; never deinitialized.
        signal_name: builtins.StringName,
        owner_id: interface.ObjectInstanceID,
        callable: builtins.Callable,
    };

    /// A default-reference connection: one engine disconnect drops it.
    pub const Plain = struct {
        metadata: Metadata,
    };

    /// A reference-counted connection: one engine reference unit. The engine
    /// drops a one-shot unit on the first emission and keeps the first
    /// reference-counted connect's slot flags, so repeated connects of one
    /// callable must reuse that flag set.
    pub const Reference = struct {
        metadata: Metadata,
        /// Set once this handle attempted its one engine decrement.
        released: bool = false,
    };

    /// Disconnects one engine unit, if the owner still resolves and the slot
    /// exists. A reference one-shot follows the same unit semantics: a pending
    /// unit is canceled and a consumed one is a no-op, with no per-unit tracking.
    pub fn disconnect(self: *Connection) void {
        switch (self.*) {
            .plain => {},
            .reference => |*reference| {
                if (reference.released) return;
                reference.released = true;
            },
        }
        disconnectEngine(self.metadata());
    }

    /// The static engine name of the signal this handle connects. Never
    /// deinitialize the returned handle.
    pub fn signalName(self: *const Connection) builtins.StringName {
        return self.metadata().signal_name;
    }

    /// The connected owner's instance id, which stays valid after owner death.
    pub fn ownerId(self: *const Connection) interface.ObjectInstanceID {
        return self.metadata().owner_id;
    }

    /// The borrowed callable connected to the signal; valid until the handle is
    /// moved or consumed. Do not deinit it.
    pub fn callable(self: *const Connection) *const builtins.Callable {
        return switch (self.*) {
            .plain => |*plain| &plain.metadata.callable,
            .reference => |*reference| &reference.metadata.callable,
        };
    }

    /// Whether the engine still reports this callable connected for the signal.
    pub fn isConnected(self: *const Connection) bool {
        return engineConnected(self.metadata());
    }

    /// Releases only this handle's callable reference, leaving the engine
    /// connection live. The handle is consumed; never `deinit` or use it afterwards.
    pub fn detach(self: *Connection) void {
        switch (self.*) {
            .plain => |*plain| plain.metadata.callable.deinit(),
            .reference => |*reference| {
                reference.released = true;
                reference.metadata.callable.deinit();
            },
        }
    }

    /// Disconnects (see `disconnect`) then releases the owned callable exactly
    /// once; there is no automatic cleanup.
    pub fn deinit(self: *Connection) void {
        self.disconnect();
        switch (self.*) {
            .plain => |*plain| plain.metadata.callable.deinit(),
            .reference => |*reference| reference.metadata.callable.deinit(),
        }
    }

    fn metadata(self: *const Connection) Metadata {
        return switch (self.*) {
            .plain => |plain| plain.metadata,
            .reference => |reference| reference.metadata,
        };
    }
};

/// Disconnects one engine connection owned by a handle; a dead owner is a no-op.
fn disconnectEngine(metadata: Connection.Metadata) void {
    const owner: *classes.core.Object = objectFromId(metadata.owner_id) orelse return;
    if (!owner.isConnected(metadata.signal_name, metadata.callable)) return;
    owner.disconnect(metadata.signal_name, metadata.callable);
}

fn engineConnected(metadata: Connection.Metadata) bool {
    const owner: *classes.core.Object = objectFromId(metadata.owner_id) orelse return false;
    return owner.isConnected(metadata.signal_name, metadata.callable);
}

fn objectFromId(id: interface.ObjectInstanceID) ?*classes.core.Object {
    const raw = dispatcher.dispatch(.object_get_instance_from_id, .{id});
    return @ptrCast(raw);
}

/// Declares one signal descriptor for a comptime engine signal name and typed
/// argument list. `signal_args` is a tuple of `.{ "engine_arg_name", Type }`
/// pairs in engine order; each `Type` must be readable on the Variant path
/// (`conversion.checkReadable`). Emit and registration derive the engine types
/// through the conversion layer. See docs/signals.md#declaration.
pub fn Signal(comptime signal_name: [:0]const u8, comptime signal_args: anytype) type {
    validateArgs(signal_name, signal_args);
    inline for (signal_args) |pair| {
        const context = comptime std.fmt.comptimePrint(
            "Signal '{s}' argument '{s}'",
            .{ signal_name, pair[0] },
        );
        conversion.checkReadable(pair[1], .variant, context);
    }

    return struct {
        pub const name = signal_name;
        /// Argument declarations (`{ name, type }` pairs), in engine order.
        pub const args = signal_args;
        /// Annotation marker identity; see annotations/marker.zig.
        pub const marker = marker_kind.Kind.signal;
        /// Engine connect options accepted by the connect forms; every engine
        /// flag combination has a stated policy.
        pub const ConnectOptions = ObjectConnectOptions;

        /// Emits this signal on `owner`, a mutable `*T` engine or extension class
        /// instance resolved through the `Base` chain. Emitting changes engine
        /// object state, so a read-only `*const T` view is rejected. `values` is
        /// a positional tuple of declared Zig values in declaration order,
        /// converted through the conversion layer; null optionals emit as nil.
        /// See docs/signals.md.
        pub fn emit(owner: anytype, values: anytype) enums.Error {
            const OwnerT = OwnerType("Signal.emit", name, @TypeOf(owner));
            const ValuesT = @TypeOf(values);
            if (comptime !reflect.isTuple(ValuesT)) @compileError(std.fmt.comptimePrint(
                "Signal '{s}' expects a positional tuple of arguments, e.g. .{{ value, self }}; found: {s}",
                .{ name, @typeName(ValuesT) },
            ));
            if (comptime values.len != args.len) @compileError(std.fmt.comptimePrint(
                "Signal '{s}' expects {d} argument(s), found {d}.",
                .{ name, args.len, values.len },
            ));

            var vargs: [args.len]builtins.Variant = undefined;
            inline for (args, 0..) |pair, index| {
                if (comptime conversion.canBorrowVariant(pair[1])) {
                    conversion.borrowVariant(pair[1], values[index], &vargs[index]);
                } else {
                    conversion.encodeVariant(pair[1], values[index], &vargs[index]);
                }
            }
            defer inline for (args, 0..) |pair, index| {
                if (comptime !conversion.canBorrowVariant(pair[1])) vargs[index].deinit();
            };

            const object = ownerObject("Signal.emit", name, OwnerT, owner);
            return object.emitSignal(builtins.StringName.fromComptimeLatin1(name), vargs);
        }

        /// Borrowed form: connects an existing `Callable` and retains its own
        /// reference; the caller still owns and deinits the passed handle, and the
        /// flags pass through untouched (the `persist` check warns, never fails).
        pub fn connect(
            owner: anytype,
            callable: builtins.Callable,
            connect_options: ConnectOptions,
        ) !Connection {
            const retained = builtins.Callable.fromCallable(callable);
            return openConnection(
                resolveConnectOwner("Signal.connect", name, owner),
                name,
                retained,
                connect_options,
            );
        }

        /// Connects an owned `Callable`; ownership transfers to the connection and
        /// the caller must not deinit it. On error the callable is released.
        pub fn connectOwned(
            owner: anytype,
            callable: builtins.Callable,
            connect_options: ConnectOptions,
        ) !Connection {
            return openConnection(
                resolveConnectOwner("Signal.connectOwned", name, owner),
                name,
                callable,
                connect_options,
            );
        }

        /// Creates and connects a boxed closure callable.
        ///
        /// `closure_options` fields:
        /// - `.context`: boxed context `Ctx`; the handler receiver is `*Ctx` or
        ///   `*const Ctx`
        /// - `.handler`: non-generic function taking the context receiver first
        /// - `.object`: optional; `null` or `*C`/`*const C`/`?*C`/`?*const C`
        ///   engine class pointer; present selects the object-bound form
        /// - `.callable_options`: optional `Callable.fromClosure` options
        ///
        /// The handler parameters after the context must match the declared
        /// signal arguments (plus the appended source object) and return `void`.
        /// See docs/signals.md#connect.
        pub fn connectClosure(
            owner: anytype,
            allocator: std.mem.Allocator,
            closure_options: anytype,
            comptime connect_options: ConnectOptions,
        ) !Connection {
            validateClosureSpec(
                name,
                args,
                closure_options,
                connect_options.flags.append_source_object,
            );
            const callable = try makeClosureCallable(allocator, closure_options);
            return openConnection(
                resolveConnectOwner("Signal.connectClosure", name, owner),
                name,
                callable,
                connect_options,
            );
        }

        /// Creates and connects a member-method callable.
        ///
        /// `target` is a single-item instance pointer (`*T` or `*const T`), and
        /// `method` is a non-generic function whose first parameter is the target
        /// receiver. `callable_options` are the `Callable.fromClosure` options with
        /// `Ctx = Callable.MemberContext(@TypeOf(target))`.
        ///
        /// The method parameters after the receiver must match the declared signal
        /// arguments (plus the appended source object) and return `void`. See
        /// docs/signals.md#connect.
        pub fn connectMemberFunction(
            owner: anytype,
            allocator: std.mem.Allocator,
            target: anytype,
            comptime method: anytype,
            comptime callable_options: anytype,
            comptime connect_options: ConnectOptions,
        ) !Connection {
            validateMemberCallable(
                "connectMemberFunction",
                name,
                args,
                method,
                connect_options.flags.append_source_object,
            );
            const callable = try builtins.Callable.fromMemberMethod(
                allocator,
                target,
                method,
                callable_options,
            );
            return openConnection(
                resolveConnectOwner("Signal.connectMemberFunction", name, owner),
                name,
                callable,
                connect_options,
            );
        }

        /// Creates a member-method callable and binds the same borrowed engine
        /// `object` as its object target; `.is_valid=.object_scoped` is allowed
        /// here.
        ///
        /// `object` is `null` or `*C`/`*const C`/`?*C`/`?*const C` where `C` is an
        /// engine class inheriting `Object`. The remaining parameters are the same
        /// as `connectMemberFunction`. See docs/signals.md#connect.
        pub fn connectMemberFunctionWithObject(
            owner: anytype,
            allocator: std.mem.Allocator,
            target: anytype,
            comptime method: anytype,
            object: anytype,
            comptime callable_options: anytype,
            comptime connect_options: ConnectOptions,
        ) !Connection {
            validateMemberCallable(
                "connectMemberFunctionWithObject",
                name,
                args,
                method,
                connect_options.flags.append_source_object,
            );
            const callable = try builtins.Callable.fromMemberMethodWithObject(
                allocator,
                target,
                method,
                object,
                callable_options,
            );
            return openConnection(
                resolveConnectOwner("Signal.connectMemberFunctionWithObject", name, owner),
                name,
                callable,
                connect_options,
            );
        }
    };
}

/// Instance-bound handle for signal `sig` on `T` or an ancestor: the
/// descriptor's emit and connect forms with `owner` already bound. Create it
/// with `signal`; the handle owns nothing and needs no cleanup.
pub fn SignalInstance(comptime T: type, comptime sig: anytype) type {
    if (!reflect.isClassType(T)) @compileError("Expected an engine class or derived from engine class, found: " ++ @typeName(T));

    const SignalDecl = struct {
        fn F(comptime U: type) ?type {
            if (@TypeOf(sig) == type) {
                if (!marker_kind.is(sig, .signal)) {
                    return null;
                }
                return sig;
            }
            const signal_tag_name: [:0]const u8 = if (@TypeOf(sig) == @EnumLiteral())
                @tagName(sig)
            else
                sig;
            return lookup(U, signal_tag_name);
        }

        fn lookup(comptime U: type, comptime signal_tag_name: [:0]const u8) ?type {
            if (U == void) return null; // reached Object.Extends
            @setEvalBranchQuota(2000);
            if (@hasDecl(U, signal_tag_name)) {
                const Decl = @field(U, signal_tag_name);
                if (@TypeOf(Decl) == type or marker_kind.is(Decl, .signal)) {
                    return Decl;
                }
            }
            for (std.meta.declarations(U)) |decl| {
                const Decl = @field(U, decl);
                if (@TypeOf(Decl) != type) continue;
                if (!marker_kind.is(Decl, .signal)) continue;
                if (!std.mem.eql(u8, Decl.name, signal_tag_name)) continue;
                return Decl;
            }

            const Parent = reflect.extendsType(U) orelse return null;
            return lookup(Parent, signal_tag_name);
        }
    }.F;

    return struct {
        /// Borrowed mutable engine base of the bound instance, resolved at construction.
        owner: *reflect.EngineBaseType(T),

        pub const ConnectOptions = ObjectConnectOptions;

        const OriginalSignal = SignalDecl(T) orelse @compileError(std.fmt.comptimePrint(
            "No signal was found in type '{s}' or any of its parents, with the given query.",
            .{@typeName(T)},
        ));

        const Self = @This();

        pub inline fn emit(self: Self, values: anytype) enums.Error {
            return OriginalSignal.emit(self.owner, values);
        }

        pub inline fn connect(
            self: Self,
            callable: builtins.Callable,
            connect_options: ConnectOptions,
        ) !Connection {
            return OriginalSignal.connect(self.owner, callable, connect_options);
        }

        pub inline fn connectOwned(
            self: Self,
            callable: builtins.Callable,
            connect_options: ConnectOptions,
        ) !Connection {
            return OriginalSignal.connectOwned(self.owner, callable, connect_options);
        }

        pub inline fn connectClosure(
            self: Self,
            allocator: std.mem.Allocator,
            closure_options: anytype,
            comptime connect_options: ConnectOptions,
        ) !Connection {
            return OriginalSignal.connectClosure(self.owner, allocator, closure_options, connect_options);
        }

        pub inline fn connectMemberFunction(
            self: Self,
            allocator: std.mem.Allocator,
            target: anytype,
            comptime method: anytype,
            comptime callable_options: anytype,
            comptime connect_options: ConnectOptions,
        ) !Connection {
            return OriginalSignal.connectMemberFunction(
                self.owner,
                allocator,
                target,
                method,
                callable_options,
                connect_options,
            );
        }

        pub inline fn connectMemberFunctionWithObject(
            self: Self,
            allocator: std.mem.Allocator,
            target: anytype,
            comptime method: anytype,
            object: anytype,
            comptime callable_options: anytype,
            comptime connect_options: ConnectOptions,
        ) !Connection {
            return OriginalSignal.connectMemberFunctionWithObject(
                self.owner,
                allocator,
                target,
                method,
                object,
                callable_options,
                connect_options,
            );
        }
    };
}

/// Returns the instance-bound handle for signal `sig` on `owner`.
///
/// `sig` is a direct `Signal` type, an enum literal naming a declared signal, or
/// a signal name as `[:0]const u8`; the literal and raw-name forms match the
/// signal on `owner` or one of its ancestors at compile time.
///
/// `owner` must be a mutable `*T` engine or extension class instance. The handle
/// stores the owner's resolved mutable engine base and needs no cleanup; `owner`
/// must outlive it.
pub inline fn signal(
    owner: anytype,
    comptime sig: anytype,
) SignalInstance(reflect.UnwrappedType(@TypeOf(owner)), sig) {
    const Owner = reflect.UnwrappedType(@TypeOf(owner));
    if (@TypeOf(owner) != *Owner) {
        @compileError("Expected a mutable `*" ++ @typeName(Owner) ++ "` but found: " ++
            @typeName(@TypeOf(owner)));
    }
    return .{ .owner = reflect.engineBasePointer(Owner, owner) };
}

/// Wraps one engine connect into the owning erased `Connection`, releasing the
/// callable on failure. The single technical `persist` check warns here; a
/// reference handle stores only its released gate.
fn openConnection(
    owner: *classes.core.Object,
    comptime signal_name: [:0]const u8,
    owned_callable: builtins.Callable,
    connect_options: ObjectConnectOptions,
) !Connection {
    if (connect_options.flags.persist and !isPersistable(owner, owned_callable)) {
        std.log.warn(
            "Signal '{s}': persist requires a standard Node method callable with a Node emitter and target; " ++
                "the connection will not survive PackedScene serialization",
            .{signal_name},
        );
    }
    const result = owner.connect(engineName(signal_name), owned_callable, connect_options);
    if (result != .ok) {
        var failed = owned_callable;
        failed.deinit();
        return error.ConnectionFailed;
    }
    const owner_id = owner.getInstanceId();
    const metadata: Connection.Metadata = .{
        .signal_name = engineName(signal_name),
        .owner_id = owner_id,
        .callable = owned_callable,
    };
    if (connect_options.flags.reference_counted) {
        return .{ .reference = .{ .metadata = metadata } };
    }
    return .{ .plain = .{ .metadata = metadata } };
}

/// Whether `PackedScene` can serialize the connection: a standard object-method
/// callable between two Nodes. Feeds the `persist` warning in `openConnection`.
fn isPersistable(owner: *classes.core.Object, callable: builtins.Callable) bool {
    if (!callable.isStandard()) return false;
    const target = callable.getObject() orelse return false;
    const node = builtins.StringName.fromComptimeLatin1("Node");
    return owner.isClass(node) and target.isClass(node);
}

fn validateArgs(comptime signal_name: [:0]const u8, comptime signal_args: anytype) void {
    if (signal_name.len == 0) @compileError("Signal name must not be empty");

    if (!reflect.isTuple(@TypeOf(signal_args))) @compileError(std.fmt.comptimePrint(
        "Signal '{s}' expects a tuple of .{{ \"name\", Type }} pairs, e.g. .{{ .{{ \"health\", i32 }} }}; found: {s}",
        .{ signal_name, @typeName(@TypeOf(signal_args)) },
    ));
    inline for (signal_args, 0..) |pair, index| {
        const PairT = @TypeOf(pair);
        if (!reflect.isTuple(PairT) or pair.len != 2) {
            @compileError(std.fmt.comptimePrint(
                "Signal '{s}' argument {d} must be a .{{ \"name\", Type }} pair; found: {s}",
                .{ signal_name, index, @typeName(PairT) },
            ));
        }
        if (@typeInfo(PairT).@"struct".field_types[1] != type) @compileError(std.fmt.comptimePrint(
            "Signal '{s}' argument {d} must end with a type, e.g. .{{ \"health\", i32 }}",
            .{ signal_name, index },
        ));
        const arg_name: [:0]const u8 = pair[0];
        if (arg_name.len == 0) @compileError(std.fmt.comptimePrint(
            "Signal '{s}' argument {d} name must not be empty",
            .{ signal_name, index },
        ));
    }
}

/// The static engine `StringName` for a comptime signal name: one generated
/// cache entry per unique comptime string, never destroyed by the handle.
fn engineName(comptime signal_name: [:0]const u8) builtins.StringName {
    return builtins.StringName.fromComptimeLatin1(signal_name);
}

/// Resolves the connect owner through the same rule as emit, naming the operation
/// and signal in its diagnostics.
fn resolveConnectOwner(
    comptime operation: []const u8,
    comptime signal_name: [:0]const u8,
    owner: anytype,
) *classes.core.Object {
    const OwnerT = OwnerType(operation, signal_name, @TypeOf(owner));
    return ownerObject(operation, signal_name, OwnerT, owner);
}

/// Validates one closure connect spec against the declared signal arguments.
fn validateClosureSpec(
    comptime signal_name: [:0]const u8,
    comptime signal_args: anytype,
    spec: anytype,
    comptime append_source: bool,
) void {
    comptime {
        const label = std.fmt.comptimePrint("Signal '{s}' connectClosure", .{signal_name});
        validateSpecShape(label, @TypeOf(spec));
        rejectSpecAllocator(label, @TypeOf(spec));
        rejectUnknownSpecFields(
            label,
            @TypeOf(spec),
            closure_spec_keys,
            ".context, .handler, .object, and .callable_options",
        );
        requireSpecField(label, @TypeOf(spec), "context", closure_spec_requirements);
        requireSpecField(label, @TypeOf(spec), "handler", closure_spec_requirements);
        validateSignalCallable(
            label,
            "handler",
            signal_args,
            @TypeOf(spec.handler),
            append_source,
        );
    }
}

/// Validates one member method against the declared signal arguments.
fn validateMemberCallable(
    comptime operation: []const u8,
    comptime signal_name: [:0]const u8,
    comptime signal_args: anytype,
    comptime method: anytype,
    comptime append_source: bool,
) void {
    comptime {
        const label = std.fmt.comptimePrint("Signal '{s}' {s}", .{ signal_name, operation });
        validateSignalCallable(label, "method", signal_args, @TypeOf(method), append_source);
    }
}

/// The required shape of the closure connect spec: a plain struct literal.
fn validateSpecShape(comptime label: []const u8, comptime Spec: type) void {
    const accepted = switch (@typeInfo(Spec)) {
        .@"struct" => |info| !info.is_tuple,
        else => false,
    };
    if (!accepted) @compileError(label ++ " spec must be an anonymous struct literal, e.g. " ++
        ".{ .context = ..., .handler = ... }; found: " ++ @typeName(Spec));
}

/// Rejects `.allocator` in the closure connect spec: the allocator is positional.
fn rejectSpecAllocator(comptime label: []const u8, comptime Spec: type) void {
    if (@hasField(Spec, "allocator")) @compileError(std.fmt.comptimePrint(
        "{s} spec takes no '.allocator' field; pass the allocator as the second argument; supported fields are .context, .handler, .object, and .callable_options.",
        .{label},
    ));
}

fn rejectUnknownSpecFields(
    comptime label: []const u8,
    comptime Spec: type,
    comptime allowed: std.StaticStringMap(void),
    comptime supported: []const u8,
) void {
    for (@typeInfo(Spec).@"struct".field_names) |key| {
        if (!allowed.has(key)) @compileError(std.fmt.comptimePrint(
            "{s} spec has unknown field '.{s}'; supported fields are {s}.",
            .{ label, key, supported },
        ));
    }
}

fn requireSpecField(
    comptime label: []const u8,
    comptime Spec: type,
    comptime field_name: []const u8,
    comptime requirements: []const u8,
) void {
    if (@hasField(Spec, field_name)) return;
    @compileError(std.fmt.comptimePrint(
        "{s} spec is missing required field '.{s}'; {s}",
        .{ label, field_name, requirements },
    ));
}

/// Compile-checks one handler or member method signature against the signal arguments.
fn validateSignalCallable(
    comptime label: []const u8,
    comptime subject: []const u8,
    comptime signal_args: anytype,
    comptime Fn: type,
    comptime append_source: bool,
) void {
    const fn_info = switch (@typeInfo(Fn)) {
        .@"fn" => |info| info,
        // The callable constructor reports a non-function shape with its own
        // receiver/context diagnostic.
        else => return,
    };
    if (fn_info.is_generic or fn_info.attrs.varargs) return;
    // A missing receiver slot is the constructor's receiver/context diagnostic.
    if (fn_info.param_types.len < 1) return;

    const argument_count = fn_info.param_types.len - 1;
    const expected_arguments = signal_args.len + @intFromBool(append_source);
    if (argument_count != expected_arguments) {
        if (comptime append_source) @compileError(std.fmt.comptimePrint(
            "{s} {s} with append_source_object expects {d} argument(s) ({d} signal argument(s) plus the appended source object), found {d}.",
            .{ label, subject, expected_arguments, signal_args.len, argument_count },
        ));
        @compileError(std.fmt.comptimePrint(
            "{s} {s} expects {d} signal argument(s), found {d}.",
            .{ label, subject, signal_args.len, argument_count },
        ));
    }
    inline for (signal_args, 0..) |pair, index| {
        const Param = fn_info.param_types[index + 1] orelse @compileError(std.fmt.comptimePrint(
            "{s} {s} argument '{s}' has no concrete type.",
            .{ label, subject, pair[0] },
        ));
        if (Param != pair[1]) @compileError(std.fmt.comptimePrint(
            "{s} {s} argument '{s}' must be '{s}'; found: '{s}'.",
            .{ label, subject, pair[0], @typeName(pair[1]), @typeName(Param) },
        ));
    }
    if (comptime append_source) {
        const Source = fn_info.param_types[signal_args.len + 1] orelse @compileError(std.fmt.comptimePrint(
            "{s} {s} appended source object argument has no concrete type.",
            .{ label, subject },
        ));
        if (Source != ?*classes.core.Object) @compileError(std.fmt.comptimePrint(
            "{s} {s} appended source object argument must be '?*{s}'; found: '{s}'.",
            .{ label, subject, @typeName(classes.core.Object), @typeName(Source) },
        ));
    }
    const Return = fn_info.return_type orelse void;
    if (Return != void) @compileError(std.fmt.comptimePrint(
        "{s} {s} must return 'void'; signal results are ignored; found: '{s}'.",
        .{ label, subject, @typeName(Return) },
    ));
}

fn makeClosureCallable(allocator: std.mem.Allocator, spec: anytype) !builtins.Callable {
    const options = if (comptime @hasField(@TypeOf(spec), "callable_options"))
        spec.callable_options
    else
        .{};
    if (comptime @hasField(@TypeOf(spec), "object")) {
        return builtins.Callable.fromClosureWithObject(
            allocator,
            spec.context,
            spec.handler,
            spec.object,
            options,
        );
    }
    return builtins.Callable.fromClosure(allocator, spec.context, spec.handler, options);
}

/// The class an operation owner pointer points at.
fn OwnerType(
    comptime operation: []const u8,
    comptime signal_name: [:0]const u8,
    comptime P: type,
) type {
    const info = @typeInfo(P);
    if (info != .pointer or info.pointer.size != .one) {
        @compileError(std.fmt.comptimePrint(
            "{s} on signal '{s}' expects a class instance pointer (for example `self`), found: {s}",
            .{ operation, signal_name, @typeName(P) },
        ));
    }
    return info.pointer.child;
}

/// The engine object an operation owner belongs to, through the Base marker
/// chain. Emit and connect change engine object state, so the owner must be a
/// mutable `*T`; a read-only `*const T` view is rejected at compile time.
fn ownerObject(
    comptime operation: []const u8,
    comptime signal_name: [:0]const u8,
    comptime T: type,
    owner: anytype,
) *classes.core.Object {
    if (comptime !reflect.isClassType(T)) {
        @compileError(std.fmt.comptimePrint(
            "{s} on signal '{s}' expects an engine class or extension class instance, found: {s}",
            .{ operation, signal_name, @typeName(T) },
        ));
    }
    if (comptime @TypeOf(owner) != *T) {
        @compileError(std.fmt.comptimePrint(
            "{s} on signal '{s}' expects a mutable `*{s}` owner, found: {s}; a read-only owner cannot mutate engine state.",
            .{ operation, signal_name, @typeName(T), @typeName(@TypeOf(owner)) },
        ));
    }
    return @ptrCast(reflect.engineBasePointer(T, owner));
}

const closure_spec_requirements = "a closure connect spec needs .context and .handler.";

const closure_spec_keys = std.StaticStringMap(void).initComptime(.{
    .{ "context", {} },
    .{ "handler", {} },
    .{ "object", {} },
    .{ "callable_options", {} },
});

const std = @import("std");

const bindings = @import("bindings");
const interface = bindings.interface;

const marker_kind = @import("annotations/marker.zig");
const builtins = @import("builtins/builtins.zig");
const classes = @import("classes/classes.zig");
const ObjectConnectOptions = classes.core.Object.ConnectOptions;
const conversion = @import("conversion.zig");
const enums = @import("enums.zig");
const reflect = @import("reflect/reflect.zig");
const dispatcher = @import("dispatcher.zig");
