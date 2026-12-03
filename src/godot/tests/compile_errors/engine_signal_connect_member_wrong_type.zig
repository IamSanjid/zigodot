// @expect Signal 'child_entered_tree' connectMemberFunction method argument 'node' must be '?*classes.core.node.Node'; found: 'i32'.
//! Probe: a member connect method with the wrong generated engine signal argument type.

const Target = struct {
    calls: i32 = 0,
};

fn onChild(_: *Target, node: i32) void {
    _ = node;
}

const Fixture = struct {
    pub const Extends = godot.classes.core.Node;
    base: godot.annotations.Base(Extends) = .{},
};

test "probe" {
    var fixture: Fixture = .{};
    var target: Target = .{};
    _ = godot.classes.core.Node.ChildEnteredTree.connectMemberFunction(
        &fixture,
        std.testing.allocator,
        &target,
        onChild,
        .{},
        .{},
    ) catch {};
}

const std = @import("std");

const godot = @import("godot");
