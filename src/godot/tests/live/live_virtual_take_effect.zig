//! Live `AudioEffect` fixture: `_instantiate` returns a freshly constructed
//! `Ref(AudioEffectInstance)` with `.take`, so the engine slot adopts it.

/// Audio effect whose virtual result transfers a freshly constructed instance.
pub const LiveVirtualTakeEffect = struct {
    pub const Extends = godot.classes.core.AudioEffect;

    base: godot.annotations.Base(Extends) = .{},

    /// `_instantiate` calls; the engine calls it once per bus channel.
    instantiate_count: godot.annotations.Property(i32, .{ .usage = .exported }) = .init(0),

    pub fn _instantiate(self: *@This()) godot.annotations.MethodResult(
        godot.ownership.Ref(godot.classes.core.AudioEffectInstance),
    ) {
        self.instantiate_count.value += 1;
        return .{ .take = godot.classes.core.AudioEffectInstance.construct() };
    }
};

const godot = @import("godot");
