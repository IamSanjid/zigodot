// @expect Constants '.labels.Mode.idle' must not be empty
//! Probe: label text must not be empty.

const Probe = struct {
    pub const Decl = godot.annotations.Constants(struct {
        pub const Mode = enum(i32) { idle, running = 3 };
    }, .{
        .labels = .{ .Mode = .{ .idle = "" } },
    });
};

comptime {
    _ = Probe.Decl;
}

const godot = @import("godot");
