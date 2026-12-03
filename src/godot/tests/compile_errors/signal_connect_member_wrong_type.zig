// @expect Signal 'pinged' connectMemberFunction method argument 'value' must be 'i32'; found: 'f64'.
//! Probe: a member connect method with the wrong declared signal argument type.

const Target = struct {
    calls: i32 = 0,
};

fn onPing(_: *Target, value: f64) void {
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
