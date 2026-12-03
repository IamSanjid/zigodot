// @expect Method 'reset' returns void; remove the '.result' option.
//! Probe: `.result` on a void method.

const Probe = struct {
    pub const RegMethods = godot.annotations.Methods(.{
        godot.annotations.Method(.reset, .{ .result = .take }),
    });

    pub fn reset(self: *@This()) void {
        _ = self;
    }
};

comptime {
    _ = godot.annotations.findMethods(Probe);
}

const godot = @import("godot");
