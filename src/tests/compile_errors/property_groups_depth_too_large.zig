// @expect PropertyGroups group '.depth' is too large; the engine parses it as a signed 32-bit integer
//! Probe: a property-group `.depth` must fit the engine's signed 32-bit indent.

const Probe = struct {
    pub const Groups = godot.annotations.PropertyGroups(.{
        .{ .name = "Stats", .depth = 2147483648, .fields = .{"health"} },
    });
};

comptime {
    _ = Probe.Groups;
}

const godot = @import("godot");
