// @expect Signal 'pinged' connectClosure handler with append_source_object expects 2 argument(s) (1 signal argument(s) plus the appended source object), found 1.
//! Probe: a typed closure connect with append_source_object but no trailing source parameter.

const Context = struct {
    calls: i32 = 0,
};

fn onPing(_: *Context, value: i32) void {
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
    }, .{ .flags = .{ .append_source_object = true } }) catch {};
}

const std = @import("std");

const godot = @import("godot");
