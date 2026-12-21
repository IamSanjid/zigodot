// @expect Callable handler returns void; remove the '.result' option.
//! Probe: `.result` on a void handler.

const Ping = struct {};

fn reset(self: *Ping) void {
    _ = self;
}

test "probe" {
    _ = godot.builtins.Callable.fromClosure(std.testing.allocator, Ping{}, reset, .{ .result = .take }) catch {};
}

const std = @import("std");

const godot = @import("godot");
