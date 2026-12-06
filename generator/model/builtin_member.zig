pub const Type = union(enum) {
    f32,
    f64,
    i32,
    i64,
    boolean,

    builtin: []const u8,

    pub fn primitiveZig(self: Type) ?[]const u8 {
        return switch (self) {
            .f32 => "f32",
            .f64 => "f64",
            .i32 => "i32",
            .i64 => "i64",
            .boolean => "bool",
            .builtin => null,
        };
    }
};

pub fn classify(meta: []const u8) Type {
    if (std.mem.eql(u8, meta, "float")) return .f32;
    if (std.mem.eql(u8, meta, "double")) return .f64;
    if (std.mem.eql(u8, meta, "int32")) return .i32;
    if (std.mem.eql(u8, meta, "int64")) return .i64;
    if (std.mem.eql(u8, meta, "bool")) return .boolean;
    return .{ .builtin = meta };
}

test "classify covers every bundled builtin_class_member_offsets meta spelling" {
    const Case = struct {
        meta: []const u8,
        primitive: ?[]const u8,
    };
    const cases = [_]Case{
        .{ .meta = "float", .primitive = "f32" },
        .{ .meta = "double", .primitive = "f64" },
        .{ .meta = "int32", .primitive = "i32" },
        .{ .meta = "Vector2", .primitive = null },
        .{ .meta = "Vector2i", .primitive = null },
        .{ .meta = "Vector3", .primitive = null },
        .{ .meta = "Vector4", .primitive = null },
        .{ .meta = "Basis", .primitive = null },
    };

    for (cases) |entry| {
        const member = classify(entry.meta);
        if (entry.primitive) |expected| {
            const primitive = member.primitiveZig() orelse return error.ExpectedPrimitiveMember;
            try std.testing.expectEqualStrings(expected, primitive);
            continue;
        }
        try std.testing.expect(member.primitiveZig() == null);
        switch (member) {
            .builtin => |name| try std.testing.expectEqualStrings(entry.meta, name),
            else => return error.ExpectedBuiltinMember,
        }
    }
}

test "int64 and bool keep their scalar spellings" {
    try std.testing.expectEqualStrings("i64", classify("int64").primitiveZig().?);
    try std.testing.expectEqualStrings("bool", classify("bool").primitiveZig().?);
}

test "unrecognized meta is a builtin name, never a primitive" {
    for ([_][]const u8{ "int16", "not_a_member_type", "vector3" }) |meta| {
        const member = classify(meta);
        try std.testing.expect(member.primitiveZig() == null);
        switch (member) {
            .builtin => |name| try std.testing.expectEqualStrings(meta, name),
            else => return error.ExpectedBuiltinMember,
        }
    }
}

const std = @import("std");
