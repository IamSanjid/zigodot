// @expect declares no '.from_engine' conversion hook; a storing surface needs an owned decode
//! Probe: writable `Property` of a converter with no `.from_engine` decode.

const Probe = struct {
    value: godot.annotations.Property(Number, .{ .usage = .none }) = .init(.{ .value = 0 }),
};

/// Readable converter with no owned decode; a writable property stores the
/// decoded value.
const Number = struct {
    value: i32,

    pub const GodotConversion = godot.annotations.Conversion(.{
        .engine = i32,
        .to_engine = toEngine,
    });

    fn toEngine(self: *const Number) i32 {
        return self.value;
    }
};

comptime {
    _ = godot.annotations.property.descriptors(Probe);
}

const godot = @import("godot");
