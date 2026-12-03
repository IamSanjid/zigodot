// @expect Callable options must set .hash and .equal together; set both or neither.
//! Probe: a custom hash without the matching equality callback.

const Ping = struct {};

fn onPing(self: *Ping) void {
    _ = self;
}

fn onHash(self: *const Ping) u32 {
    return @intCast(self.count);
}

test "probe" {
    _ = godot.builtins.Callable.fromClosure(std.testing.allocator, Ping{}, onPing, .{ .hash = onHash }) catch {};
}

const std = @import("std");

const godot = @import("godot");
