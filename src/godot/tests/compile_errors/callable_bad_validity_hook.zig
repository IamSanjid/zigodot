// @expect Callable .is_valid must be a non-generic function taking ('*const u32') and returning 'bool'; found: 'fn (*u32) bool'.
//! Probe: a custom validity hook with the wrong receiver constness.

fn onPing(self: *u32) void {
    _ = self;
}

fn onValidity(self: *u32) bool {
    _ = self;
    return true;
}

test "probe" {
    _ = godot.builtins.Callable.fromClosure(
        std.testing.allocator,
        @as(u32, 0),
        onPing,
        .{ .is_valid = onValidity },
    ) catch {};
}

const std = @import("std");

const godot = @import("godot");
