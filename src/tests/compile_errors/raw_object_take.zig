// @expect Method 'node' has '.result = .take' with raw object-pointer result '?*classes.core.node.Node'; raw object results are borrowed. Use '.result = .borrow', or return an owning Ref(T) result.
//! Probe: `.result = .take` on a direct raw object-pointer return.

const Probe = struct {
    pub const RegMethods = godot.annotations.Methods(.{
        godot.annotations.Method(.node, .{ .result = .take }),
    });

    pub fn node(self: *@This()) ?*godot.classes.core.Node {
        _ = self;
        return null;
    }
};

comptime {
    _ = godot.annotations.findMethods(Probe);
}

const godot = @import("godot");
