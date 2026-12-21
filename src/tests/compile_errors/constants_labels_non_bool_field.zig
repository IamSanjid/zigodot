// @expect Constants '.labels.Flags.count' labels a non-bool field; only bool flag fields can be labeled, found: u8
//! Probe: only bool bitfield flag fields can carry inspector labels.

const Probe = struct {
    pub const Decl = godot.annotations.Constants(struct {
        pub const Flags = bitpack struct(u32) {
            first: bool = false,
            count: u8 = 0,
            _pad0: u23 = 0,
        };
    }, .{
        .labels = .{ .Flags = .{ .count = "Count" } },
    });
};

comptime {
    _ = Probe.Decl;
}

const godot = @import("godot");
