pub fn supportsFixedArgument(resolved: type_resolver.ResolvedType) bool {
    return switch (resolved.ref) {
        .variant,
        .class_ptr,
        .integer,
        .floatValue,
        .boolean,
        .primitive_ptr,
        .c_ptr,
        .enum_ref,
        => true,
        .builtin => |name| isSupportedInlineBuiltin(name),

        .typed_array, .typed_dictionary => true,

        .native_ptr, .native_structure, .native_primitive, .object_id, .void => false,
    };
}

fn isSupportedInlineBuiltin(api_name: []const u8) bool {
    const supported = [_][]const u8{
        "String",
        "StringName",
        "NodePath",
        "RID",
        "Callable",
        "Signal",
        "Array",
        "Dictionary",
        "Vector2",
        "Vector2i",
        "Vector3",
        "Vector3i",
        "Vector4",
        "Vector4i",
        "Rect2",
        "Rect2i",
        "Plane",
        "Quaternion",
        "Color",
    };
    for (supported) |name_supported| {
        if (std.mem.eql(u8, api_name, name_supported)) return true;
    }
    return false;
}

test "raw fixed-argument support classification" {
    try std.testing.expect(supportsFixedArgument(.{ .ref = .integer, .zig = "i64" }));
    try std.testing.expect(supportsFixedArgument(.{ .ref = .boolean, .zig = "bool" }));
    try std.testing.expect(supportsFixedArgument(.{
        .ref = .{ .primitive_ptr = "uint8_t" },
        .zig = "*u8",
    }));
    try std.testing.expect(supportsFixedArgument(.{
        .ref = .{ .class_ptr = .{ .name = "Node", .nullable = false } },
        .zig = "*Node",
    }));
    try std.testing.expect(supportsFixedArgument(.{ .ref = .variant, .zig = "Variant" }));
    try std.testing.expect(supportsFixedArgument(.{
        .ref = .{ .enum_ref = .{ .name = "Error" } },
        .zig = "enums.Error",
    }));
    try std.testing.expect(supportsFixedArgument(.{ .ref = .{ .builtin = "String" }, .zig = "builtins.String" }));
    try std.testing.expect(supportsFixedArgument(.{ .ref = .{ .builtin = "Color" }, .zig = "Color" }));
    try std.testing.expect(supportsFixedArgument(.{
        .ref = .{ .typed_array = "Node" },
        .zig = "builtins.Array",
    }));
    try std.testing.expect(supportsFixedArgument(.{
        .ref = .{ .typed_dictionary = "String;Variant" },
        .zig = "builtins.Dictionary",
    }));
    try std.testing.expect(!supportsFixedArgument(.{
        .ref = .{ .builtin = "Transform2D" },
        .zig = "builtins.Transform2D",
    }));
    try std.testing.expect(!supportsFixedArgument(.{
        .ref = .{ .builtin = "PackedByteArray" },
        .zig = "builtins.PackedByteArray",
    }));
    try std.testing.expect(!supportsFixedArgument(.{
        .ref = .{ .native_ptr = "Native" },
        .zig = "*Native",
    }));
    try std.testing.expect(!supportsFixedArgument(.{ .ref = .void, .zig = "void" }));
}

const std = @import("std");

const model = @import("../model.zig");
const type_resolver = model.types.resolver;
