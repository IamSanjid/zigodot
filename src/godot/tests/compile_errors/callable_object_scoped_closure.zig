// @expect Callable .is_valid = .object_scoped is only allowed in fromClosureWithObject; object liveness needs a bound object.
//! Probe: object-scoped validity on an object-less heap closure.

const Ping = struct {};

fn onPing(self: *Ping) void {
    _ = self;
}

test "probe" {
    _ = godot.builtins.Callable.fromClosure(
        std.testing.allocator,
        Ping{},
        onPing,
        .{ .is_valid = .object_scoped },
    ) catch {};
}

const std = @import("std");

const godot = @import("godot");
