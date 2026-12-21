//! Direct ptrcall slot rules. `RefCounted` slots store a `GDExtensionRefPtr`:
//! reads are borrowed for the call, writes need engine-owned reference storage.
//! Builtin slots store the engine value itself; reads alias the slot, writes
//! release the engine-initialized destination and move the result in.
//! Extension-class pointers resolve their Zig instance; every other type uses
//! its canonical ABI representation (see `abi.zig`). No Variant/property logic.

/// Decodes `T` from one ptrcall argument slot. `RefCounted` pointers read the
/// borrowed object reference; extension-class pointers resolve their Zig
/// instance; every other type reads its ABI representation. A null slot decodes
/// as `Variant.nil` or a null optional; a non-optional type is a contract
/// violation.
pub fn decodeDirectPtr(comptime T: type, raw: ?*const anyopaque) T {
    if (raw == null) return nullSlotValue(T);
    if (comptime reflect.objectTarget(T)) |target| {
        if (comptime target.kind == .extension) return decodeExtensionPtr(T, target, raw);
    }
    if (comptime reflect.isRefCountedPointer(T)) return decodeRefCountedPtr(T, raw);
    return abi.readArgument(T, raw);
}

/// The value of a null engine argument slot: `Variant.nil`, a null optional
/// pointer, or an explicit contract failure for any other type.
fn nullSlotValue(comptime T: type) T {
    if (comptime T == builtins.Variant) return builtins.Variant.nil;
    if (comptime reflect.isOptionalSingleItemPointer(T)) return null;
    if (comptime reflect.isCPointer(T)) return null;
    @panic("ptrcall: engine passed a null argument slot for non-optional type " ++ @typeName(T));
}

/// Encodes `T` into one ptrcall return slot. `RefCounted` pointers add the
/// reference the engine-owned slot keeps; extension-class pointers write their
/// engine base; every other type transfers its ABI bytes. A managed, packed, or
/// `Variant` destination is engine-initialized, so release it first to emulate
/// assignment.
pub fn encodeDirectPtr(comptime T: type, value: T, raw: ?*anyopaque) void {
    if (comptime reflect.objectTarget(T)) |target| {
        if (comptime target.kind == .extension) return encodeExtensionPtr(T, target, value, raw);
    }
    if (comptime reflect.isRefCountedPointer(T)) return encodeRefCountedPtr(T, value, raw);
    if (comptime destinationOwnsStorage(T)) {
        const slot: *T = @ptrCast(@alignCast(raw orelse return));
        slot.deinit();
    }
    abi.writeReturn(T, raw, value);
}

/// True when the engine initializes a rendered return slot as an owned builtin
/// or `Variant`, so the assignment emulation must release it first.
fn destinationOwnsStorage(comptime T: type) bool {
    return T == builtins.Variant or bindings.builtins.traits.isManagedBuiltin(T);
}

/// Writes an owned object pointer into an engine-initialized, fresh-null object
/// return slot without taking a new reference: the slot adopts the reference the
/// caller transfers. Only converter results use this; direct raw object results
/// stay borrowed and follow `encodeDirectPtr`'s slot reference rules. An
/// extension class resolves to its engine base; a null optional writes a null
/// object.
pub fn writeOwnedObject(comptime T: type, value: T, raw: ?*anyopaque) void {
    const target = comptime reflect.objectTarget(T) orelse @compileError(
        "writeOwnedObject requires an object pointer, found: " ++ @typeName(T),
    );
    const Class = target.class;
    const Base = reflect.EngineBaseType(Class);
    const object: ?*Base = if (comptime target.optional)
        if (value) |item| reflect.engineBasePointer(Class, item) else null
    else
        reflect.engineBasePointer(Class, value);
    const slot: *?*Base = @ptrCast(@alignCast(raw));
    slot.* = object;
}

/// Reads a `RefCounted` object pointer from a ptrcall slot. The GDExtension ABI
/// stores such slots as `GDExtensionRefPtr` (one pointer), and the engine owns
/// that reference for the duration of the call, so the returned object pointer
/// is borrowed.
fn decodeRefCountedPtr(comptime T: type, raw: ?*const anyopaque) T {
    const ref: interface.ConstRefPtr = @ptrCast(@alignCast(raw));
    const object = dispatcher.dispatch(.ref_get_object, .{ref});

    if (comptime reflect.isOptionalSingleItemPointer(T)) {
        return if (object) |value| @ptrCast(value) else null;
    }
    return @ptrCast(object orelse @panic(
        "Godot passed a null RefCounted object for a non-optional value",
    ));
}

/// Writes a borrowed `RefCounted` object into an engine-owned reference slot,
/// taking the reference the slot owns (`ref_set_object`). Only valid for slots
/// the ABI declares as RefCounted storage; a transferred owned reference is
/// written raw by `writeOwnedObject` without a retain instead.
fn encodeRefCountedPtr(comptime T: type, value: T, raw: ?*anyopaque) void {
    const object: interface.ObjectPtr = if (comptime reflect.isOptionalSingleItemPointer(T))
        if (value) |item| @ptrCast(item) else null
    else
        @ptrCast(value);

    dispatcher.dispatch(.ref_set_object, .{
        @as(interface.RefPtr, @ptrCast(@alignCast(raw))),
        object,
    });
}

fn decodeExtensionPtr(
    comptime T: type,
    comptime target: reflect.ObjectTarget,
    raw: ?*const anyopaque,
) T {
    const Class = target.class;
    const Base = reflect.EngineBaseType(Class);
    const maybe_base: ?*Base = if (comptime reflect.isRefCounted(Class)) blk: {
        const ref: interface.ConstRefPtr = @ptrCast(@alignCast(raw));
        const object = dispatcher.dispatch(.ref_get_object, .{ref});
        break :blk if (object) |value| @ptrCast(value) else null;
    } else abi.readArgument(?*Base, raw);

    const base = maybe_base orelse {
        if (comptime target.optional) return null;
        @panic("Godot passed a null extension object for a non-optional value");
    };
    const instance = base.asInstance(Class) orelse {
        if (comptime target.optional) return null;
        @panic("Godot passed an engine object without the extension instance");
    };
    return @ptrCast(instance);
}

fn encodeExtensionPtr(
    comptime T: type,
    comptime target: reflect.ObjectTarget,
    value: T,
    raw: ?*anyopaque,
) void {
    const Class = target.class;
    const Base = reflect.EngineBaseType(Class);

    if (comptime reflect.isRefCounted(Class)) {
        const object: interface.ObjectPtr = if (comptime target.optional)
            if (value) |item| @ptrCast(reflect.engineBasePointer(Class, item)) else null
        else
            @ptrCast(reflect.engineBasePointer(Class, value));

        dispatcher.dispatch(.ref_set_object, .{
            @as(interface.RefPtr, @ptrCast(@alignCast(raw))),
            object,
        });
        return;
    }

    if (comptime target.optional) {
        const maybe_base: ?*Base = if (value) |item|
            reflect.engineBasePointer(Class, item)
        else
            null;
        abi.writeReturn(?*Base, raw, maybe_base);
        return;
    }
    abi.writeReturn(*Base, raw, reflect.engineBasePointer(Class, value));
}

const bindings = @import("bindings");
const interface = bindings.interface;

const abi = @import("abi.zig");
const builtins = @import("builtins/builtins.zig");
const reflect = @import("reflect/reflect.zig");
const dispatcher = @import("dispatcher.zig");
