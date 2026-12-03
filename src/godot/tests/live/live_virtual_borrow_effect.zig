//! Live `AudioEffect` fixture: `_instantiate` returns a fixture-owned
//! `Ref(AudioEffectInstance)` with `.borrow`, so the adapter copies/retains it.

/// Audio effect whose virtual result lends a fixture-owned instance.
pub const LiveVirtualBorrowEffect = struct {
    pub const Extends = godot.classes.core.AudioEffect;

    base: godot.annotations.Base(Extends) = .{},

    /// `_instantiate` calls; the engine calls it once per bus channel.
    instantiate_count: godot.annotations.Property(i32, .{ .usage = .exported }) = .init(0),

    /// Instance lent to the engine on every `_instantiate` call; this field
    /// keeps the fixture's reference.
    instance: godot.annotations.Property(InstanceStateRef, .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(InstanceStateRef.empty),

    pub const OnInit = godot.annotations.InitCallback(@This(), onInit);
    pub const OnDeinit = godot.annotations.DeinitCallback(@This(), onDeinit);

    pub fn onInit(self: *@This(), allocator: std.mem.Allocator, base: *Extends) void {
        _ = allocator;
        _ = base;
        self.instance.value = godot.classes.core.AudioEffectInstance.construct();
    }

    /// Releases the owned instance through the property cleanup.
    pub fn onDeinit(self: *@This(), allocator: std.mem.Allocator) void {
        _ = allocator;
        godot.annotations.deinitPropertyFields(@This(), self);
    }

    pub fn _instantiate(self: *@This()) godot.annotations.MethodResult(InstanceStateRef) {
        self.instantiate_count.value += 1;
        return .{ .borrow = self.instance.value };
    }
};

const std = @import("std");

const godot = @import("godot");
const InstanceStateRef = godot.ownership.Ref(godot.classes.core.AudioEffectInstance);
