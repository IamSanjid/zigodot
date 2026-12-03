// @expect Callable .name must not contain interior NUL bytes; engine `append_utf8` truncates at the first NUL.
//! Probe: an interior NUL in `.name`; the engine truncates at the first NUL.

const Ping = struct {};

fn onPing(_: *Ping) void {}

test "probe" {
    _ = godot.builtins.Callable.fromClosure(
        std.testing.allocator,
        Ping{},
        onPing,
        .{ .name = "bad\x00name" },
    ) catch {};
}

const std = @import("std");

const godot = @import("godot");
