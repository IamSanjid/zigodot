// @expect Constants '.labels.Mode' names unknown enum variant '.bogus'
//! Probe: enum labels must name variants of the declared enum.

const Probe = struct {
    pub const Decl = godot.annotations.Constants(struct {
        pub const Mode = enum(i32) { idle, running = 3 };
    }, .{
        .labels = .{ .Mode = .{ .bogus = "Bogus" } },
    });
};

comptime {
    _ = Probe.Decl;
}

const godot = @import("godot");
