// @expect Constants options have unknown field '.label'; supported options: .labels
//! Probe: `Constants` options accept only `.labels`.

const Probe = struct {
    pub const Decl = godot.annotations.Constants(struct {
        pub const Mode = enum(i32) { idle, running = 3 };
    }, .{
        .label = .{ .Mode = .{ .idle = "Idle" } },
    });
};

comptime {
    _ = Probe.Decl;
}

const godot = @import("godot");
