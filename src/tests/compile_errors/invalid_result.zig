// @expect Method .result must be .take, .borrow, or null; found '.owned'.
//! Probe: invalid `.result` option value.

const Probe = struct {
    pub const RegMethods = godot.annotations.Methods(.{
        godot.annotations.Method(.value, .{ .result = .owned }),
    });

    pub fn value(self: *@This()) i32 {
        _ = self;
        return 0;
    }
};

comptime {
    _ = godot.annotations.findMethods(Probe);
}

const godot = @import("godot");
