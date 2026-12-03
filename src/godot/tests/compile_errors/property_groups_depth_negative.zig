// @expect PropertyGroups group '.depth' must not be negative
//! Probe: a property-group `.depth` is an inspector indent and cannot be
//! negative.

const Probe = struct {
    pub const Groups = godot.annotations.PropertyGroups(.{
        .{ .name = "Stats", .depth = -1, .fields = .{"health"} },
    });
};

comptime {
    _ = Probe.Groups;
}

const godot = @import("godot");
