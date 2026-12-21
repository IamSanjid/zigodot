// @expect Signal 'pinged' connectClosure handler expects 1 signal argument(s), found 0.
//! Probe: a closure connect handler missing a declared signal argument.

const Context = struct {
    calls: i32 = 0,
};

fn onPing(_: *Context) void {}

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
    }, .{}) catch {};
}

const std = @import("std");

const godot = @import("godot");
