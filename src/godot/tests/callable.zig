//! Closure and member-method callable coverage: compile-only analysis plus
//! engine-free runtime tests for the pre-allocation `.object_scoped` rejection.

const Ping = struct {
    count: u32 = 0,
};

fn onPing(self: *Ping, health: i32, source: ?*godot.classes.core.Node) void {
    self.count += 1;
    _ = health;
    _ = source;
}

fn onCount(self: *const Ping) godot.annotations.MethodResult(i32) {
    return .{ .take = @intCast(self.count) };
}

fn onLabel(self: *Ping, text: godot.builtins.String, mode: godot.enums.Key) void {
    _ = self;
    _ = text;
    _ = mode;
}

fn onTaken(self: *Ping, health: i32) i32 {
    _ = self;
    return health;
}

fn onBorrowed(self: *const Ping) i32 {
    return @intCast(self.count);
}

/// Raw object results only borrow; the implementation keeps it alive.
fn onNode(self: *const Ping) ?*godot.classes.core.Node {
    _ = self;
    return null;
}

/// The wrapper form decides transfer or copy per call.
fn onWrapped(self: *Ping) godot.annotations.MethodResult(godot.builtins.String) {
    _ = self;
    return .{ .take = godot.builtins.String.fromLatin1("wrapped") };
}

/// `Variant` crosses transparently in both directions.
fn onVariant(self: *Ping, value: godot.builtins.Variant) godot.builtins.Variant {
    _ = self;
    return value.clone();
}

/// A value converter (borrow-like scalar engine) is a call-scoped argument and a
/// transferable or readable result.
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

    fn fromEngine(millis: i32) Duration {
        return .{ .millis = millis };
    }
};

/// A call-scoped view converter over a managed engine builtin.
const ArrayView = struct {
    inner: godot.builtins.Array,

    pub const GodotConversion = godot.annotations.Conversion(.{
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

    pub fn deinit(self: *ArrayView) void {
        self.inner.deinit();
    }
};

fn onDuration(self: *Duration, duration: Duration) Duration {
    self.millis += duration.millis;
    return duration;
}

fn onArrayView(self: *Ping, values: ArrayView) godot.builtins.Array {
    _ = self;
    _ = values;
    return godot.builtins.Array.init();
}

fn onCleanup(self: *Ping) void {
    self.count = 0;
}

fn onHash(self: *const Ping) u32 {
    return @intCast(self.count);
}

fn onEqual(a: *const Ping, b: *const Ping) bool {
    return a.count == b.count;
}

fn onValidity(self: *const Ping) bool {
    return self.count != 0;
}

fn onCleanupDuration(self: *Duration) void {
    self.millis = 0;
}

fn onHashDuration(self: *const Duration) u32 {
    return @intCast(self.millis);
}

fn onEqualDuration(a: *const Duration, b: *const Duration) bool {
    return a.millis == b.millis;
}

/// Member-method target: callables invoke its methods with this instance.
const MemberTarget = struct {
    count: i32 = 0,
};

fn memberPing(self: *MemberTarget, value: i32, source: ?*godot.classes.core.Node) void {
    self.count += value;
    _ = source;
}

fn memberRead(self: *const MemberTarget) void {
    _ = self;
}

fn memberDouble(self: *MemberTarget) i32 {
    self.count *= 2;
    return self.count;
}

fn memberLabel(self: *MemberTarget, text: godot.builtins.String, mode: godot.enums.Key) void {
    _ = self;
    _ = text;
    _ = mode;
}

fn memberDuration(self: *MemberTarget, duration: Duration) Duration {
    self.count += duration.millis;
    return duration;
}

fn memberCountResult(self: *const MemberTarget) godot.annotations.MethodResult(i32) {
    return .{ .borrow = self.count };
}

fn memberCleanup(ctx: *godot.builtins.Callable.MemberContext(*MemberTarget)) void {
    ctx.instance.count = 0;
}

fn memberHash(ctx: *const godot.builtins.Callable.MemberContext(*MemberTarget)) u32 {
    return @intCast(ctx.instance.count);
}

fn memberEqual(
    a: *const godot.builtins.Callable.MemberContext(*MemberTarget),
    b: *const godot.builtins.Callable.MemberContext(*MemberTarget),
) bool {
    return a.instance.count == b.instance.count;
}

fn memberValidity(ctx: *const godot.builtins.Callable.MemberContext(*MemberTarget)) bool {
    return ctx.instance.count != 0;
}

/// Const target: the receiver and cleanup hooks only borrow it.
const ConstMemberTarget = struct {
    count: i32 = 0,
};

fn constMemberRead(self: *const ConstMemberTarget) void {
    _ = self;
}

fn constMemberCleanup(ctx: *godot.builtins.Callable.MemberContext(*const ConstMemberTarget)) void {
    _ = ctx;
}

var run_closures = false;
var run_member_callables = false;

fn analyzeClosures() void {
    const allocator = std.testing.allocator;

    var ping = godot.builtins.Callable.fromClosure(allocator, Ping{}, onPing, .{ .cleanup = onCleanup }) catch unreachable;
    ping.deinit();

    var named = godot.builtins.Callable.fromClosure(
        allocator,
        Ping{ .count = 2 },
        onPing,
        .{ .hash = onHash, .equal = onEqual, .name = "ping" },
    ) catch unreachable;
    named.deinit();

    // `.name` is UTF-8 source text: `to_string` builds the engine string with
    // `String.fromUtf8`, so non-ASCII names keep their code points.
    var utf8_name = godot.builtins.Callable.fromClosure(
        allocator,
        Ping{},
        onPing,
        .{ .name = "Ping café" },
    ) catch unreachable;
    utf8_name.deinit();

    // `.is_valid` absent or null leaves `is_valid_func` null (engine default:
    // always valid); a custom hook owns validity for every closure.
    var explicit_none = godot.builtins.Callable.fromClosure(allocator, Ping{}, onPing, .{ .is_valid = null }) catch unreachable;
    explicit_none.deinit();
    var custom_validation = godot.builtins.Callable.fromClosure(
        allocator,
        Ping{ .count = 1 },
        onPing,
        .{ .is_valid = onValidity },
    ) catch unreachable;
    custom_validation.deinit();

    // Engine object targets cross as borrowed pointers: typed or optional null
    // and every pointer constness. The `undefined` values are never executed.
    const node: ?*godot.classes.core.Node = null;
    var targeted = godot.builtins.Callable.fromClosureWithObject(
        allocator,
        Ping{},
        onPing,
        node,
        .{ .cleanup = onCleanup, .name = "targeted ping" },
    ) catch unreachable;
    targeted.deinit();
    // `.object_scoped` validity tracks the bound object's instance id.
    var object_scoped = godot.builtins.Callable.fromClosureWithObject(
        allocator,
        Ping{ .count = 1 },
        onPing,
        @as(*godot.classes.core.Node, undefined),
        .{ .is_valid = .object_scoped },
    ) catch unreachable;
    object_scoped.deinit();
    var null_target = godot.builtins.Callable.fromClosureWithObject(
        allocator,
        Ping{},
        onPing,
        null,
        .{},
    ) catch unreachable;
    null_target.deinit();
    var mutable_target = godot.builtins.Callable.fromClosureWithObject(
        allocator,
        Ping{},
        onPing,
        @as(*godot.classes.core.Node, undefined),
        .{},
    ) catch unreachable;
    mutable_target.deinit();
    var const_target = godot.builtins.Callable.fromClosureWithObject(
        allocator,
        Ping{},
        onPing,
        @as(*const godot.classes.core.Node, undefined),
        .{},
    ) catch unreachable;
    const_target.deinit();
    var optional_const_target = godot.builtins.Callable.fromClosureWithObject(
        allocator,
        Ping{},
        onPing,
        @as(?*const godot.classes.core.Node, undefined),
        .{},
    ) catch unreachable;
    optional_const_target.deinit();

    var count = godot.builtins.Callable.fromClosure(allocator, Ping{}, onCount, .{}) catch unreachable;
    count.deinit();
    var wrapped = godot.builtins.Callable.fromClosure(allocator, Ping{}, onWrapped, .{ .result = null }) catch unreachable;
    wrapped.deinit();

    var label = godot.builtins.Callable.fromClosure(allocator, Ping{}, onLabel, .{}) catch unreachable;
    label.deinit();

    var taken = godot.builtins.Callable.fromClosure(allocator, Ping{}, onTaken, .{ .result = .take }) catch unreachable;
    taken.deinit();
    var borrowed = godot.builtins.Callable.fromClosure(allocator, Ping{}, onBorrowed, .{ .result = .borrow }) catch unreachable;
    borrowed.deinit();
    var object = godot.builtins.Callable.fromClosure(allocator, Ping{}, onNode, .{ .result = .borrow }) catch unreachable;
    object.deinit();

    var variant = godot.builtins.Callable.fromClosure(allocator, Ping{}, onVariant, .{ .result = .take }) catch unreachable;
    variant.deinit();

    var duration = godot.builtins.Callable.fromClosure(
        allocator,
        Duration{ .millis = 1 },
        onDuration,
        .{ .result = .take, .hash = onHashDuration, .equal = onEqualDuration, .cleanup = onCleanupDuration },
    ) catch unreachable;
    duration.deinit();
    var view = godot.builtins.Callable.fromClosure(allocator, Ping{}, onArrayView, .{ .result = .take }) catch unreachable;
    view.deinit();
}

fn checkConversionModel() void {
    // The closure callable shares the call-scoped argument contract; only the
    // diagnostic names the surface.
    if (comptime !conversion.supportsCallScoped(Duration))
        @compileError("scalar-engine converters are call-scoped closure arguments");
    if (comptime !conversion.supportsCallScoped(ArrayView))
        @compileError("from_borrowed converters are call-scoped closure arguments");
    if (comptime conversion.supportsCallScoped(godot.ownership.Ref(godot.classes.core.Resource)))
        @compileError("owning converters without a view must not be closure arguments");
    call.checkCallArgument(ArrayView, "Callable handler argument 0", .callable);
    call.checkCallArgument(Duration, "Callable handler argument 0", .callable);
}

fn analyzeMemberCallables() void {
    const allocator = std.testing.allocator;

    var target = MemberTarget{};

    // Mutable target, empty options; the handler mutates the target.
    var plain = godot.builtins.Callable.fromMemberMethod(allocator, &target, memberPing, .{}) catch unreachable;
    plain.deinit();

    // A mutable target satisfies a `*const T` receiver.
    var receiver_const = godot.builtins.Callable.fromMemberMethod(allocator, &target, memberRead, .{}) catch unreachable;
    receiver_const.deinit();

    // A const target needs a const receiver and a const-borrowing cleanup hook.
    var const_target = ConstMemberTarget{};
    var readonly = godot.builtins.Callable.fromMemberMethod(
        allocator,
        @as(*const ConstMemberTarget, &const_target),
        constMemberRead,
        .{ .cleanup = constMemberCleanup, .name = "member read" },
    ) catch unreachable;
    readonly.deinit();

    // Option keys mirror closures.
    var named = godot.builtins.Callable.fromMemberMethod(
        allocator,
        &target,
        memberPing,
        .{ .name = "member ping" },
    ) catch unreachable;
    named.deinit();
    var identity = godot.builtins.Callable.fromMemberMethod(
        allocator,
        &target,
        memberPing,
        .{ .hash = memberHash, .equal = memberEqual, .name = "member identity" },
    ) catch unreachable;
    identity.deinit();
    var cleaned = godot.builtins.Callable.fromMemberMethod(
        allocator,
        &target,
        memberPing,
        .{ .cleanup = memberCleanup },
    ) catch unreachable;
    cleaned.deinit();
    var custom_valid = godot.builtins.Callable.fromMemberMethod(
        allocator,
        &target,
        memberPing,
        .{ .is_valid = memberValidity },
    ) catch unreachable;
    custom_valid.deinit();
    var explicit_none = godot.builtins.Callable.fromMemberMethod(
        allocator,
        &target,
        memberPing,
        .{ .is_valid = null },
    ) catch unreachable;
    explicit_none.deinit();

    // Method results use the shared policy: wrapper form by default, `.take` for
    // plain returns.
    var wrapper = godot.builtins.Callable.fromMemberMethod(allocator, &target, memberCountResult, .{}) catch unreachable;
    wrapper.deinit();
    var taken = godot.builtins.Callable.fromMemberMethod(
        allocator,
        &target,
        memberDouble,
        .{ .result = .take },
    ) catch unreachable;
    taken.deinit();

    // Remaining method parameters are call-scoped engine arguments.
    var label = godot.builtins.Callable.fromMemberMethod(allocator, &target, memberLabel, .{}) catch unreachable;
    label.deinit();
    var duration = godot.builtins.Callable.fromMemberMethod(
        allocator,
        &target,
        memberDuration,
        .{ .result = .take },
    ) catch unreachable;
    duration.deinit();

    // Object binding: `.object_scoped` validity and a null optional target.
    var object_scoped = godot.builtins.Callable.fromMemberMethodWithObject(
        allocator,
        &target,
        memberPing,
        @as(*godot.classes.core.Node, undefined),
        .{ .is_valid = .object_scoped, .name = "member object" },
    ) catch unreachable;
    object_scoped.deinit();
    var null_object = godot.builtins.Callable.fromMemberMethodWithObject(
        allocator,
        &target,
        memberPing,
        @as(?*godot.classes.core.Node, null),
        .{},
    ) catch unreachable;
    null_object.deinit();
}

comptime {
    checkConversionModel();
}

test "closure callables analyze against the conversion layer" {
    if (run_closures) analyzeClosures();
}

test "member callables analyze against the conversion layer" {
    if (run_member_callables) analyzeMemberCallables();
}

test "object-scoped validity requires a bound object" {
    // The object id is checked before the heap box is allocated.
    try std.testing.expectError(
        error.ObjectRequired,
        godot.builtins.Callable.fromClosureWithObject(
            std.testing.allocator,
            Ping{},
            onPing,
            null,
            .{ .is_valid = .object_scoped },
        ),
    );
}

test "object-scoped member validity requires a bound object" {
    var target = MemberTarget{};
    try std.testing.expectError(
        error.ObjectRequired,
        godot.builtins.Callable.fromMemberMethodWithObject(
            std.testing.allocator,
            &target,
            memberPing,
            null,
            .{ .is_valid = .object_scoped },
        ),
    );
}

const std = @import("std");

const godot = @import("../godot.zig");
const call = @import("../call.zig");
const conversion = @import("../conversion.zig");
