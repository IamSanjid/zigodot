// @expect MethodResult requires a non-void result type
//! Probe: `MethodResult(void)` as a method return type.

const Probe = struct {
    pub const RegMethods = godot.annotations.Methods(.{
        godot.annotations.Method(.value, .{}),
    });

    pub fn value(self: *@This()) godot.annotations.MethodResult(void) {
        _ = self;
    }
};

comptime {
    _ = godot.annotations.findMethods(Probe);
}

const godot = @import("godot");
