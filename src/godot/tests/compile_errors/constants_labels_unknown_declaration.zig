// @expect Constants labels name unknown declaration '.Nope'; expected a Constants declaration name
//! Probe: `.labels` keys must name declarations inside the `Constants` struct.

const Probe = struct {
    pub const Decl = godot.annotations.Constants(struct {
        pub const Mode = enum(i32) { idle, running = 3 };
    }, .{
        .labels = .{ .Nope = .{ .idle = "Idle" } },
    });
};

comptime {
    _ = Probe.Decl;
}

const godot = @import("godot");
