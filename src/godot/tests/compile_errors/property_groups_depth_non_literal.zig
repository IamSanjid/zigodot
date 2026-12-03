// @expect PropertyGroups group '.depth' must be a non-negative integer literal, found: u32
//! Probe: a property-group `.depth` must be a literal because the section is
//! built at comptime; a typed value is rejected.

const explicit_depth: u32 = 2;

const Probe = struct {
    pub const Groups = godot.annotations.PropertyGroups(.{
        .{ .name = "Stats", .depth = explicit_depth, .fields = .{"health"} },
    });
};

comptime {
    _ = Probe.Groups;
}

const godot = @import("godot");
