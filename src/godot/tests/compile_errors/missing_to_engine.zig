// @expect declares no '.to_engine' conversion hook; a readable surface needs a borrowed engine view
//! Probe: readable `Property` of a converter with no `.to_engine` borrowed view.

const Probe = struct {
    value: godot.annotations.Property(Number, .{
        .usage = .none,
        .read_only = true,
    }) = .init(.{ .value = 0 }),
};

/// Writable converter with no borrowed engine view; reading a property needs
/// one.
const Number = struct {
    value: i32,

    pub const GodotConversion = godot.annotations.Conversion(.{
        .engine = i32,
        .from_engine = fromEngine,
    });

    fn fromEngine(value: i32) Number {
        return .{ .value = value };
    }
};

comptime {
    _ = godot.annotations.property.descriptors(Probe);
}

const godot = @import("godot");
