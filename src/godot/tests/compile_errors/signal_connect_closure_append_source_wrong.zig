// @expect Signal 'pinged' connectClosure handler appended source object argument must be '?*classes.core.object.Object'; found: '?*classes.core.node.Node'.
//! Probe: a typed closure connect with append_source_object whose trailing parameter is the wrong object type.

const Context = struct {
    calls: i32 = 0,
};

fn onPing(_: *Context, value: i32, source: ?*godot.classes.core.Node) void {
    _ = value;
    _ = source;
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
