//! Direct `call.zig` adapter coverage: arity checks, argument decode failures, and
//! the `CallError` fields the engine Variant path depends on. The fake entries are
//! minimal declarations; no engine dispatch or registration runs here.

/// Instance stand-in for the fake entries; only the implementation observes it.
const Fixture = struct {
    value: i32 = 0,
};

/// Fake implementation mutating the receiver and returning its new value.
fn addValue(fixture: *Fixture, value: i32) i32 {
    fixture.value += value;
    return fixture.value;
}

/// Fake void implementation, observable through the receiver.
fn bumpValue(fixture: *Fixture) void {
    fixture.value += 1;
}

/// Instance entry with one decoded engine argument and a transferred result.
const OneArgument = struct {
    pub const Fn = fn (*Fixture, i32) i32;
    pub const Return = i32;
    pub const result_mode = .take;
    pub const is_static = false;
    pub const implementation = addValue;
};

/// Instance entry with no engine argument and a void result.
const NoArgument = struct {
    pub const Fn = fn (*Fixture) void;
    pub const Return = void;
    pub const result_mode = .none;
    pub const is_static = false;
    pub const implementation = bumpValue;
};

/// Converter release counter: `.cleanup` is the release hook the adapter must
/// run for an owned decode that a later argument failure abandoned.
var released_count: usize = 0;

/// Scalar-engine converter with a release hook; every decode owns one value.
const Cleaned = struct {
    value: i32,

    pub const GodotConversion = Conversion(.{
        .engine = i32,
        .from_engine = fromEngine,
        .cleanup = cleanup,
    });

    fn fromEngine(value: i32) Cleaned {
        return .{ .value = value };
    }

    fn cleanup(self: *Cleaned) void {
        _ = self;
        released_count += 1;
    }
};

/// Fake owned implementation; a later argument's decode failure must keep it
/// from running.
fn storeCleaned(fixture: *Fixture, cleaned: Cleaned, value: i32) void {
    fixture.value = cleaned.value + value;
}

/// Fake owned entry: a releasable converter before a scalar engine argument.
const CleanedArguments = struct {
    pub const Fn = fn (*Fixture, Cleaned, i32) void;
    pub const Return = void;
    pub const result_mode = .none;
    pub const is_static = false;
    pub const implementation = storeCleaned;
    pub const argument_ownership = call.ArgumentOwnership.owned;
};

/// Value converter for the call-surface contract: a borrow-like scalar engine
/// with no `.cleanup`, so it is a call-scoped borrowed argument.
const CallValue = struct {
    value: i32,

    pub const GodotConversion = Conversion(.{
        .engine = i32,
        .from_engine = fromEngine,
    });

    fn fromEngine(value: i32) CallValue {
        return .{ .value = value };
    }
};

/// Both call surfaces accept the same call-scoped borrowed declarations; only
/// the diagnostic wording differs. Rejected shapes are pinned by the
/// compile-error probes (`owned_method_argument`, `callable_owned_argument`,
/// `missing_from_borrowed`, `non_optional_object_argument`).
fn checkArgumentSurfaceContract() void {
    @setEvalBranchQuota(1_000_000);

    inline for (.{ call.ArgumentSurface.method, call.ArgumentSurface.callable }) |surface| {
        call.checkCallArgument(i32, "test direct call-scoped value", surface);
        call.checkCallArgument(builtins.String, "test managed builtin call-scoped value", surface);
        call.checkCallArgument(builtins.Variant, "test Variant call-scoped value", surface);
        call.checkCallArgument(?*godot.classes.core.Node, "test object pointer call-scoped value", surface);
        call.checkCallArgument(CallValue, "test value-converter call-scoped value", surface);
        call.checkCallArgument(collections.Array(i32), "test container call-scoped value", surface);
        call.checkCallArgument(
            collections.Dictionary(builtins.String, i32),
            "test dictionary call-scoped value",
            surface,
        );

        // The optional-object rule is shared: a validated call can pass null.
        call.checkEngineArgument(?*godot.classes.core.Node, "test optional object argument", surface);
        call.checkEngineArgument(?*godot.classes.core.RefCounted, "test optional RefCounted argument", surface);
    }
}

comptime {
    checkArgumentSurfaceContract();
}

fn intVariant(value: i32) builtins.Variant {
    return builtins.Variant.borrow(i32, value).get();
}

/// Engine-proc double for the owning return-slot test: records `variant_destroy`
/// calls without an engine; no other interface proc is invoked.
var destroy_count: usize = 0;
var destroy_pointer: ?*anyopaque = null;

fn fakeVariantDestroy(p_self: interface.VariantPtr) callconv(.c) void {
    destroy_count += 1;
    destroy_pointer = p_self;
}

fn fakeGetProcAddress(p_function_name: [*c]const u8) callconv(.c) interface.InterfaceFunctionPtr {
    _ = p_function_name;
    return @ptrCast(&fakeVariantDestroy);
}

test "prepareCall reports arity failures and resets the result slot" {
    // Fewer engine arguments than the entry declares.
    var result = intVariant(7);
    var error_info: interface.CallError = .{};
    try std.testing.expect(!call.variant.prepareCall(OneArgument, 1, 0, &result, &error_info));
    try std.testing.expectEqual(interface.CallErrorType.too_few_arguments, error_info.@"error");
    try std.testing.expectEqual(@as(i32, -1), error_info.argument);
    try std.testing.expectEqual(@as(i32, 1), error_info.expected);
    try std.testing.expectEqual(interface.VariantType.nil, result.tag);

    // More engine arguments than the entry declares.
    result = intVariant(7);
    error_info = .{};
    try std.testing.expect(!call.variant.prepareCall(OneArgument, 1, 2, &result, &error_info));
    try std.testing.expectEqual(interface.CallErrorType.too_many_arguments, error_info.@"error");
    try std.testing.expectEqual(@as(i32, -1), error_info.argument);
    try std.testing.expectEqual(@as(i32, 1), error_info.expected);
    try std.testing.expectEqual(interface.VariantType.nil, result.tag);

    // The exact count succeeds and still resets the result slot.
    result = intVariant(7);
    error_info = .{ .@"error" = .invalid_method, .argument = 3, .expected = 4 };
    try std.testing.expect(call.variant.prepareCall(OneArgument, 1, 1, &result, &error_info));
    try std.testing.expectEqual(interface.CallErrorType.ok, error_info.@"error");
    try std.testing.expectEqual(@as(i32, 0), error_info.argument);
    try std.testing.expectEqual(@as(i32, 0), error_info.expected);
    try std.testing.expectEqual(interface.VariantType.nil, result.tag);
}

test "prepareCall releases an owning return-slot payload once" {
    godot.dispatcher.initializeDefault(&fakeGetProcAddress, null, null) catch unreachable;

    // A String-tagged Variant owns engine storage: the reset releases it like
    // assignment and leaves a real nil. The arity-failure path does the same.
    var result: builtins.Variant = .{
        .tag = .string,
        .data = std.mem.zeroes(builtins.Variant.Data),
    };
    destroy_count = 0;
    destroy_pointer = null;
    var error_info: interface.CallError = .{};
    try std.testing.expect(call.variant.prepareCall(OneArgument, 1, 1, &result, &error_info));
    try std.testing.expectEqual(@as(usize, 1), destroy_count);
    try std.testing.expectEqual(@as(?*anyopaque, @ptrCast(&result)), destroy_pointer);
    try std.testing.expectEqual(interface.VariantType.nil, result.tag);

    result = .{ .tag = .string, .data = std.mem.zeroes(builtins.Variant.Data) };
    destroy_count = 0;
    try std.testing.expect(!call.variant.prepareCall(OneArgument, 1, 0, &result, &error_info));
    try std.testing.expectEqual(@as(usize, 1), destroy_count);
    try std.testing.expectEqual(interface.VariantType.nil, result.tag);

    // Nil and scalar slots own nothing: the reset stops at the tag check and
    // dispatches no engine call.
    destroy_count = 0;
    result = builtins.Variant.nil;
    try std.testing.expect(call.variant.prepareCall(OneArgument, 1, 1, &result, &error_info));
    try std.testing.expectEqual(@as(usize, 0), destroy_count);
    try std.testing.expectEqual(interface.VariantType.nil, result.tag);

    result = intVariant(7);
    try std.testing.expect(call.variant.prepareCall(OneArgument, 1, 1, &result, &error_info));
    try std.testing.expectEqual(@as(usize, 0), destroy_count);
    try std.testing.expectEqual(interface.VariantType.nil, result.tag);
}

test "invoke rejects an undecodable Variant argument" {
    var instance: Fixture = .{};
    var arguments: std.meta.ArgsTuple(OneArgument.Fn) = undefined;
    arguments[0] = &instance;
    // `nil` is not an `i32` Variant, so the decode fails on argument 0.
    var argument = builtins.Variant.nil;
    const args = [_]interface.ConstVariantPtr{&argument};
    var result = builtins.Variant.nil;
    var error_info: interface.CallError = .{};

    call.variant.invoke(OneArgument, 1, @ptrCast(&args), &arguments, &result, &error_info);

    try std.testing.expectEqual(interface.CallErrorType.invalid_argument, error_info.@"error");
    try std.testing.expectEqual(@as(i32, 0), error_info.argument);
    try std.testing.expectEqual(@as(i32, @intCast(@backingInt(interface.VariantType.int))), error_info.expected);
    try std.testing.expectEqual(@as(i32, 0), instance.value);
}

test "invoke rejects a null argument slot" {
    var instance: Fixture = .{};
    var arguments: std.meta.ArgsTuple(OneArgument.Fn) = undefined;
    arguments[0] = &instance;
    const args = [_]interface.ConstVariantPtr{null};
    var result = builtins.Variant.nil;
    var error_info: interface.CallError = .{};

    call.variant.invoke(OneArgument, 1, @ptrCast(&args), &arguments, &result, &error_info);

    try std.testing.expectEqual(interface.CallErrorType.invalid_argument, error_info.@"error");
    try std.testing.expectEqual(@as(i32, 0), error_info.argument);
    try std.testing.expectEqual(@as(i32, @intCast(@backingInt(interface.VariantType.int))), error_info.expected);
    try std.testing.expectEqual(@as(i32, 0), instance.value);
}

test "invoke runs the implementation on a successful call" {
    var instance: Fixture = .{};
    var arguments: std.meta.ArgsTuple(OneArgument.Fn) = undefined;
    arguments[0] = &instance;
    var argument = intVariant(40);
    const args = [_]interface.ConstVariantPtr{&argument};
    var result = builtins.Variant.nil;
    var error_info: interface.CallError = .{};
    try std.testing.expect(call.variant.prepareCall(OneArgument, 1, 1, &result, &error_info));

    call.variant.invoke(OneArgument, 1, @ptrCast(&args), &arguments, &result, &error_info);

    // The success path leaves the prepared `.ok` and encodes the result.
    try std.testing.expectEqual(interface.CallErrorType.ok, error_info.@"error");
    try std.testing.expectEqual(@as(i32, 40), instance.value);
    try std.testing.expectEqual(@as(i32, 40), result.as(i32).?);
}

test "invoke releases a decoded owned prefix when a later argument fails" {
    released_count = 0;
    var instance: Fixture = .{};
    var arguments: std.meta.ArgsTuple(CleanedArguments.Fn) = undefined;
    arguments[0] = &instance;
    var first = intVariant(5);
    var second = builtins.Variant.nil;
    const args = [_]interface.ConstVariantPtr{ &first, &second };
    var result = builtins.Variant.nil;
    var error_info: interface.CallError = .{};

    call.variant.invoke(CleanedArguments, 1, @ptrCast(&args), &arguments, &result, &error_info);

    // The converter decoded first and is released once; the scalar failure
    // reports its own argument index and the implementation never ran.
    try std.testing.expectEqual(interface.CallErrorType.invalid_argument, error_info.@"error");
    try std.testing.expectEqual(@as(i32, 1), error_info.argument);
    try std.testing.expectEqual(@as(i32, @intCast(@backingInt(interface.VariantType.int))), error_info.expected);
    try std.testing.expectEqual(@as(usize, 1), released_count);
    try std.testing.expectEqual(@as(i32, 0), instance.value);
}

test "invoke leaves owned arguments to a successful implementation" {
    released_count = 0;
    var instance: Fixture = .{};
    var arguments: std.meta.ArgsTuple(CleanedArguments.Fn) = undefined;
    arguments[0] = &instance;
    var first = intVariant(5);
    var second = intVariant(7);
    const args = [_]interface.ConstVariantPtr{ &first, &second };
    var result = builtins.Variant.nil;
    var error_info: interface.CallError = .{};

    call.variant.invoke(CleanedArguments, 1, @ptrCast(&args), &arguments, &result, &error_info);

    // The implementation takes the decoded values over; the adapter releases
    // nothing on the success path.
    try std.testing.expectEqual(interface.CallErrorType.ok, error_info.@"error");
    try std.testing.expectEqual(@as(i32, 12), instance.value);
    try std.testing.expectEqual(@as(usize, 0), released_count);
}

test "canReleaseValue classifies converter and direct release capability" {
    try std.testing.expect(conversion.canReleaseValue(Cleaned));
    try std.testing.expect(conversion.canReleaseValue(builtins.Variant));
    try std.testing.expect(conversion.canReleaseValue(builtins.String));
    try std.testing.expect(conversion.canReleaseValue(i32));
    try std.testing.expect(!conversion.canReleaseValue(?*godot.classes.core.RefCounted));
    try std.testing.expect(!conversion.canReleaseValue(*godot.classes.core.RefCounted));
}

test "makeCallback reports a null instance receiver" {
    // `NoArgument` is an instance entry, so a null receiver fails after the
    // arity check even with no engine arguments.
    var result = intVariant(7);
    var error_info: interface.CallError = .{};
    const call_func = call.variant.makeCallback(NoArgument);

    call_func.?(null, null, null, 0, &result, &error_info);

    try std.testing.expectEqual(interface.CallErrorType.instance_is_null, error_info.@"error");
    try std.testing.expectEqual(@as(i32, -1), error_info.argument);
    try std.testing.expectEqual(@as(i32, 0), error_info.expected);
    try std.testing.expectEqual(interface.VariantType.nil, result.tag);
}

test "makeCallback dispatches to a real instance" {
    var instance: Fixture = .{ .value = 2 };
    var argument = intVariant(40);
    const args = [_]interface.ConstVariantPtr{&argument};
    var result = builtins.Variant.nil;
    var error_info: interface.CallError = .{};
    const call_func = call.variant.makeCallback(OneArgument);

    call_func.?(null, &instance, @ptrCast(&args), 1, &result, &error_info);

    try std.testing.expectEqual(interface.CallErrorType.ok, error_info.@"error");
    try std.testing.expectEqual(@as(i32, 42), instance.value);
    try std.testing.expectEqual(@as(i32, 42), result.as(i32).?);
}

const std = @import("std");

const godot = @import("../godot.zig");
const builtins = godot.builtins;
const Conversion = godot.annotations.Conversion;
const collections = godot.collections;
const interface = godot.bindings.interface;
const call = @import("../call.zig");
const conversion = @import("../conversion.zig");
