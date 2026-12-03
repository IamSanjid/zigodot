// @expect Signal 'pinged' connectClosure handler argument 'value' must be 'i32'; found: 'f64'.
//! Probe: a closure connect handler with the wrong declared signal argument type.

const Context = struct {
    calls: i32 = 0,
};

fn onPing(_: *Context, value: f64) void {
    _ = value;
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
    }, .{}) catch {};
}

const std = @import("std");

const godot = @import("godot");
