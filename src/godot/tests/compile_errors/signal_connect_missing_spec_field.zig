// @expect Signal 'pinged' connectClosure spec is missing required field '.handler'; a closure connect spec needs .context and .handler.
//! Probe: a closure connect spec without the required handler.

const Context = struct {
    calls: i32 = 0,
};

const Fixture = struct {
    pub const Extends = godot.classes.core.Node;
    base: godot.annotations.Base(Extends) = .{},
    pub const Pinged = godot.annotations.Signal("pinged", .{});
};

test "probe" {
    var fixture: Fixture = .{};
    _ = Fixture.Pinged.connectClosure(&fixture, std.testing.allocator, .{
        .context = Context{},
    }, .{}) catch {};
}

const std = @import("std");

const godot = @import("godot");
