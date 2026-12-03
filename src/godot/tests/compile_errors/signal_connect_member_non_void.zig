// @expect Signal 'pinged' connectMemberFunction method must return 'void'; signal results are ignored; found: 'i32'.
//! Probe: a member connect method returning a value; signal results are ignored.

const Target = struct {
    calls: i32 = 0,
};

fn onPing(_: *Target, value: i32) i32 {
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
    var target: Target = .{};
    _ = Fixture.Pinged.connectMemberFunction(
        &fixture,
        std.testing.allocator,
        &target,
        onPing,
        .{ .result = .take },
        .{},
    ) catch {};
}

const std = @import("std");

const godot = @import("godot");
