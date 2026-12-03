// @expect Callable handler must return godot.annotations.MethodResult(T) when '.result' is absent or null; found 'i32'. Return the plain type with '.result = .take' or '.result = .borrow'.
//! Probe: a plain non-void handler return with no `.result` option.

const Ping = struct {};

fn value(self: *Ping) i32 {
    _ = self;
    return 0;
}

test "probe" {
    _ = godot.builtins.Callable.fromClosure(std.testing.allocator, Ping{}, value, .{}) catch {};
}

const std = @import("std");

const godot = @import("godot");
