// @expect Callable object must be null or an engine object pointer ('*C', '*const C', '?*C', '?*const C' where C is an opaque engine class inheriting Object); found: 'u32'.
//! Probe: a non-pointer value as the callable's target object.

fn onPing(self: *u32) void {
    _ = self;
}

test "probe" {
    _ = godot.builtins.Callable.fromClosureWithObject(
        std.testing.allocator,
        @as(u32, 0),
        onPing,
        @as(u32, 7),
        .{},
    ) catch {};
}

const std = @import("std");

const godot = @import("godot");
