// @expect generated virtual return type '?*classes.core.audio_effect_instance.AudioEffectInstance'.
//! Probe: `MethodResult` virtual result whose engine type differs from the
//! generated virtual return type.

const Probe = struct {
    pub const Extends = godot.classes.core.AudioEffect;

    pub fn _instantiate(
        self: *@This(),
    ) godot.annotations.MethodResult(?*godot.classes.core.Resource) {
        _ = self;
        return .{ .borrow = null };
    }
};

comptime {
    _ = godot.registration.virtuals.collect(Probe, Probe.Extends);
}

const godot = @import("godot");
