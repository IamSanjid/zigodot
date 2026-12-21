//! Hand-written bindings-layer tests.
//!
//! Imported from `bindings.zig`'s test block, so `zig build test-bindings`
//! exercises the bindings module with the generated bindings available.

const std = @import("std");

const interface = @import("interface.zig");
const lazy = @import("lazy.zig");
const StringName = @import("builtins/string_name.zig").StringName;

comptime {
    // Identical comptime constructor arguments must produce one type (and thus
    // one cache) even when the call sites are textually distinct.
    if (lazy.MethodBind("Node", "get_name", 12345, &.{}) != lazy.MethodBind("Node", "get_name", 12345, &.{})) {
        @compileError("MethodBind must memoize one type per bind identity");
    }
}

/// Parameter tuple of one interface procedure, exactly as `bindings.Dispatcher`
/// builds it for `dispatch`.
fn ProbeArgs(comptime proc: interface.ProcsTag) type {
    const ProcPtr = @field(interface.ProcsTypes, @tagName(proc));
    const fn_info = @typeInfo(@typeInfo(ProcPtr).pointer.child).@"fn";

    var param_types: [fn_info.param_types.len]type = undefined;
    for (fn_info.param_types, 0..) |param_type, index| {
        param_types[index] = param_type orelse
            @compileError("test dispatcher requires concrete parameter types for " ++ @tagName(proc));
    }
    return @Tuple(&param_types);
}

/// Return type of one interface procedure.
fn ProbeReturn(comptime proc: interface.ProcsTag) type {
    const ProcPtr = @field(interface.ProcsTypes, @tagName(proc));
    const fn_info = @typeInfo(@typeInfo(ProcPtr).pointer.child).@"fn";
    return fn_info.return_type orelse void;
}

const dummy_method_bind: *const anyopaque = @ptrFromInt(0x1000);
const dummy_singleton: *anyopaque = @ptrFromInt(0x2000);

fn dummyBuiltinMethod(
    p_base: interface.TypePtr,
    p_args: [*c]const interface.ConstTypePtr,
    r_return: interface.TypePtr,
    p_argument_count: i32,
) callconv(.c) void {
    _ = p_base;
    _ = p_args;
    _ = r_return;
    _ = p_argument_count;
}

fn dummyUtilityFunction(
    r_return: interface.TypePtr,
    p_args: [*c]const interface.ConstTypePtr,
    p_argument_count: i32,
) callconv(.c) void {
    _ = r_return;
    _ = p_args;
    _ = p_argument_count;
}

fn dummyConstructor(p_base: interface.UninitializedTypePtr, p_args: [*c]const interface.ConstTypePtr) callconv(.c) void {
    _ = p_base;
    _ = p_args;
}

fn dummyDestructor(p_base: interface.TypePtr) callconv(.c) void {
    _ = p_base;
}

fn dummyOperatorEvaluator(
    p_left: interface.ConstTypePtr,
    p_right: interface.ConstTypePtr,
    r_result: interface.TypePtr,
) callconv(.c) void {
    _ = p_left;
    _ = p_right;
    _ = r_result;
}

/// Dispatcher-shaped test double over the real interface argument tuples and
/// return types, so probe call shapes are pinned at compile time. No engine is
/// involved: every probe returns a dummy entry point.
const TestDispatcher = struct {
    probes: usize = 0,

    /// When set, `classdb_get_method_bind` succeeds only for this hash and
    /// returns null for every other one.
    method_bind_success_hash: ?i64 = null,

    /// Hashes passed to `classdb_get_method_bind`, in probe order.
    probed_hashes: [8]i64 = undefined,
    probed_hashes_len: usize = 0,

    pub fn dispatch(
        self: *TestDispatcher,
        comptime proc: interface.ProcsTag,
        args: ProbeArgs(proc),
    ) ProbeReturn(proc) {
        self.probes += 1;
        return switch (proc) {
            .string_name_new_with_latin1_chars => blk: {
                // Only the address of the probe name matters; fill it so the
                // value is defined when it is copied into the cache slot.
                const out: *StringName = @ptrCast(@alignCast(args[0].?));
                out.* = .{ ._opaque = @splat(0) };
                break :blk {};
            },
            .classdb_get_method_bind => blk: {
                const probed_hash: i64 = args[2];
                self.probed_hashes[self.probed_hashes_len] = probed_hash;
                self.probed_hashes_len += 1;
                const matched = if (self.method_bind_success_hash) |success_hash|
                    probed_hash == success_hash
                else
                    true;
                const found: interface.MethodBindPtr = if (matched) dummy_method_bind else null;
                break :blk found;
            },
            .variant_get_ptr_builtin_method => &dummyBuiltinMethod,
            .variant_get_ptr_utility_function => &dummyUtilityFunction,
            .variant_get_ptr_constructor => &dummyConstructor,
            .variant_get_ptr_destructor => &dummyDestructor,
            .variant_get_ptr_operator_evaluator => &dummyOperatorEvaluator,
            .global_get_singleton => dummy_singleton,
            else => @compileError("test dispatcher does not implement " ++ @tagName(proc)),
        };
    }
};

test "method bind is resolved lazily and cached" {
    var dispatcher: TestDispatcher = .{};
    const Bind = lazy.MethodBind("Node", "get_name", 12345, &.{});

    const probes_before = dispatcher.probes;
    const first = Bind.get(&dispatcher);
    try std.testing.expect(first == dummy_method_bind);
    // At least the method bind itself; the two probe names may already be
    // cached by the shared `StringName.fromComptimeLatin1` static.
    try std.testing.expect(dispatcher.probes > probes_before);

    const probes_settled = dispatcher.probes;
    const second = Bind.get(&dispatcher);
    try std.testing.expect(second == first);
    try std.testing.expectEqual(probes_settled, dispatcher.probes); // fast path does not probe
}

test "identical bind metadata shares one cache type" {
    const A = lazy.MethodBind("Node", "get_name", 12345, &.{});
    const B = lazy.MethodBind("Node", "get_name", 12345, &.{});
    try std.testing.expect(A == B);
    try std.testing.expectEqualStrings("Node", A.class);
    try std.testing.expectEqualStrings("get_name", A.method);
    try std.testing.expectEqual(@as(i64, 12345), A.hash);
    try std.testing.expectEqual(@as(usize, 0), A.compat.len);
}

test "method bind falls back to compat hashes in order" {
    var dispatcher: TestDispatcher = .{ .method_bind_success_hash = 41 };
    const Bind = lazy.MethodBind("CompatNode", "compat_method", 17, &.{ 41, 42 });

    const probes_before = dispatcher.probes;
    const first = Bind.get(&dispatcher);
    try std.testing.expect(first == dummy_method_bind);
    try std.testing.expect(dispatcher.probes > probes_before);

    // The primary hash is probed first, then compat hashes in declaration
    // order, stopping at the first non-null result.
    try std.testing.expectEqual(@as(usize, 2), dispatcher.probed_hashes_len);
    try std.testing.expectEqual(@as(i64, 17), dispatcher.probed_hashes[0]);
    try std.testing.expectEqual(@as(i64, 41), dispatcher.probed_hashes[1]);

    const probes_settled = dispatcher.probes;
    const second = Bind.get(&dispatcher);
    try std.testing.expect(second == first);
    try std.testing.expectEqual(probes_settled, dispatcher.probes);
    try std.testing.expectEqual(@as(usize, 2), dispatcher.probed_hashes_len);
}

test "builtin method is resolved lazily and cached" {
    var dispatcher: TestDispatcher = .{};
    const Method = lazy.BuiltinMethod(.aabb, "abs", 1576868580, &.{});

    const probes_before = dispatcher.probes;
    const first = Method.get(&dispatcher);
    try std.testing.expect(first == &dummyBuiltinMethod);
    try std.testing.expect(dispatcher.probes > probes_before);

    const probes_settled = dispatcher.probes;
    const second = Method.get(&dispatcher);
    try std.testing.expect(second == first);
    try std.testing.expectEqual(probes_settled, dispatcher.probes);
}

test "utility function is resolved lazily and cached" {
    var dispatcher: TestDispatcher = .{};
    const Function = lazy.UtilityFunction("abs", 933234221, &.{});

    const probes_before = dispatcher.probes;
    const first = Function.get(&dispatcher);
    try std.testing.expect(first == &dummyUtilityFunction);
    try std.testing.expect(dispatcher.probes > probes_before);

    const probes_settled = dispatcher.probes;
    const second = Function.get(&dispatcher);
    try std.testing.expect(second == first);
    try std.testing.expectEqual(probes_settled, dispatcher.probes);
}

test "constructor is resolved lazily and cached" {
    var dispatcher: TestDispatcher = .{};
    const Make = lazy.Constructor(.vector3, 1);

    const probes_before = dispatcher.probes;
    const first = Make.get(&dispatcher);
    try std.testing.expect(first == &dummyConstructor);
    try std.testing.expectEqual(probes_before + 1, dispatcher.probes);

    const probes_settled = dispatcher.probes;
    const second = Make.get(&dispatcher);
    try std.testing.expect(second == first);
    try std.testing.expectEqual(probes_settled, dispatcher.probes);
}

test "destructor is resolved lazily and cached" {
    var dispatcher: TestDispatcher = .{};
    const Destroy = lazy.Destructor(.dictionary);

    const probes_before = dispatcher.probes;
    const first = Destroy.get(&dispatcher);
    try std.testing.expect(first == &dummyDestructor);
    try std.testing.expectEqual(probes_before + 1, dispatcher.probes);

    const probes_settled = dispatcher.probes;
    const second = Destroy.get(&dispatcher);
    try std.testing.expect(second == first);
    try std.testing.expectEqual(probes_settled, dispatcher.probes);
}

test "operator is resolved lazily and cached" {
    var dispatcher: TestDispatcher = .{};
    const Add = lazy.Operator(.vector2, .add, .vector2);

    const probes_before = dispatcher.probes;
    const first = Add.get(&dispatcher);
    try std.testing.expect(first == &dummyOperatorEvaluator);
    try std.testing.expectEqual(probes_before + 1, dispatcher.probes);

    const probes_settled = dispatcher.probes;
    const second = Add.get(&dispatcher);
    try std.testing.expect(second == first);
    try std.testing.expectEqual(probes_settled, dispatcher.probes);
}

test "singleton is resolved lazily and cached" {
    const FakeSingleton = extern struct { marker: u64 };

    var dispatcher: TestDispatcher = .{};
    const Getter = lazy.Singleton(FakeSingleton, "FakeSingleton");
    const expected: *FakeSingleton = @ptrCast(@alignCast(dummy_singleton));

    const probes_before = dispatcher.probes;
    const first = Getter.get(&dispatcher);
    try std.testing.expect(first == expected);
    try std.testing.expect(dispatcher.probes > probes_before);

    const probes_settled = dispatcher.probes;
    const second = Getter.get(&dispatcher);
    try std.testing.expect(second == first);
    try std.testing.expectEqual(probes_settled, dispatcher.probes);
}
