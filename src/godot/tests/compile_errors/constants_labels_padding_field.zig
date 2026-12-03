// @expect Constants '.labels.Flags._pad0' labels layout padding; only bool flag fields can be labeled
//! Probe: `_`-prefixed bitfield fields are layout padding and cannot be labeled.

const Probe = struct {
    pub const Decl = godot.annotations.Constants(struct {
        pub const Flags = bitpack struct(u32) {
            first: bool = false,
            _pad0: u31 = 0,
        };
    }, .{
        .labels = .{ .Flags = .{ ._pad0 = "Pad" } },
    });
};

comptime {
    _ = Probe.Decl;
}

const godot = @import("godot");
