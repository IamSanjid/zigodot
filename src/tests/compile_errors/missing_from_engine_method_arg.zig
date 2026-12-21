// @expect owns decoded or engine storage and cannot be a method argument. Method arguments are call-scoped borrowed; use the borrowed direct type and wrap explicitly inside the method.
//! Probe: value-converter method argument with no `.from_engine`; a call-scoped
//! value decode still needs the owned decode hook.

const Probe = struct {
    pub const RegMethods = godot.annotations.Methods(.{
        godot.annotations.Method(.apply, .{}),
    });

    pub fn apply(self: *@This(), value: Number) void {
        _ = self;
        _ = value;
    }
};

/// Value converter with only a borrowed engine view; a call-scoped argument
/// decodes through `.from_engine`, not `.to_engine`.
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
    _ = godot.annotations.findMethods(Probe);
}

const godot = @import("godot");
