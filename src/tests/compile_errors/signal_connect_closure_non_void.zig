// @expect Signal 'pinged' connectClosure handler must return 'void'; signal results are ignored; found: 'i32'.
//! Probe: a closure connect handler returning a value; signal results are ignored.

const Context = struct {
    calls: i32 = 0,
};

fn onPing(_: *Context, value: i32) i32 {
    _ = value;
    return 1;
}

const Fixture = struct {
    pub const Extends = godot.classes.core.Node;
    base: godot.annotations.Base(Extends) = .{},
    pub const Pinged = godot.annotations.Signal("pinged", .{
        .{ "value", i32 },
    });
};

test "probe" {
    var fixture: Fixture = .{};
    _ = Fixture.Pinged.connectClosure(&fixture, std.testing.allocator, .{
        .context = Context{},
        .handler = onPing,
        .callable_options = .{ .result = .take },
    }, .{}) catch {};
}

const std = @import("std");

const godot = @import("godot");
