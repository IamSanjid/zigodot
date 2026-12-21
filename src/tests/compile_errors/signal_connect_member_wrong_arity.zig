// @expect Signal 'pinged' connectMemberFunction method expects 1 signal argument(s), found 0.
//! Probe: a member connect method missing a declared signal argument.

const Target = struct {
    calls: i32 = 0,
};

fn onPing(_: *Target) void {}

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
        .{},
    ) catch {};
}

const std = @import("std");

const godot = @import("godot");
