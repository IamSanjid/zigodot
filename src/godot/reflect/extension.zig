//! Extension-class to engine-base resolution.

/// The ultimate opaque engine object class behind class type `T`.
///
/// - engine object classes return themselves;
/// - extension classes walk their `Extends` chain and require a
///   `Base(<direct parent>)` marker field at every extension level. The walk
///   stops at the terminal engine class, which the engine owns and which
///   therefore needs no marker.
///
/// Compile-errors when `T` is not a class type, or when an extension level has
/// no matching Base marker (with a hint when a marker points at the wrong type).
pub fn EngineBaseType(comptime T: type) type {
    @setEvalBranchQuota(2000);
    if (comptime objects.isEngineObjectClass(T)) return T;
    if (comptime !objects.isExtensionClass(T)) {
        @compileError("'" ++ @typeName(T) ++
            "' has an invalid Extends chain; an extension class must extend another extension class or an engine object class.");
    }

    const Parent = hierarchy.extendsType(T) orelse @compileError("'" ++ @typeName(T) ++ "' has a malformed Extends declaration.");
    requireExtensionBase(T, Parent);
    return EngineBaseType(Parent);
}

/// Borrowed mutable ultimate engine object behind the class instance `instance`.
///
/// Engine object classes return `instance` itself. Extension classes walk the
/// Base marker chain: every extension level's marker points at its direct parent
/// instance, so the final step yields the engine object the engine owns.
///
/// The returned pointer aliases existing storage; no ownership changes. The
/// chain is validated at compile time by `EngineBaseType`. Engine operations
/// that mutate the object require this mutable form; use
/// `engineBasePointerConst` for a read-only view.
pub fn engineBasePointer(comptime T: type, instance: *T) *EngineBaseType(T) {
    if (comptime objects.isEngineObjectClass(T)) return instance;
    return @ptrCast(@alignCast(engineBasePointerStep(T, @ptrCast(instance))));
}

/// Read-only mirror of `engineBasePointer` for const views.
///
/// Every step of the marker chain is const, so a `*const T` caller cannot be
/// handed the mutable engine object. The returned pointer aliases existing
/// storage; no ownership changes.
pub fn engineBasePointerConst(comptime T: type, instance: *const T) *const EngineBaseType(T) {
    if (comptime objects.isEngineObjectClass(T)) return instance;
    return @ptrCast(@alignCast(engineBasePointerConstStep(T, @ptrCast(instance))));
}

/// Compile-time check: every extension level must declare a Base marker for its
/// direct parent. Produces a pointed compile error otherwise.
fn requireExtensionBase(comptime T: type, comptime Parent: type) void {
    if (comptime base.findBaseFieldFor(T, Parent) != null) return;

    if (comptime base.findBaseField(T)) |other| {
        @compileError("Extension class '" ++ @typeName(T) ++ "' declares base marker field '" ++ other.name ++
            "' for '" ++ @typeName(other.base_type) ++ "', but its Extends is '" ++ @typeName(Parent) ++
            "'; the Base marker must point at the direct parent class.");
    }
    @compileError("Extension class '" ++ @typeName(T) ++ "' has no Base(" ++ @typeName(Parent) ++
        ") marker field; declare one (for example `base: annotations.Base(" ++ @typeName(Parent) ++
        ")`) so its engine base can be resolved.");
}

/// One step of the mutable Base marker walk. `T` is the current class
/// type. Every intermediate pointer stays mutable because the final engine
/// object is mutable.
fn engineBasePointerStep(comptime T: type, instance: *anyopaque) *anyopaque {
    if (comptime objects.isEngineObjectClass(T)) return instance;
    const Parent = hierarchy.extendsType(T) orelse @compileError("'" ++ @typeName(T) ++ "' has a malformed Extends declaration.");
    const typed: *T = @ptrCast(@alignCast(instance));
    const parent = base.basePointer(T, Parent, typed) orelse unreachable;
    return engineBasePointerStep(Parent, @ptrCast(parent));
}

/// Const mirror of `engineBasePointerStep`; the walk never leaves read-only
/// storage.
fn engineBasePointerConstStep(comptime T: type, instance: *const anyopaque) *const anyopaque {
    if (comptime objects.isEngineObjectClass(T)) return instance;
    const Parent = hierarchy.extendsType(T) orelse @compileError("'" ++ @typeName(T) ++ "' has a malformed Extends declaration.");
    const typed: *const T = @ptrCast(@alignCast(instance));
    const parent = base.basePointerConst(T, Parent, typed) orelse unreachable;
    return engineBasePointerConstStep(Parent, @ptrCast(parent));
}

const base = @import("base.zig");
const hierarchy = @import("hierarchy.zig");
const objects = @import("objects.zig");
