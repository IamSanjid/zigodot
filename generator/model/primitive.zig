//! Canonical C primitive rows, one row per name, with independent projections
//! per consumer. `int` is `i32` as a C member but `i64` in a ptrcall slot, and
//! `void` is `anyopaque` as a C type but `void` as an interface alias. Builtin
//! member types totalize a Godot meta spelling: a primitive storage tag, or
//! `.builtin` carrying the meta name itself.

pub const SlotKind = enum {
    int64,
    uint64,
    float64,
    bool8,
};

pub const MemberStorage = enum {
    f32,
    f64,
    i32,
    i64,
    boolean,
};

pub const BuiltinMemberType = union(enum) {
    f32,
    f64,
    i32,
    i64,
    boolean,

    builtin: []const u8,

    pub fn primitiveZig(self: BuiltinMemberType) ?[]const u8 {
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

pub const Row = struct {
    c_name: []const u8,
    c_member_layout: []const u8,
    ptrcall_public_type: []const u8,
    ptrcall_slot: ?SlotKind = null,
    meta_spellings: []const []const u8 = &.{},
    member_storage: ?MemberStorage = null,
    interface_alias: ?[]const u8 = null,
};

pub const rows = [_]Row{
    .{
        .c_name = "bool",
        .c_member_layout = "bool",
        .ptrcall_public_type = "bool",
        .ptrcall_slot = .bool8,
        .meta_spellings = &.{"bool"},
        .member_storage = .boolean,
        .interface_alias = "bool",
    },
    .{
        .c_name = "char",
        .c_member_layout = "u8",
        .ptrcall_public_type = "u8",
        .interface_alias = "u8",
    },
    .{
        .c_name = "double",
        .c_member_layout = "f64",
        .ptrcall_public_type = "f64",
        .meta_spellings = &.{"double"},
        .member_storage = .f64,
        .interface_alias = "f64",
    },
    .{
        .c_name = "float",
        .c_member_layout = "f32",
        .ptrcall_public_type = "f32",
        .ptrcall_slot = .float64,
        .meta_spellings = &.{"float"},
        .member_storage = .f32,
        .interface_alias = "f32",
    },
    .{
        .c_name = "int",
        .c_member_layout = "i32",
        .ptrcall_public_type = "i64",
        .ptrcall_slot = .int64,
    },
    .{
        .c_name = "int8_t",
        .c_member_layout = "i8",
        .ptrcall_public_type = "i8",
        .meta_spellings = &.{"int8"},
        .interface_alias = "i8",
    },
    .{
        .c_name = "int16_t",
        .c_member_layout = "i16",
        .ptrcall_public_type = "i16",
        .meta_spellings = &.{"int16"},
        .interface_alias = "i16",
    },
    .{
        .c_name = "int32_t",
        .c_member_layout = "i32",
        .ptrcall_public_type = "i32",
        .meta_spellings = &.{"int32"},
        .member_storage = .i32,
        .interface_alias = "i32",
    },
    .{
        .c_name = "int64_t",
        .c_member_layout = "i64",
        .ptrcall_public_type = "i64",
        .meta_spellings = &.{"int64"},
        .member_storage = .i64,
        .interface_alias = "i64",
    },
    .{
        .c_name = "uint8_t",
        .c_member_layout = "u8",
        .ptrcall_public_type = "u8",
        .meta_spellings = &.{"uint8"},
        .interface_alias = "u8",
    },
    .{
        .c_name = "uint16_t",
        .c_member_layout = "u16",
        .ptrcall_public_type = "u16",
        .meta_spellings = &.{"uint16"},
        .interface_alias = "u16",
    },
    .{
        .c_name = "uint32_t",
        .c_member_layout = "u32",
        .ptrcall_public_type = "u32",
        .meta_spellings = &.{ "uint32", "char32" },
        .interface_alias = "u32",
    },
    .{
        .c_name = "uint64_t",
        .c_member_layout = "u64",
        .ptrcall_public_type = "u64",
        .ptrcall_slot = .uint64,
        .meta_spellings = &.{"uint64"},
        .interface_alias = "u64",
    },
    .{
        .c_name = "uintptr_t",
        .c_member_layout = "usize",
        .ptrcall_public_type = "usize",
    },
    .{
        .c_name = "void",
        .c_member_layout = "anyopaque",
        .ptrcall_public_type = "anyopaque",
        .interface_alias = "void",
    },
};

pub fn row(c_name: []const u8) ?Row {
    for (rows) |entry| {
        if (std.mem.eql(u8, entry.c_name, c_name)) return entry;
    }
    return null;
}

pub fn cMemberLayout(c_name: []const u8) ?[]const u8 {
    return if (row(c_name)) |entry| entry.c_member_layout else null;
}

pub fn ptrcallPublicType(c_name: []const u8) ?[]const u8 {
    return if (row(c_name)) |entry| entry.ptrcall_public_type else null;
}

pub fn ptrcallSlot(c_name: []const u8) ?SlotKind {
    return if (row(c_name)) |entry| entry.ptrcall_slot else null;
}

pub fn ptrcallPublicTypeForMeta(meta: []const u8) ?[]const u8 {
    for (rows) |entry| {
        for (entry.meta_spellings) |name| {
            if (std.mem.eql(u8, name, meta)) return entry.ptrcall_public_type;
        }
    }
    return null;
}

pub fn memberStorage(meta: []const u8) ?MemberStorage {
    for (rows) |entry| {
        for (entry.meta_spellings) |name| {
            if (std.mem.eql(u8, name, meta)) return entry.member_storage;
        }
    }
    return null;
}

pub fn builtinMemberType(meta: []const u8) BuiltinMemberType {
    const storage = memberStorage(meta) orelse return .{ .builtin = meta };
    return switch (storage) {
        .f32 => .f32,
        .f64 => .f64,
        .i32 => .i32,
        .i64 => .i64,
        .boolean => .boolean,
    };
}

pub fn interfaceAlias(c_name: []const u8) ?[]const u8 {
    return if (row(c_name)) |entry| entry.interface_alias else null;
}

test "each projection keeps its own policy for the shared rows" {
    try std.testing.expectEqualStrings("i32", cMemberLayout("int").?);
    try std.testing.expectEqualStrings("i64", ptrcallPublicType("int").?);
    try std.testing.expectEqual(SlotKind.int64, ptrcallSlot("int").?);
    try std.testing.expectEqualStrings("anyopaque", cMemberLayout("void").?);
    try std.testing.expectEqualStrings("void", interfaceAlias("void").?);
    try std.testing.expect(interfaceAlias("int") == null);

    try std.testing.expectEqual(MemberStorage.i32, memberStorage("int32").?);
    try std.testing.expect(memberStorage("int16") == null);
    try std.testing.expectEqualStrings("u32", ptrcallPublicTypeForMeta("char32").?);
    try std.testing.expect(ptrcallPublicTypeForMeta("Vector2") == null);
}

test "builtinMemberType covers every bundled builtin_class_member_offsets meta spelling" {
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
        const member = builtinMemberType(entry.meta);
        if (entry.primitive) |expected| {
            const zig = member.primitiveZig() orelse return error.ExpectedPrimitiveMember;
            try std.testing.expectEqualStrings(expected, zig);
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
    try std.testing.expectEqualStrings("i64", builtinMemberType("int64").primitiveZig().?);
    try std.testing.expectEqualStrings("bool", builtinMemberType("bool").primitiveZig().?);
}

test "unrecognized meta is a builtin name, never a primitive" {
    for ([_][]const u8{ "int16", "not_a_member_type", "vector3" }) |meta| {
        const member = builtinMemberType(meta);
        try std.testing.expect(member.primitiveZig() == null);
        switch (member) {
            .builtin => |name| try std.testing.expectEqualStrings(meta, name),
            else => return error.ExpectedBuiltinMember,
        }
    }
}

const std = @import("std");
