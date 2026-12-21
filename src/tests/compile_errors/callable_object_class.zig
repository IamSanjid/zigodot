// @expect Callable object class 'callable_object_class.Plain' does not inherit 'Object'; expected null or an engine object pointer.
//! Probe: a non-object class pointer as the callable's target object.

const Plain = struct {};

fn onPing(self: *u32) void {
    _ = self;
}

test "probe" {
    _ = godot.builtins.Callable.fromClosureWithObject(
        std.testing.allocator,
        @as(u32, 0),
        onPing,
        @as(*Plain, undefined),
        .{},
    ) catch {};
}

const std = @import("std");

const godot = @import("godot");
