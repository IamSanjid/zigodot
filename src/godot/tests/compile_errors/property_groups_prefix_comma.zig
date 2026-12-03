// @expect PropertyGroups group '.prefix' must not contain ','; the engine uses it as the prefix/depth separator
//! Probe: a property-group `.prefix` must not use the engine prefix/depth
//! separator.

const Probe = struct {
    pub const Groups = godot.annotations.PropertyGroups(.{
        .{ .name = "Stats", .prefix = "stats,", .fields = .{"health"} },
    });
};

comptime {
    _ = Probe.Groups;
}

const godot = @import("godot");
