// @expect Callable handler first parameter is the raw context pointer '*u32'; the context is boxed, so the handler must take '**u32' or '*const *u32'. Wrap the pointer in a struct value if the handler should receive the direct pointer.
//! Probe: a handler takes the raw pointer context instead of the boxed-context pointer.

fn onPing(self: *u32) void {
    _ = self;
}

test "probe" {
    _ = godot.builtins.Callable.fromClosure(std.testing.allocator, @as(*u32, undefined), onPing, .{}) catch {};
}

const std = @import("std");

const godot = @import("godot");
