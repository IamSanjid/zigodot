// @expect Callable handler must take '*u32' or '*const u32' as its first parameter; found: *i32.
//! Probe: a handler whose first parameter is not a pointer to the context type.

fn onPing(self: *i32) void {
    _ = self;
}

test "probe" {
    _ = godot.builtins.Callable.fromClosure(std.testing.allocator, @as(u32, 0), onPing, .{}) catch {};
}

const std = @import("std");

const godot = @import("godot");
