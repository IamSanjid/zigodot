// @expect Callable .cleanup must be a non-generic function taking ('*u32') and returning 'void'; found: 'fn () void'.
//! Probe: a cleanup callback with the wrong signature.

fn onPing(self: *u32) void {
    _ = self;
}

fn onCleanup() void {}

test "probe" {
    _ = godot.builtins.Callable.fromClosure(std.testing.allocator, @as(u32, 0), onPing, .{ .cleanup = onCleanup }) catch {};
}

const std = @import("std");

const godot = @import("godot");
