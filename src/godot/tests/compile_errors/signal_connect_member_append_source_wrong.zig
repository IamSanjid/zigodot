// @expect Signal 'pinged' connectMemberFunction method appended source object argument must be '?*classes.core.object.Object'; found: '?*classes.core.node.Node'.
//! Probe: a typed member connect with append_source_object whose trailing parameter is the wrong object type.

const Target = struct {
    calls: i32 = 0,
};

fn onPing(_: *Target, value: i32, source: ?*godot.classes.core.Node) void {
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
    var target: Target = .{};
    _ = Fixture.Pinged.connectMemberFunction(
        &fixture,
        std.testing.allocator,
        &target,
        onPing,
        .{},
        .{ .flags = .{ .append_source_object = true } },
    ) catch {};
}

const std = @import("std");

const godot = @import("godot");
