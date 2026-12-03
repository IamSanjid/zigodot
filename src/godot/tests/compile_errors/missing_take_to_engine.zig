// @expect declares no '.take_to_engine' conversion hook; a transfer destination needs an owned engine value
//! Probe: `.result = .take` method returning a converter with no
//! `.take_to_engine` transfer hook.

const Probe = struct {
    pub const RegMethods = godot.annotations.Methods(.{
        godot.annotations.Method(.make, .{ .result = .take }),
    });

    pub fn make(self: *@This()) Number {
        _ = self;
        return .{ .value = 1 };
    }
};

/// Readable converter with no owned transfer; a `.take` result needs to move an
/// engine value out.
const Number = struct {
    value: i32,

    pub const GodotConversion = godot.annotations.Conversion(.{
        .engine = i32,
        .to_engine = toEngine,
        .from_engine = fromEngine,
    });

    fn toEngine(self: *const Number) i32 {
        return self.value;
    }

    fn fromEngine(value: i32) Number {
        return .{ .value = value };
    }
};

comptime {
    _ = godot.annotations.findMethods(Probe);
}

const godot = @import("godot");
