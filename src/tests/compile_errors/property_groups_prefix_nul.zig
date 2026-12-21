// @expect PropertyGroups group '.prefix' must not contain NUL
//! Probe: a property-group `.prefix` cannot survive the engine's Latin1 string
//! conversion with an embedded NUL.

const Probe = struct {
    pub const Groups = godot.annotations.PropertyGroups(.{
        .{ .name = "Stats", .prefix = "stats\x00/", .fields = .{"health"} },
    });
};

comptime {
    _ = Probe.Groups;
}

const godot = @import("godot");
