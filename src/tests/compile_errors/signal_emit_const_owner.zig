// @expect Signal.emit on signal 'pinged' expects a mutable `*signal_emit_const_owner.Fixture` owner, found: *const signal_emit_const_owner.Fixture; a read-only owner cannot mutate engine state.
//! Probe: a `*const` signal owner; emit mutates engine object state, so the
//! owner must be mutable.

const Fixture = struct {
    pub const Extends = godot.classes.core.Node;
    base: godot.annotations.Base(Extends) = .{},
    pub const Pinged = godot.annotations.Signal("pinged", .{});
};

test "probe" {
    var fixture: Fixture = .{};
    _ = Fixture.Pinged.emit(@as(*const Fixture, &fixture), .{});
}

const godot = @import("godot");
