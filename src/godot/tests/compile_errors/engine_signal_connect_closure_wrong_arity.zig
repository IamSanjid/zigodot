// @expect Signal 'child_entered_tree' connectClosure handler expects 1 signal argument(s), found 0.
//! Probe: a closure connect handler missing the generated engine signal argument.

const Context = struct {
    calls: i32 = 0,
};

fn onChild(_: *Context) void {}

const Fixture = struct {
    pub const Extends = godot.classes.core.Node;
    base: godot.annotations.Base(Extends) = .{},
};

test "probe" {
    var fixture: Fixture = .{};
    _ = godot.classes.core.Node.ChildEnteredTree.connectClosure(&fixture, std.testing.allocator, .{
        .context = Context{},
        .handler = onChild,
    }, .{}) catch {};
}

const std = @import("std");

const godot = @import("godot");
