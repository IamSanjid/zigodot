// @expect found 'fn (i32) i64'.
//! Probe: `Conversion` marker hook with an invalid signature.

const Probe = struct {
    pub const RegMethods = godot.annotations.Methods(.{
        godot.annotations.Method(.number, .{ .result = .take }),
    });

    pub fn number(self: *@This()) Number {
        _ = self;
        return .{};
    }
};

/// Value type whose `.from_engine` hook returns the wrong type.
const Number = struct {
    value: i32 = 0,

    pub const GodotConversion = godot.annotations.Conversion(.{
        .engine = i32,
        .to_engine = toEngine,
        .take_to_engine = takeToEngine,
        .from_engine = fromEngine,
    });

    fn toEngine(self: *const @This()) i32 {
        return self.value;
    }

    fn takeToEngine(self: *@This()) i32 {
        return self.value;
    }

    fn fromEngine(value: i32) i64 {
        return value;
    }
};

comptime {
    _ = godot.annotations.findMethods(Probe);
}

const godot = @import("godot");
