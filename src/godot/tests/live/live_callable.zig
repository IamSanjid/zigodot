//! Fixture `Node` for live closure- and member-callable coverage, plus typed
//! `Signal.connect` forms and generated engine-class signal connections. Heap
//! callables borrow fixture fields and must be released before the node.

/// Node whose methods build closure callables over node-owned state.
pub const LiveCallable = struct {
    pub const Extends = godot.classes.core.Node;
    pub const GodotClassName = "LiveCallable";

    base: godot.annotations.Base(Extends) = .{},

    calls: i32 = 0,
    cleanup_count: i32 = 0,
    member_cleanup_count: i32 = 0,
    validity: bool = true,

    // Per-connect-form counters: deliveries, plus cleanup counts.
    connected_calls: i32 = 0,
    owned_calls: i32 = 0,
    owned_failure_cleanup_count: i32 = 0,
    closure_signal_calls: i32 = 0,
    object_signal_calls: i32 = 0,
    member_signal_calls: i32 = 0,
    member_object_signal_calls: i32 = 0,
    engine_closure_calls: i32 = 0,
    engine_member_calls: i32 = 0,
    engine_child_calls: i32 = 0,
    engine_child_member_calls: i32 = 0,
    one_shot_calls: i32 = 0,
    reference_signal_calls: i32 = 0,
    append_source_calls: i32 = 0,
    reference_one_shot_calls: i32 = 0,
    reference_one_shot_cleanup_count: i32 = 0,
    reference_one_shot_fungible_calls: i32 = 0,
    reference_one_shot_fungible_cleanup_count: i32 = 0,
    persist_calls: i32 = 0,
    persist_custom_calls: i32 = 0,
    persist_cleanup_count: i32 = 0,
    typed_persist_calls: i32 = 0,
    typed_persist_member_calls: i32 = 0,

    pub const Pinged = godot.annotations.Signal("pinged", .{
        .{ "value", i32 },
    });

    pub const RegMethods = godot.annotations.Methods(.{
        godot.annotations.Method(.makeValueCallable, .{ .arg_names = .{"factor"}, .result = .take }),
        godot.annotations.Method(.makeSignalCallable, .{ .result = .take }),
        godot.annotations.Method(.makeCleanupCallable, .{ .result = .take }),
        godot.annotations.Method(.makeEqualCallable, .{ .arg_names = .{"tag"}, .result = .take }),
        godot.annotations.Method(.makeObjectCallable, .{ .result = .take }),
        godot.annotations.Method(.makeValidityCallable, .{ .result = .take }),
        godot.annotations.Method(.makeMemberAddCallable, .{ .result = .take }),
        godot.annotations.Method(.makeMemberCleanupCallable, .{ .result = .take }),
        godot.annotations.Method(.makeMemberIdentityCallable, .{ .result = .take }),
        godot.annotations.Method(.makeMemberObjectCallable, .{ .result = .take }),
        godot.annotations.Method(.makeMemberValidityCallable, .{ .result = .take }),
        godot.annotations.Method(.hasCallableUserdata, .{ .arg_names = .{"callback"}, .result = .take }),
        godot.annotations.Method(.setValidity, .{ .arg_names = .{"value"}, .result = .take }),
        godot.annotations.Method(.callCount, .{ .result = .take }),
        godot.annotations.Method(.cleanupCount, .{ .result = .take }),
        godot.annotations.Method(.memberCleanupCount, .{ .result = .take }),
        godot.annotations.Method(.runConnectCallable, .{ .result = .take }),
        godot.annotations.Method(.runConnectOwned, .{ .result = .take }),
        godot.annotations.Method(.runConnectOwnedFailure, .{ .result = .take }),
        godot.annotations.Method(.runConnectClosure, .{ .result = .take }),
        godot.annotations.Method(.runConnectClosureObject, .{ .result = .take }),
        godot.annotations.Method(.runConnectMember, .{ .result = .take }),
        godot.annotations.Method(.runConnectMemberObject, .{ .result = .take }),
        godot.annotations.Method(.runConnectOneShot, .{ .result = .take }),
        godot.annotations.Method(.runConnectReferenceCounted, .{ .result = .take }),
        godot.annotations.Method(.runConnectAppendSource, .{ .result = .take }),
        godot.annotations.Method(.runConnectReferenceOneShot, .{ .result = .take }),
        godot.annotations.Method(.runConnectReferenceOneShotFungible, .{ .result = .take }),
        godot.annotations.Method(.runConnectPersist, .{ .result = .take }),
        godot.annotations.Method(.runConnectPersistCustom, .{ .result = .take }),
        godot.annotations.Method(.runConnectTypedPersist, .{ .result = .take }),
        godot.annotations.Method(.addPersistCalls, .{ .arg_names = .{"value"} }),
        godot.annotations.Method(.runEngineSignalClosure, .{ .result = .take }),
        godot.annotations.Method(.runEngineSignalMember, .{ .result = .take }),
        godot.annotations.Method(.runEngineSignalTypedEmit, .{ .result = .take }),
        godot.annotations.Method(.runEngineSignalChildEntered, .{ .result = .take }),
        godot.annotations.Method(.runEngineSignalChildEnteredTypedEmit, .{ .result = .take }),
        godot.annotations.Method(.runOwnerDeathConnect, .{ .result = .take }),
    });

    pub const signal = godot.signal;

    pub fn makeValueCallable(self: *@This(), factor: i32) godot.builtins.Callable {
        return godot.builtins.Callable.fromClosure(
            godot.engine_allocator,
            FactorCounter{ .calls = &self.calls, .factor = factor },
            onValue,
            .{ .result = .take, .name = "LiveCallable.value" },
        ) catch unreachable;
    }

    pub fn makeSignalCallable(self: *@This()) godot.builtins.Callable {
        return godot.builtins.Callable.fromClosure(
            godot.engine_allocator,
            SignalCounter{ .calls = &self.calls },
            onSignal,
            .{ .name = "LiveCallable.signal" },
        ) catch unreachable;
    }

    pub fn makeCleanupCallable(self: *@This()) godot.builtins.Callable {
        return godot.builtins.Callable.fromClosure(
            godot.engine_allocator,
            CleanupCounter{ .cleanup_count = &self.cleanup_count },
            onCleanup,
            .{ .cleanup = runCleanup, .name = "LiveCallable.cleanup" },
        ) catch unreachable;
    }

    pub fn makeEqualCallable(self: *@This(), tag: i32) godot.builtins.Callable {
        _ = self;
        return godot.builtins.Callable.fromClosure(
            godot.engine_allocator,
            IdentityTag{ .tag = tag },
            onIdentity,
            .{ .hash = tagHash, .equal = tagEqual, .name = "LiveCallable.identity" },
        ) catch unreachable;
    }

    pub fn makeObjectCallable(self: *@This()) godot.builtins.Callable {
        return godot.builtins.Callable.fromClosureWithObject(
            godot.engine_allocator,
            ObjectCounter{ .calls = &self.calls },
            onObject,
            self.base.get(),
            .{ .is_valid = .object_scoped, .name = "LiveCallable.object" },
        ) catch unreachable;
    }

    pub fn makeValidityCallable(self: *@This()) godot.builtins.Callable {
        return godot.builtins.Callable.fromClosure(
            godot.engine_allocator,
            ValidityCounter{ .valid = &self.validity },
            onValidity,
            .{ .is_valid = validHook, .name = "LiveCallable.validity" },
        ) catch unreachable;
    }

    /// Member-method callable: the method mutates this instance.
    fn memberAdd(self: *@This(), value: i32) i32 {
        self.calls += value;
        return self.calls;
    }

    pub fn makeMemberAddCallable(self: *@This()) godot.builtins.Callable {
        return godot.builtins.Callable.fromMemberMethod(
            godot.engine_allocator,
            self,
            memberAdd,
            .{ .result = .take, .name = "LiveCallable.member_add" },
        ) catch unreachable;
    }

    pub fn makeMemberCleanupCallable(self: *@This()) godot.builtins.Callable {
        return godot.builtins.Callable.fromMemberMethod(
            godot.engine_allocator,
            self,
            memberAdd,
            .{
                .result = .take,
                .cleanup = memberCleanup,
                .name = "LiveCallable.member_cleanup",
            },
        ) catch unreachable;
    }

    pub fn makeMemberIdentityCallable(self: *@This()) godot.builtins.Callable {
        return godot.builtins.Callable.fromMemberMethod(
            godot.engine_allocator,
            self,
            memberAdd,
            .{
                .result = .take,
                .hash = memberHash,
                .equal = memberEqual,
                .name = "LiveCallable.member_identity",
            },
        ) catch unreachable;
    }

    pub fn makeMemberObjectCallable(self: *@This()) godot.builtins.Callable {
        return godot.builtins.Callable.fromMemberMethodWithObject(
            godot.engine_allocator,
            self,
            memberAdd,
            self.base.get(),
            .{
                .result = .take,
                .is_valid = .object_scoped,
                .name = "LiveCallable.member_object",
            },
        ) catch unreachable;
    }

    pub fn makeMemberValidityCallable(self: *@This()) godot.builtins.Callable {
        return godot.builtins.Callable.fromMemberMethod(
            godot.engine_allocator,
            self,
            memberAdd,
            .{
                .result = .take,
                .is_valid = memberValidity,
                .name = "LiveCallable.member_validity",
            },
        ) catch unreachable;
    }

    /// Whether the engine resolves this callable's userdata for the extension
    /// token; a wrong token or a standard engine callable returns null.
    pub fn hasCallableUserdata(self: *@This(), callback: godot.builtins.Callable) bool {
        _ = self;
        const found = godot.dispatch(.callable_custom_get_userdata, .{
            @as(godot.bindings.interface.ConstTypePtr, @ptrCast(&callback)),
            godot.dispatcher.default().library,
        });
        const wrong = godot.dispatch(.callable_custom_get_userdata, .{
            @as(godot.bindings.interface.ConstTypePtr, @ptrCast(&callback)),
            null,
        });
        return found != null and wrong == null;
    }

    pub fn setValidity(self: *@This(), value: bool) bool {
        self.validity = value;
        return value;
    }

    pub fn callCount(self: *@This()) i32 {
        return self.calls;
    }

    pub fn cleanupCount(self: *@This()) i32 {
        return self.cleanup_count;
    }

    pub fn memberCleanupCount(self: *@This()) i32 {
        return self.member_cleanup_count;
    }

    /// Object-less member connect target: mutates the fixture field.
    fn onMemberSignalAdd(self: *@This(), value: i32) void {
        self.member_signal_calls += value;
    }

    /// Object-bound member connect target: mutates the fixture field.
    fn onMemberObjectSignalAdd(self: *@This(), value: i32) void {
        self.member_object_signal_calls += value;
    }

    /// Typed-persist member connect target: mutates the fixture field.
    fn onTypedPersistMemberAdd(self: *@This(), value: i32) void {
        self.typed_persist_member_calls += value;
    }

    /// Engine-signal member target: `Node.Renamed` has no arguments.
    fn onEngineRenamedMember(self: *@This()) void {
        self.engine_member_calls += 1;
    }

    /// Engine-signal member target for the argument-bearing
    /// `Node.ChildEnteredTree`: the method takes the generated `?*Node`.
    fn onEngineChildEnteredMember(self: *@This(), node: ?*godot.classes.core.Node) void {
        _ = node;
        self.engine_child_member_calls += 1;
    }

    /// Opaque connect: the original is released after connect; `disconnect` stops
    /// delivery and `deinit` releases the connection-owned reference.
    pub fn runConnectCallable(self: *@This()) i32 {
        self.connected_calls = 0;
        var callable = godot.builtins.Callable.fromClosure(
            godot.engine_allocator,
            SignalCounter{ .calls = &self.connected_calls },
            onSignal,
            .{ .name = "LiveCallable.connected" },
        ) catch return -1;
        var connection = Pinged.connect(self, callable, .{}) catch {
            callable.deinit();
            return -2;
        };
        callable.deinit();

        _ = Pinged.emit(self, .{5});
        const connected = self.connected_calls;
        connection.disconnect();
        _ = Pinged.emit(self, .{7});
        const after_disconnect = self.connected_calls;
        connection.deinit();
        return connected * 100 + (after_disconnect - connected);
    }

    /// Owned connect: `connectOwned` consumes the callable; `Connection.deinit`
    /// releases it, and a missed release would fail the engine leak check.
    pub fn runConnectOwned(self: *@This()) i32 {
        self.owned_calls = 0;
        const callable = godot.builtins.Callable.fromClosure(
            godot.engine_allocator,
            SignalCounter{ .calls = &self.owned_calls },
            onSignal,
            .{ .name = "LiveCallable.owned" },
        ) catch return -1;
        var connection = Pinged.connectOwned(self, callable, .{}) catch return -2;

        _ = Pinged.emit(self, .{8});
        const connected = self.owned_calls;
        connection.deinit();
        _ = Pinged.emit(self, .{4});
        return connected * 100 + (self.owned_calls - connected);
    }

    /// Owned-connect failure: the engine rejects a missing signal, so
    /// `connectOwned` releases the transferred callable exactly once.
    pub fn runConnectOwnedFailure(self: *@This()) bool {
        self.owned_failure_cleanup_count = 0;
        const callable = godot.builtins.Callable.fromClosure(
            godot.engine_allocator,
            CleanupCounter{ .cleanup_count = &self.owned_failure_cleanup_count },
            onCleanup,
            .{ .cleanup = runCleanup, .name = "LiveCallable.owned_failure" },
        ) catch return false;
        const result = MissingSignal.connectOwned(self, callable, .{});
        const connection = result catch |err| {
            return err == error.ConnectionFailed and self.owned_failure_cleanup_count == 1;
        };
        var rejected = connection;
        rejected.deinit();
        return false;
    }

    /// Object-less closure connect: the fixture boxed its own context, so there
    /// is no caller-owned callable to release.
    pub fn runConnectClosure(self: *@This()) i32 {
        self.closure_signal_calls = 0;
        var connection = self.signal(.Pinged).connectClosure(godot.engine_allocator, .{
            .context = SignalCounter{ .calls = &self.closure_signal_calls },
            .handler = onSignal,
            .callable_options = .{ .name = "LiveCallable.closure_connect" },
        }, .{}) catch return -1;

        _ = self.signal(.Pinged).emit(.{3});
        const connected = self.closure_signal_calls;
        connection.deinit();
        _ = self.signal(.Pinged).emit(.{9});
        return connected * 100 + (self.closure_signal_calls - connected);
    }

    /// Object-bound closure connect: `.object` selects the object-bound
    /// constructor and `.object_scoped` makes validity follow the node.
    pub fn runConnectClosureObject(self: *@This()) i32 {
        self.object_signal_calls = 0;
        var connection = self.signal(.pinged).connectClosure(godot.engine_allocator, .{
            .context = ObjectCounter{ .calls = &self.object_signal_calls },
            .handler = onObject,
            .object = self.base.get(),
            .callable_options = .{ .is_valid = .object_scoped, .name = "LiveCallable.closure_object_connect" },
        }, .{}) catch return -1;

        _ = self.signal("pinged").emit(.{4});
        const connected = self.object_signal_calls;
        connection.deinit();
        _ = self.signal("pinged").emit(.{9});
        return connected * 100 + (self.object_signal_calls - connected);
    }

    /// Object-less member connect: the method mutates the fixture target.
    pub fn runConnectMember(self: *@This()) i32 {
        self.member_signal_calls = 0;
        var connection = self.signal(Pinged).connectMemberFunction(
            godot.engine_allocator,
            self,
            onMemberSignalAdd,
            .{ .name = "LiveCallable.member_connect" },
            .{},
        ) catch return -1;

        _ = Pinged.emit(self, .{6});
        const connected = self.member_signal_calls;
        connection.deinit();
        _ = Pinged.emit(self, .{9});
        return connected * 100 + (self.member_signal_calls - connected);
    }

    /// Object-bound member connect: the object-bound form with `.object_scoped`
    /// validity following the node.
    pub fn runConnectMemberObject(self: *@This()) i32 {
        self.member_object_signal_calls = 0;
        var connection = Pinged.connectMemberFunctionWithObject(
            self,
            godot.engine_allocator,
            self,
            onMemberObjectSignalAdd,
            self.base.get(),
            .{ .is_valid = .object_scoped, .name = "LiveCallable.member_object_connect" },
            .{},
        ) catch return -1;

        _ = Pinged.emit(self, .{7});
        const connected = self.member_object_signal_calls;
        connection.deinit();
        _ = Pinged.emit(self, .{9});
        return connected * 100 + (self.member_object_signal_calls - connected);
    }

    /// One-shot plain connection: the engine drops it on the first emission, so
    /// the later deinit finds nothing connected and only releases the callable.
    pub fn runConnectOneShot(self: *@This()) bool {
        self.one_shot_calls = 0;
        var connection = Pinged.connectClosure(self, godot.engine_allocator, .{
            .context = SignalCounter{ .calls = &self.one_shot_calls },
            .handler = onSignal,
            .callable_options = .{ .name = "LiveCallable.one_shot" },
        }, .{ .flags = .{ .one_shot = true } }) catch return false;

        _ = Pinged.emit(self, .{3});
        _ = Pinged.emit(self, .{4});
        const delivered = self.one_shot_calls;
        const connected = connection.isConnected();
        connection.deinit();
        _ = Pinged.emit(self, .{5});
        return !connected and delivered == 3 and self.one_shot_calls == delivered;
    }

    /// Runtime opaque flags: two reference-counted connects of one callable share
    /// one slot; each handle releases one unit, so delivery lasts until the last.
    pub fn runConnectReferenceCounted(self: *@This()) bool {
        self.reference_signal_calls = 0;
        var callable = godot.builtins.Callable.fromClosure(
            godot.engine_allocator,
            SignalCounter{ .calls = &self.reference_signal_calls },
            onSignal,
            .{ .name = "LiveCallable.reference_counted" },
        ) catch return false;

        const options = godot.classes.core.Object.ConnectOptions{
            .flags = .{ .reference_counted = true },
        };
        var first = Pinged.connect(self, callable, options) catch {
            callable.deinit();
            return false;
        };
        var second = Pinged.connect(self, callable, options) catch {
            first.deinit();
            callable.deinit();
            return false;
        };
        callable.deinit();

        const both_reference = switch (first) {
            .reference => true,
            else => false,
        } and switch (second) {
            .reference => true,
            else => false,
        };
        const initially_connected = first.isConnected() and second.isConnected();

        _ = Pinged.emit(self, .{1});
        const after_emit = self.reference_signal_calls;

        first.disconnect();
        const first_released = first.reference.released;
        _ = Pinged.emit(self, .{2});
        const after_first_disconnect = self.reference_signal_calls;
        const first_still_released = first.reference.released;
        // The engine still reports the callable connected through the second
        // handle's unit after this handle released its own.
        const shared_connected = first.isConnected();

        first.deinit();
        _ = Pinged.emit(self, .{3});
        const after_first_deinit = self.reference_signal_calls;

        second.disconnect();
        const second_released = second.reference.released;
        _ = Pinged.emit(self, .{4});
        const after_second_disconnect = self.reference_signal_calls;
        const disconnected = !second.isConnected();
        second.deinit();
        const second_still_released = second.reference.released;

        return both_reference and initially_connected and shared_connected and disconnected and
            first_released and first_still_released and second_released and second_still_released and
            after_emit == 1 and
            after_first_disconnect == 3 and
            after_first_deinit == 6 and
            after_second_disconnect == 6;
    }

    /// append_source_object appends the emitting object after the signal
    /// arguments; the typed handler takes the extra trailing engine Object.
    pub fn runConnectAppendSource(self: *@This()) bool {
        self.append_source_calls = 0;
        var matched = false;
        var connection = Pinged.connectClosure(self, godot.engine_allocator, .{
            .context = AppendSourceCounter{
                .calls = &self.append_source_calls,
                .expected = @intFromPtr(self.base.get()),
                .matched = &matched,
            },
            .handler = onAppendSource,
            .callable_options = .{ .name = "LiveCallable.append_source" },
        }, .{ .flags = .{ .append_source_object = true } }) catch return false;

        _ = Pinged.emit(self, .{2});
        const delivered = self.append_source_calls;
        connection.deinit();
        _ = Pinged.emit(self, .{3});
        return delivered == 1 and matched and self.append_source_calls == delivered;
    }

    /// Reference-counted one-shot: a pending unit is canceled by disconnect before
    /// any emission, and after one emission the engine consumes the unit while
    /// the later deinit only releases the callable.
    pub fn runConnectReferenceOneShot(self: *@This()) bool {
        self.reference_one_shot_calls = 0;
        self.reference_one_shot_cleanup_count = 0;

        // Pending unit: connect, deinit before emitting, then emit and verify
        // the canceled connection delivers nothing.
        var canceled_callable = godot.builtins.Callable.fromClosure(
            godot.engine_allocator,
            ReferenceOneShotCounter{
                .calls = &self.reference_one_shot_calls,
                .cleanup_count = &self.reference_one_shot_cleanup_count,
            },
            onReferenceOneShot,
            .{ .cleanup = referenceOneShotCleanup, .name = "LiveCallable.reference_one_shot_canceled" },
        ) catch return false;
        var canceled = Pinged.connect(self, canceled_callable, .{
            .flags = .{ .reference_counted = true, .one_shot = true },
        }) catch {
            canceled_callable.deinit();
            return false;
        };
        canceled_callable.deinit();
        const canceled_pending = canceled.isConnected();
        canceled.disconnect();
        const canceled_disconnected = !canceled.isConnected();
        canceled.deinit();
        _ = Pinged.emit(self, .{4});
        const canceled_delivery = self.reference_one_shot_calls;

        // Consumed unit: the engine drops it on the first emission, so the later
        // deinit finds no slot and only releases the callable.
        var callable = godot.builtins.Callable.fromClosure(
            godot.engine_allocator,
            ReferenceOneShotCounter{
                .calls = &self.reference_one_shot_calls,
                .cleanup_count = &self.reference_one_shot_cleanup_count,
            },
            onReferenceOneShot,
            .{ .cleanup = referenceOneShotCleanup, .name = "LiveCallable.reference_one_shot" },
        ) catch return false;
        var connection = Pinged.connect(self, callable, .{
            .flags = .{ .reference_counted = true, .one_shot = true },
        }) catch {
            callable.deinit();
            return false;
        };
        callable.deinit();

        const is_reference = switch (connection) {
            .plain => false,
            .reference => true,
        };
        const initially_connected = connection.isConnected();

        _ = Pinged.emit(self, .{1});
        const delivered = self.reference_one_shot_calls;
        const consumed = !connection.isConnected();
        _ = Pinged.emit(self, .{2});
        const after_second = self.reference_one_shot_calls;
        connection.deinit();
        _ = Pinged.emit(self, .{3});
        return is_reference and initially_connected and consumed and
            canceled_pending and canceled_disconnected and canceled_delivery == 0 and
            delivered == 1 and after_second == 1 and
            self.reference_one_shot_calls == 1 and
            self.reference_one_shot_cleanup_count == 2;
    }

    /// Reference one-shot units are fungible: two opaque connects of one
    /// callable share the one-shot slot, one emission consumes one unit, and
    /// one handle's disconnect releases the surviving unit.
    pub fn runConnectReferenceOneShotFungible(self: *@This()) bool {
        self.reference_one_shot_fungible_calls = 0;
        self.reference_one_shot_fungible_cleanup_count = 0;

        var callable = godot.builtins.Callable.fromClosure(
            godot.engine_allocator,
            ReferenceOneShotCounter{
                .calls = &self.reference_one_shot_fungible_calls,
                .cleanup_count = &self.reference_one_shot_fungible_cleanup_count,
            },
            onReferenceOneShot,
            .{ .cleanup = referenceOneShotCleanup, .name = "LiveCallable.reference_one_shot_fungible" },
        ) catch return false;
        const options = godot.classes.core.Object.ConnectOptions{
            .flags = .{ .reference_counted = true, .one_shot = true },
        };
        var first = Pinged.connect(self, callable, options) catch {
            callable.deinit();
            return false;
        };
        var second = Pinged.connect(self, callable, options) catch {
            first.deinit();
            callable.deinit();
            return false;
        };
        callable.deinit();

        const both_reference = switch (first) {
            .reference => true,
            .plain => false,
        } and switch (second) {
            .reference => true,
            .plain => false,
        };
        _ = Pinged.emit(self, .{2});
        const delivered = self.reference_one_shot_fungible_calls;
        // The one-shot emission consumed one unit; the shared slot survives.
        const unit_survives = first.isConnected() and second.isConnected();

        first.disconnect();
        const first_released = first.reference.released;
        const slot_gone = !second.isConnected();
        _ = Pinged.emit(self, .{3});
        const stopped = self.reference_one_shot_fungible_calls == delivered;

        second.disconnect();
        const second_released = second.reference.released;
        first.deinit();
        second.deinit();
        return both_reference and delivered == 2 and unit_survives and
            first_released and slot_gone and stopped and second_released and
            self.reference_one_shot_fungible_cleanup_count == 1;
    }

    /// Persist target: delivery calls this registered extension method, a real
    /// Node→Node object-method callable.
    pub fn addPersistCalls(self: *@This(), value: i32) void {
        self.persist_calls += value;
    }

    /// Persist success: a standard Node method callable is serializable, so the
    /// borrowed form connects, delivers, and releases only its own reference.
    pub fn runConnectPersist(self: *@This()) i32 {
        self.persist_calls = 0;
        var callable = godot.builtins.Callable.initObjectMethod(
            @ptrCast(self.base.get()),
            godot.builtins.StringName.fromComptimeLatin1("add_persist_calls"),
        );
        var connection = Pinged.connect(self, callable, .{
            .flags = .{ .persist = true },
        }) catch {
            callable.deinit();
            return -1;
        };
        callable.deinit();

        _ = Pinged.emit(self, .{5});
        const delivered = self.persist_calls;
        connection.deinit();
        _ = Pinged.emit(self, .{7});
        return delivered * 100 + (self.persist_calls - delivered);
    }

    /// Persist warns, never rejects: a custom callable still connects and delivers
    /// through both opaque forms, each releasing exactly the reference it owns.
    pub fn runConnectPersistCustom(self: *@This()) bool {
        const options = godot.classes.core.Object.ConnectOptions{ .flags = .{ .persist = true } };
        const signal_name = godot.builtins.StringName.fromComptimeLatin1("pinged");

        self.persist_custom_calls = 0;
        self.persist_cleanup_count = 0;
        var borrowed = makePersistCallable(self) catch return false;
        var borrowed_connection = Pinged.connect(self, borrowed, options) catch {
            borrowed.deinit();
            return false;
        };
        const borrowed_connected = self.base.get().isConnected(signal_name, borrowed);
        _ = Pinged.emit(self, .{3});
        const borrowed_delivered = self.persist_custom_calls == 3;
        borrowed_connection.deinit();
        const borrowed_disconnected = !self.base.get().isConnected(signal_name, borrowed);
        const retained_released = self.persist_cleanup_count == 0;
        borrowed.deinit();
        const borrowed_released = self.persist_cleanup_count == 1;

        self.persist_custom_calls = 0;
        self.persist_cleanup_count = 0;
        const owned = makePersistCallable(self) catch return false;
        var owned_connection = Pinged.connectOwned(self, owned, options) catch return false;
        _ = Pinged.emit(self, .{5});
        const owned_delivered = self.persist_custom_calls == 5;
        owned_connection.deinit();
        const owned_released = self.persist_cleanup_count == 1;

        return borrowed_connected and borrowed_delivered and borrowed_disconnected and
            retained_released and borrowed_released and owned_delivered and owned_released;
    }

    /// Typed persist: accepted, while the handle variant still follows the
    /// remaining flags; both forms deliver and stop after `deinit`.
    pub fn runConnectTypedPersist(self: *@This()) bool {
        self.typed_persist_calls = 0;
        var plain = Pinged.connectClosure(self, godot.engine_allocator, .{
            .context = SignalCounter{ .calls = &self.typed_persist_calls },
            .handler = onSignal,
            .callable_options = .{ .name = "LiveCallable.typed_persist" },
        }, .{ .flags = .{ .persist = true } }) catch return false;
        const plain_handle = switch (plain) {
            .plain => true,
            .reference => false,
        };
        _ = Pinged.emit(self, .{2});
        const plain_delivered = self.typed_persist_calls;
        plain.deinit();
        _ = Pinged.emit(self, .{3});
        const plain_stopped = self.typed_persist_calls == plain_delivered;

        self.typed_persist_member_calls = 0;
        var reference = Pinged.connectMemberFunction(
            self,
            godot.engine_allocator,
            self,
            onTypedPersistMemberAdd,
            .{ .name = "LiveCallable.typed_persist_member" },
            .{ .flags = .{ .persist = true, .reference_counted = true } },
        ) catch return false;
        const reference_handle = switch (reference) {
            .reference => true,
            .plain => false,
        };
        _ = Pinged.emit(self, .{5});
        const member_delivered = self.typed_persist_member_calls;
        reference.deinit();
        _ = Pinged.emit(self, .{7});
        const member_stopped = self.typed_persist_member_calls == member_delivered;

        return plain_handle and reference_handle and
            plain_delivered == 2 and plain_stopped and
            member_delivered == 5 and member_stopped;
    }

    /// Engine-class closure connect: `Node.Renamed` emits from `setName`;
    /// `disconnect` stops delivery and `deinit` releases the connection.
    pub fn runEngineSignalClosure(self: *@This()) bool {
        self.engine_closure_calls = 0;
        var connection = godot.classes.core.Node.Renamed.connectClosure(self, godot.engine_allocator, .{
            .context = EngineSignalCounter{ .calls = &self.engine_closure_calls },
            .handler = onEngineRenamed,
            .callable_options = .{ .name = "LiveCallable.engine_renamed_closure" },
        }, .{}) catch return false;

        self.base.get().setName(godot.builtins.StringName.fromComptimeLatin1("engine_renamed_closure"));
        const delivered = self.engine_closure_calls;
        connection.disconnect();
        self.base.get().setName(godot.builtins.StringName.fromComptimeLatin1("engine_renamed_closure_after"));
        const after_disconnect = self.engine_closure_calls;
        connection.deinit();
        return delivered == 1 and after_disconnect == delivered;
    }

    /// Engine-class member connect: a member-method callable on the fixture is
    /// connected to `Node.Renamed`; `deinit` disconnects and releases it.
    pub fn runEngineSignalMember(self: *@This()) bool {
        self.engine_member_calls = 0;
        var connection = godot.classes.core.Node.Renamed.connectMemberFunction(
            self,
            godot.engine_allocator,
            self,
            onEngineRenamedMember,
            .{ .name = "LiveCallable.engine_renamed_member" },
            .{},
        ) catch return false;

        self.base.get().setName(godot.builtins.StringName.fromComptimeLatin1("engine_renamed_member"));
        const delivered = self.engine_member_calls;
        connection.deinit();
        self.base.get().setName(godot.builtins.StringName.fromComptimeLatin1("engine_renamed_member_after"));
        return delivered == 1 and self.engine_member_calls == delivered;
    }

    /// Typed emit on an engine signal: a closure and a member connect to
    /// `Node.Renamed`, and typed emit delivers to both until release.
    pub fn runEngineSignalTypedEmit(self: *@This()) bool {
        self.engine_closure_calls = 0;
        self.engine_member_calls = 0;
        var closure = godot.classes.core.Node.Renamed.connectClosure(self, godot.engine_allocator, .{
            .context = EngineSignalCounter{ .calls = &self.engine_closure_calls },
            .handler = onEngineRenamed,
            .callable_options = .{ .name = "LiveCallable.engine_renamed_typed_closure" },
        }, .{}) catch return false;
        var member = godot.classes.core.Node.Renamed.connectMemberFunction(
            self,
            godot.engine_allocator,
            self,
            onEngineRenamedMember,
            .{ .name = "LiveCallable.engine_renamed_typed_member" },
            .{},
        ) catch {
            closure.deinit();
            return false;
        };

        _ = godot.classes.core.Node.Renamed.emit(self, .{});
        const closure_delivered = self.engine_closure_calls;
        const member_delivered = self.engine_member_calls;
        closure.deinit();
        member.deinit();
        _ = godot.classes.core.Node.Renamed.emit(self, .{});
        return closure_delivered == 1 and member_delivered == 1 and
            self.engine_closure_calls == closure_delivered and
            self.engine_member_calls == member_delivered;
    }

    /// Argument-bearing engine signal: `Node.ChildEnteredTree` hands the added
    /// child to the typed closure and member forms, which stop after disconnect.
    pub fn runEngineSignalChildEntered(self: *@This()) bool {
        self.engine_child_calls = 0;
        self.engine_child_member_calls = 0;
        var matched = false;
        var child = godot.classes.core.Node.construct();
        const child_ptr = child.get() orelse return false;

        var closure = godot.classes.core.Node.ChildEnteredTree.connectClosure(self, godot.engine_allocator, .{
            .context = ChildEnteredCounter{
                .calls = &self.engine_child_calls,
                .expected = child_ptr,
                .matched = &matched,
            },
            .handler = onEngineChildEntered,
            .callable_options = .{ .name = "LiveCallable.engine_child_entered" },
        }, .{}) catch {
            child.deinit();
            return false;
        };
        var member = godot.classes.core.Node.ChildEnteredTree.connectMemberFunction(
            self,
            godot.engine_allocator,
            self,
            onEngineChildEnteredMember,
            .{ .name = "LiveCallable.engine_child_entered_member" },
            .{},
        ) catch {
            closure.deinit();
            child.deinit();
            return false;
        };

        self.base.get().addChild(child_ptr, .{});
        const closure_delivered = self.engine_child_calls;
        const member_delivered = self.engine_child_member_calls;
        self.base.get().removeChild(child_ptr);

        closure.disconnect();
        member.disconnect();
        self.base.get().addChild(child_ptr, .{});
        self.base.get().removeChild(child_ptr);
        const closure_after = self.engine_child_calls;
        const member_after = self.engine_child_member_calls;
        closure.deinit();
        member.deinit();
        child.deinit();

        return closure_delivered == 1 and member_delivered == 1 and
            closure_after == closure_delivered and member_after == member_delivered and
            matched;
    }

    /// Typed emit on `Node.ChildEnteredTree`: the emitted child reaches the
    /// closure by identity; the released connection stops delivery.
    pub fn runEngineSignalChildEnteredTypedEmit(self: *@This()) bool {
        self.engine_child_calls = 0;
        var matched = false;
        var child = godot.classes.core.Node.construct();
        const child_ptr = child.get() orelse return false;

        var connection = godot.classes.core.Node.ChildEnteredTree.connectClosure(self, godot.engine_allocator, .{
            .context = ChildEnteredCounter{
                .calls = &self.engine_child_calls,
                .expected = child_ptr,
                .matched = &matched,
            },
            .handler = onEngineChildEntered,
            .callable_options = .{ .name = "LiveCallable.engine_child_entered_typed_emit" },
        }, .{}) catch {
            child.deinit();
            return false;
        };

        _ = godot.classes.core.Node.ChildEnteredTree.emit(self, .{child_ptr});
        const delivered = self.engine_child_calls;
        const identity = matched;
        connection.deinit();
        _ = godot.classes.core.Node.ChildEnteredTree.emit(self, .{child_ptr});
        const after = self.engine_child_calls;
        child.deinit();
        return delivered == 1 and identity and after == delivered;
    }

    /// Owner death: `deinit` after the owner is freed skips the engine disconnect
    /// and still releases the callable.
    pub fn runOwnerDeathConnect(self: *@This()) i32 {
        _ = self;
        owner_death_calls = 0;
        owner_death_cleanup_count = 0;

        const owner = instantiateLiveCallable() orelse return -1;
        var connection = Pinged.connectClosure(owner, godot.engine_allocator, .{
            .context = OwnerDeathContext{},
            .handler = onOwnerDeathSignal,
            .callable_options = .{ .cleanup = ownerDeathCleanup, .name = "LiveCallable.owner_death" },
        }, .{}) catch {
            destroyLiveCallable(owner);
            return -2;
        };

        _ = Pinged.emit(owner, .{1});
        const delivered = owner_death_calls;
        destroyLiveCallable(owner);
        connection.deinit();
        return delivered * 100 + owner_death_cleanup_count;
    }
};

/// Signal name the fixture never registers: owned connect must fail at the engine
/// boundary rather than create a connection.
const MissingSignal = godot.annotations.Signal("live_callable_missing_signal", .{});

const FactorCounter = struct {
    calls: *i32,
    factor: i32,
};

fn onValue(ctx: *FactorCounter, value: i32) i32 {
    ctx.calls.* += 1;
    return value * ctx.factor;
}

const SignalCounter = struct {
    calls: *i32,
};

fn onSignal(ctx: *SignalCounter, value: i32) void {
    ctx.calls.* += value;
}

const CleanupCounter = struct {
    cleanup_count: *i32,
};

fn onCleanup(_: *CleanupCounter) void {}

fn runCleanup(ctx: *CleanupCounter) void {
    ctx.cleanup_count.* += 1;
}

const IdentityTag = struct {
    tag: i32,
};

fn onIdentity(_: *IdentityTag) void {}

fn tagHash(ctx: *const IdentityTag) u32 {
    return @intCast(ctx.tag);
}

fn tagEqual(a: *const IdentityTag, b: *const IdentityTag) bool {
    return a.tag == b.tag;
}

const ObjectCounter = struct {
    calls: *i32,
};

fn onObject(ctx: *ObjectCounter, value: i32) void {
    ctx.calls.* += value;
}

const EngineSignalCounter = struct {
    calls: *i32,
};

fn onEngineRenamed(ctx: *EngineSignalCounter) void {
    ctx.calls.* += 1;
}

const ChildEnteredCounter = struct {
    calls: *i32,
    expected: *godot.classes.core.Node,
    matched: *bool,
};

fn onEngineChildEntered(ctx: *ChildEnteredCounter, node: ?*godot.classes.core.Node) void {
    ctx.calls.* += 1;
    ctx.matched.* = node == ctx.expected;
}

const AppendSourceCounter = struct {
    calls: *i32,
    /// Engine object address; the appended source is compared by identity.
    expected: usize,
    matched: *bool,
};

fn onAppendSource(ctx: *AppendSourceCounter, value: i32, source: ?*godot.classes.core.Object) void {
    ctx.calls.* += 1;
    ctx.matched.* = if (source) |object| @intFromPtr(object) == ctx.expected else false;
    _ = value;
}

const ReferenceOneShotCounter = struct {
    calls: *i32,
    cleanup_count: *i32,
};

fn onReferenceOneShot(ctx: *ReferenceOneShotCounter, value: i32) void {
    ctx.calls.* += value;
}

fn referenceOneShotCleanup(ctx: *ReferenceOneShotCounter) void {
    ctx.cleanup_count.* += 1;
}

const PersistCounter = struct {
    calls: *i32,
    cleanup_count: *i32,
};

fn onPersistSignal(ctx: *PersistCounter, value: i32) void {
    ctx.calls.* += value;
}

fn persistCleanup(ctx: *PersistCounter) void {
    ctx.cleanup_count.* += 1;
}

/// Custom callable that cannot satisfy `persist`: the connect still succeeds and
/// warns, while the cleanup hook counts the last reference release.
fn makePersistCallable(self: *LiveCallable) !godot.builtins.Callable {
    return godot.builtins.Callable.fromClosure(
        godot.engine_allocator,
        PersistCounter{
            .calls = &self.persist_custom_calls,
            .cleanup_count = &self.persist_cleanup_count,
        },
        onPersistSignal,
        .{ .cleanup = persistCleanup, .name = "LiveCallable.persist" },
    );
}

const ValidityCounter = struct {
    valid: *bool,
};

fn onValidity(_: *ValidityCounter) void {}

fn validHook(ctx: *const ValidityCounter) bool {
    return ctx.valid.*;
}

fn memberCleanup(ctx: *godot.builtins.Callable.MemberContext(*LiveCallable)) void {
    ctx.instance.member_cleanup_count += 1;
}

fn memberHash(ctx: *const godot.builtins.Callable.MemberContext(*LiveCallable)) u32 {
    return @truncate(@intFromPtr(ctx.instance));
}

fn memberEqual(
    a: *const godot.builtins.Callable.MemberContext(*LiveCallable),
    b: *const godot.builtins.Callable.MemberContext(*LiveCallable),
) bool {
    return a.instance == b.instance;
}

fn memberValidity(ctx: *const godot.builtins.Callable.MemberContext(*LiveCallable)) bool {
    return ctx.instance.validity;
}

/// Owner-death closure context: global counters keep the cleanup hook valid
/// after the connected owner (not the running fixture) is freed.
var owner_death_calls: i32 = 0;
var owner_death_cleanup_count: i32 = 0;

const OwnerDeathContext = struct {};

fn onOwnerDeathSignal(_: *OwnerDeathContext, value: i32) void {
    owner_death_calls += value;
}

fn ownerDeathCleanup(_: *OwnerDeathContext) void {
    owner_death_cleanup_count += 1;
}

/// Creates a second `LiveCallable` instance through ClassDB, owned by this
/// fixture; the owner-death test destroys it explicitly.
fn instantiateLiveCallable() ?*LiveCallable {
    var value = godot.singletons.ClassDB.get().instantiate(
        godot.builtins.StringName.fromComptimeLatin1("LiveCallable"),
    );
    defer value.deinit();
    return value.as(*LiveCallable);
}

/// Destroys an engine object created for the owner-death test.
fn destroyLiveCallable(instance: *LiveCallable) void {
    godot.dispatcher.dispatch(.object_destroy, .{
        @as(godot.bindings.interface.ObjectPtr, @ptrCast(instance.base.get())),
    });
}

const godot = @import("godot");
