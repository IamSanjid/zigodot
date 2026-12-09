pub fn isTuple(comptime T: type) bool {
    const info = @typeInfo(T);
    return info == .@"struct" and info.@"struct".is_tuple;
}

pub fn isOpaque(comptime T: type) bool {
    const info = @typeInfo(T);
    return info == .@"opaque";
}

/// if a struct has a field and the size of it is > 0
pub fn isNormalStruct(comptime T: type) bool {
    if (isTuple(T) or isOpaque(T)) return false;
    const info = @typeInfo(T);
    if (info != .@"struct") return false;
    return info.@"struct".field_names.len > 0 and @sizeOf(T) > 0;
}

/// Best-effort namespace detector: a zero-field non-tuple struct.
/// `Extends`/engine-class checks stay with callers that need them.
pub fn isLikelyNamespace(comptime T: type) bool {
    if (isNormalStruct(T) or isTuple(T)) return false;
    const info = @typeInfo(T);
    if (info != .@"struct") return false;
    const struct_info = info.@"struct";
    return struct_info.field_names.len == 0;
}

/// Canonical extension-class name: `GodotClassName` when present, otherwise
/// the exact short Zig type name.
pub fn className(comptime T: type) [:0]const u8 {
    if (@hasDecl(T, "GodotClassName")) return T.GodotClassName;
    const full = @typeName(T);
    const pos = std.mem.lastIndexOfScalar(u8, full, '.') orelse return full;
    return full[pos + 1 ..];
}

pub fn isSelfPtrType(comptime Self: type, comptime T: type) bool {
    return T == *Self or T == *const Self;
}

/// Constness of a single-item pointer to `T`: true for `*const T`, false for
/// `*T`, and null when `Ptr` is any other type.
pub fn ptrConstness(comptime T: type, comptime Ptr: type) ?bool {
    const info = @typeInfo(Ptr);
    if (info != .pointer or info.pointer.size != .one) return null;
    if (info.pointer.child != T) return null;
    return info.pointer.attrs.@"const";
}

pub fn isNormalFunction(comptime function: anytype) bool {
    const MethodT = @TypeOf(function);
    const type_info = @typeInfo(MethodT);
    if (type_info != .@"fn") return false;
    const fn_info = type_info.@"fn";
    if (fn_info.is_generic) return false;
    if (fn_info.return_type == null) return false;
    return true;
}

/// True for `?*T` and `?*const T` pointer optionals.
///
/// Only single-item pointer optionals qualify: optional many-pointers
/// (`?[*]T`, `?[*:0]T`), optional C pointers (`?[*c]T`) and optional slices
/// (`?[]T`) are not single-item pointer optionals.
pub fn isOptionalSingleItemPointer(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .optional => |info| switch (@typeInfo(info.child)) {
            .pointer => |pointer| pointer.size == .one,
            else => false,
        },
        else => false,
    };
}

/// The pointee of a single-item pointer or optional single-item pointer,
/// otherwise null.
pub fn pointerChild(comptime T: type) ?type {
    return switch (@typeInfo(T)) {
        .pointer => |pointer| if (pointer.size == .one) pointer.child else null,
        .optional => |optional| switch (@typeInfo(optional.child)) {
            .pointer => |pointer| if (pointer.size == .one) pointer.child else null,
            else => null,
        },
        else => null,
    };
}

/// True for C pointers (`[*c]T`), the shape translate-c gives raw C spellings.
///
/// Not recursive: an optional C pointer is an optional, not a C pointer.
pub fn isCPointer(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .pointer => |pointer| pointer.size == .c,
        else => false,
    };
}

pub fn UnwrappedType(comptime T: type) type {
    const info = @typeInfo(T);
    return switch (info) {
        .pointer => |p| UnwrappedType(p.child),
        .optional => |o| UnwrappedType(o.child),
        .array => |a| UnwrappedType(a.child),
        .vector => |v| UnwrappedType(v.child),
        else => T,
    };
}

/// Returns a copy of struct type `S` with one extra field appended.
///
/// Used by comptime option chaining (for example `Property(...).Init(...)`).
/// The new field must not already exist. Existing field order, layout, types,
/// and attributes are preserved; the appended field has default attributes.
pub fn AppendStructField(
    comptime S: type,
    comptime field_name: [:0]const u8,
    comptime FieldT: type,
) type {
    const info = @typeInfo(S);
    if (info != .@"struct" or info.@"struct".is_tuple) {
        @compileError("AppendStructField expects a non-tuple struct type, found: " ++ @typeName(S));
    }
    if (@hasField(S, field_name)) {
        @compileError("AppendStructField: '" ++ @typeName(S) ++ "' already has field '" ++ field_name ++ "'");
    }

    const fields = info.@"struct";
    const Attr = std.lang.Type.Struct.FieldAttributes;
    var names: [fields.field_names.len + 1][:0]const u8 = undefined;
    var types: [fields.field_names.len + 1]type = undefined;
    var attrs: [fields.field_names.len + 1]Attr = undefined;

    inline for (fields.field_names, fields.field_types, fields.field_attrs, 0..) |name, F, attr, i| {
        names[i] = name;
        types[i] = F;
        attrs[i] = attr;
    }
    names[fields.field_names.len] = field_name;
    types[fields.field_names.len] = FieldT;
    attrs[fields.field_names.len] = .{};

    return @Struct(fields.layout, fields.backing_integer, &names, &types, &attrs);
}

pub fn isFn(comptime f: anytype) bool {
    const F = @TypeOf(f);
    const info = if (F == type) @typeInfo(f) else @typeInfo(F);
    return info == .@"fn";
}

pub fn FnReturnType(comptime f: anytype) ?type {
    const F = @TypeOf(f);
    const info = if (F == type) @typeInfo(f) else @typeInfo(F);
    if (info != .@"fn") @compileError("Expected a fn but found: " ++ @typeName(@TypeOf(f)));
    return info.@"fn".return_type;
}

pub fn canHoldDecls(comptime F: type) bool {
    return switch (@typeInfo(F)) {
        .@"struct", .@"union", .@"enum", .@"opaque" => true,
        else => false,
    };
}

const std = @import("std");
