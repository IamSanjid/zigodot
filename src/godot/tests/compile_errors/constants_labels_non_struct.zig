// @expect Constants '.labels' must be an anonymous struct keyed by declaration name, e.g. .{ .Mode = .{ .Idle = "Idle" } }; found: comptime_int
//! Probe: `.labels` must be a struct keyed by declaration name.

const Probe = struct {
    pub const Decl = godot.annotations.Constants(struct {
        pub const Mode = enum(i32) { idle, running = 3 };
    }, .{
        .labels = 5,
    });
};

comptime {
    _ = Probe.Decl;
}

const godot = @import("godot");
