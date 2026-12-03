// @expect owns decoded or engine storage and cannot be a method argument. Method arguments are call-scoped borrowed; use the borrowed direct type and wrap explicitly inside the method.
//! Probe: owning converter wrapper as a method argument.

const Probe = struct {
    pub const RegMethods = godot.annotations.Methods(.{
        godot.annotations.Method(.apply, .{}),
    });

    pub fn apply(
        self: *@This(),
        target: godot.ownership.Ref(godot.classes.core.Resource),
    ) void {
        _ = self;
        _ = target;
    }
};

comptime {
    _ = godot.annotations.findMethods(Probe);
}

const godot = @import("godot");
