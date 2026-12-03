// @expect object pointer arguments must be optional; the engine can pass null to a validated call. Use '?*classes.core.node.Node'.
//! Probe: a non-optional object pointer is not a valid method argument because
//! the engine can pass null to a validated call.

const Probe = struct {
    pub const RegMethods = godot.annotations.Methods(.{
        godot.annotations.Method(.apply, .{ .arg_names = .{"node"} }),
    });

    pub fn apply(self: *@This(), node: *godot.classes.core.Node) void {
        _ = self;
        _ = node;
    }
};

comptime {
    _ = godot.annotations.findMethods(Probe);
}

const godot = @import("godot");
