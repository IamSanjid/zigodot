// @expect Signal 'renamed' connectClosure handler must return 'void'; signal results are ignored; found: 'i32'.
//! Probe: a closure connect handler returning a value for a zero-argument engine signal.

const Context = struct {
    calls: i32 = 0,
};

fn onRenamed(_: *Context) i32 {
    return 1;
}

const Fixture = struct {
    pub const Extends = godot.classes.core.Node;
    base: godot.annotations.Base(Extends) = .{},
};

test "probe" {
    var fixture: Fixture = .{};
    _ = godot.classes.core.Node.Renamed.connectClosure(&fixture, std.testing.allocator, .{
        .context = Context{},
        .handler = onRenamed,
        .callable_options = .{ .result = .take },
    }, .{}) catch {};
}

const std = @import("std");

const godot = @import("godot");
