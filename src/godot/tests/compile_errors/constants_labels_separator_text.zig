// @expect Constants '.labels.Mode.idle' must not contain ',', ':', or ';'; the engine uses them as hint-string separators
//! Probe: label text must not use the engine hint-string separators.

const Probe = struct {
    pub const Decl = godot.annotations.Constants(struct {
        pub const Mode = enum(i32) { idle, running = 3 };
    }, .{
        .labels = .{ .Mode = .{ .idle = "Idle; resting" } },
    });
};

comptime {
    _ = Probe.Decl;
}

const godot = @import("godot");
