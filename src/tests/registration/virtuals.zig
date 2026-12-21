//! Virtual registration coverage: return-shape resolution for plain and
//! `MethodResult` overrides, plus engine-free callback invocation. Non-scalar
//! returns are analyzed only; the counting converter pins transfer/copy counts.

/// AudioEffect with plain overrides: a required raw object return, an optional
/// scalar return, and an optional void return.
const DirectEffect = struct {
    pub const Extends = classes.core.AudioEffect;

    base: annotations.Base(Extends) = .{},

    pub fn _instantiate(_: *@This()) ?*classes.core.AudioEffectInstance {
        return null;
    }

    pub fn _getRid(_: *const @This()) builtins.RID {
        return builtins.RID.init(11);
    }

    pub fn _resetState(_: *@This()) void {}
};

/// Wrapper `.take` over `RID`: the slot adopts the payload.
const TakeRidEffect = struct {
    pub const Extends = classes.core.AudioEffect;

    base: annotations.Base(Extends) = .{},

    pub fn _instantiate(_: *@This()) ?*classes.core.AudioEffectInstance {
        return null;
    }

    pub fn _getRid(_: *const @This()) annotations.MethodResult(builtins.RID) {
        return .{ .take = builtins.RID.init(21) };
    }
};

/// Wrapper `.borrow` over `RID`: the slot copies the payload.
const BorrowRidEffect = struct {
    pub const Extends = classes.core.AudioEffect;

    base: annotations.Base(Extends) = .{},

    pub fn _instantiate(_: *@This()) ?*classes.core.AudioEffectInstance {
        return null;
    }

    pub fn _getRid(_: *const @This()) annotations.MethodResult(builtins.RID) {
        return .{ .borrow = builtins.RID.init(31) };
    }
};

/// Converter result ownership counters: the adapter takes or copies the engine
/// value once and never deinits the implementation result.
var take_count: usize = 0;
var to_count: usize = 0;
var deinit_count: usize = 0;

const Counted = struct {
    value: i32,

    pub const GodotConversion = annotations.Conversion(.{
        .engine = i32,
        .to_engine = toEngine,
        .take_to_engine = takeToEngine,
        .from_engine = fromEngine,
        .cleanup = deinit,
    });

    fn toEngine(self: *const Counted) i32 {
        to_count += 1;
        return self.value;
    }

    fn takeToEngine(self: *Counted) i32 {
        take_count += 1;
        return self.value;
    }

    fn fromEngine(value: i32) Counted {
        return .{ .value = value };
    }

    pub fn deinit(self: *Counted) void {
        _ = self;
        deinit_count += 1;
    }
};

/// Required scalar overrides declared through `MethodResult`. AnimatedTexture's
/// `_getWidth` and `_getHeight` are both required, so both are declared.
const TakeCountedTexture = struct {
    pub const Extends = classes.core.AnimatedTexture;

    base: annotations.Base(Extends) = .{},

    pub fn _getWidth(_: *const @This()) annotations.MethodResult(Counted) {
        return .{ .take = .{ .value = 64 } };
    }

    pub fn _getHeight(_: *const @This()) annotations.MethodResult(Counted) {
        return .{ .take = .{ .value = 32 } };
    }
};

/// Wrapper `.borrow` form of the same scalar overrides.
const BorrowCountedTexture = struct {
    pub const Extends = classes.core.AnimatedTexture;

    base: annotations.Base(Extends) = .{},

    pub fn _getWidth(_: *const @This()) annotations.MethodResult(Counted) {
        return .{ .borrow = .{ .value = 64 } };
    }

    pub fn _getHeight(_: *const @This()) annotations.MethodResult(Counted) {
        return .{ .borrow = .{ .value = 32 } };
    }
};

// Compile-only coverage; analyzed on every build.
const EffectInstanceRef = godot.ownership.Ref(classes.core.AudioEffectInstance);

/// Wrapper `.take` over an owned `Ref`: the creation reference moves into the
/// engine return slot.
const TakeInstantiateEffect = struct {
    pub const Extends = classes.core.AudioEffect;

    base: annotations.Base(Extends) = .{},

    pub fn _instantiate(_: *@This()) annotations.MethodResult(EffectInstanceRef) {
        return .{ .take = classes.core.AudioEffectInstance.construct() };
    }
};

/// Wrapper `.borrow` over an owned `Ref`: the slot takes its own reference and
/// the fixture keeps the wrapper.
const BorrowInstantiateEffect = struct {
    pub const Extends = classes.core.AudioEffect;

    base: annotations.Base(Extends) = .{},

    pub fn _instantiate(_: *@This()) annotations.MethodResult(EffectInstanceRef) {
        return .{ .borrow = EffectInstanceRef.empty };
    }
};

/// A raw object-pointer wrapper keeps `MethodResult`'s borrow-only shape.
const RawInstantiateEffect = struct {
    pub const Extends = classes.core.AudioEffect;

    base: annotations.Base(Extends) = .{},

    pub fn _instantiate(_: *@This()) annotations.MethodResult(?*classes.core.AudioEffectInstance) {
        return .{ .borrow = null };
    }
};

/// Wrapper `.take` over a managed builtin result.
const TakeWarningsNode = struct {
    pub const Extends = classes.core.Node;

    base: annotations.Base(Extends) = .{},

    pub fn _getConfigurationWarnings(_: *const @This()) annotations.MethodResult(builtins.PackedStringArray) {
        return .{ .take = undefined };
    }
};

/// Wrapper `.borrow` over a managed builtin result.
const BorrowWarningsNode = struct {
    pub const Extends = classes.core.Node;

    base: annotations.Base(Extends) = .{},

    pub fn _getConfigurationWarnings(_: *const @This()) annotations.MethodResult(builtins.PackedStringArray) {
        return .{ .borrow = undefined };
    }
};

/// Callback registered for one virtual of `Fixture`. The entry table is built at
/// comptime, so the lookup is compile-only.
fn callbackFor(comptime Fixture: type, comptime godot_name: []const u8) interface.ClassCallVirtual {
    const entries = comptime virtuals.collect(Fixture, Fixture.Extends);
    inline for (entries) |entry| {
        if (comptime std.mem.eql(u8, entry.godot_name, godot_name)) return entry.callback;
    }
    @compileError("virtual registration tests: no entry for '" ++ godot_name ++ "'");
}

/// Instantiates the callback bodies for every wrapper return shape. Never
/// called: the non-scalar encodes need engine storage.
fn analyzeWrapperReturns() void {
    _ = comptime virtuals.collect(TakeInstantiateEffect, TakeInstantiateEffect.Extends);
    _ = comptime virtuals.collect(BorrowInstantiateEffect, BorrowInstantiateEffect.Extends);
    _ = comptime virtuals.collect(RawInstantiateEffect, RawInstantiateEffect.Extends);
    _ = comptime virtuals.collect(TakeWarningsNode, TakeWarningsNode.Extends);
    _ = comptime virtuals.collect(BorrowWarningsNode, BorrowWarningsNode.Extends);
}

test "wrapper virtual return shapes analyze without an engine" {
    _ = &analyzeWrapperReturns;
}

test "plain virtual returns encode into the slot" {
    var instance: DirectEffect = .{};

    const rid_callback = callbackFor(DirectEffect, "_get_rid");
    var rid: builtins.RID = builtins.RID.init(0);
    rid_callback.?(&instance, null, @ptrCast(&rid));
    try std.testing.expectEqual(@as(u64, 11), rid.getId());

    const reset_callback = callbackFor(DirectEffect, "_reset_state");
    reset_callback.?(&instance, null, null);
}

test "wrapper tags encode into the slot" {
    {
        var instance: TakeRidEffect = .{};
        const callback = callbackFor(TakeRidEffect, "_get_rid");
        var slot: builtins.RID = builtins.RID.init(0);
        callback.?(&instance, null, @ptrCast(&slot));
        try std.testing.expectEqual(@as(u64, 21), slot.getId());
    }
    {
        var instance: BorrowRidEffect = .{};
        const callback = callbackFor(BorrowRidEffect, "_get_rid");
        var slot: builtins.RID = builtins.RID.init(0);
        callback.?(&instance, null, @ptrCast(&slot));
        try std.testing.expectEqual(@as(u64, 31), slot.getId());
    }
}

test "wrapper take transfers the result once without a deinit" {
    take_count = 0;
    to_count = 0;
    deinit_count = 0;

    var instance: TakeCountedTexture = .{};
    const callback = callbackFor(TakeCountedTexture, "_get_width");
    var slot: i64 = 0;
    callback.?(&instance, null, @ptrCast(&slot));

    try std.testing.expectEqual(@as(i64, 64), slot);
    try std.testing.expectEqual(@as(usize, 1), take_count);
    try std.testing.expectEqual(@as(usize, 0), to_count);
    try std.testing.expectEqual(@as(usize, 0), deinit_count);
}

test "wrapper borrow copies the result once without a deinit" {
    take_count = 0;
    to_count = 0;
    deinit_count = 0;

    var instance: BorrowCountedTexture = .{};
    const callback = callbackFor(BorrowCountedTexture, "_get_width");
    var slot: i64 = 0;
    callback.?(&instance, null, @ptrCast(&slot));

    try std.testing.expectEqual(@as(i64, 64), slot);
    try std.testing.expectEqual(@as(usize, 0), take_count);
    try std.testing.expectEqual(@as(usize, 1), to_count);
    try std.testing.expectEqual(@as(usize, 0), deinit_count);
}

const std = @import("std");

const godot = @import("../../godot.zig");
const annotations = godot.annotations;
const builtins = godot.builtins;
const classes = godot.classes;
const interface = godot.bindings.interface;
const virtuals = godot.registration.virtuals;
