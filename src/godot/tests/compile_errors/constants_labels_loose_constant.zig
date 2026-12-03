// @expect Constants '.labels.MAX_HEALTH' labels a loose integer constant; labels apply only to an enum or bitfield declaration
//! Probe: loose integer constants cannot carry inspector labels.

const Probe = struct {
    pub const Decl = godot.annotations.Constants(struct {
        pub const MAX_HEALTH = 100;
    }, .{
        .labels = .{ .MAX_HEALTH = "Max health" },
    });
};

comptime {
    _ = Probe.Decl;
}

const godot = @import("godot");
