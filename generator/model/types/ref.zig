//! Semantic identity of a resolved type: the union interned by
//! `semantic_types.zig` and carried by every plan type use. No spelling,
//! import, or ABI slot facts.

pub const IntMeta = enum {
    default,
    int8,
    uint8,
    int16,
    uint16,
    int32,
    uint32,
    int64,
    uint64,
    char32,

    pub fn fromString(raw: ?[]const u8) IntMeta {
        const value = raw orelse return .default;
        return std.meta.stringToEnum(IntMeta, value) orelse .default;
    }
};

pub const FloatMeta = enum {
    real,

    double,

    pub fn fromString(raw: ?[]const u8) FloatMeta {
        const value = raw orelse return .real;
        if (std.mem.eql(u8, value, "double")) return .double;
        return .real;
    }
};

pub const EnumInfo = struct {
    owner: ?[]const u8 = null,

    name: []const u8,

    bitfield: bool = false,

    bitfield_bits: u8 = 32,
};

pub const ClassRef = struct {
    name: []const u8,

    nullable: bool,
};

/// Primitive categories that carry one canonical ptrcall scalar.
pub const Primitive = enum { integer, boolean, float };

pub const TypeRef = union(enum) {
    void,
    boolean,
    integer,
    floatValue,
    variant,

    builtin: []const u8,

    typed_array: []const u8,

    typed_dictionary: []const u8,
    enum_ref: EnumInfo,
    class_ptr: ClassRef,

    native_ptr: []const u8,

    native_structure: []const u8,

    native_primitive: []const u8,

    object_id,

    primitive_ptr: []const u8,

    /// Raw C pointer spelling; the Zig spelling is derived per scope. The raw
    /// text is the semantic identity.
    c_ptr: []const u8,

    pub fn isVoid(self: TypeRef) bool {
        return switch (self) {
            .void => true,
            else => false,
        };
    }

    pub fn isVariant(self: TypeRef) bool {
        return switch (self) {
            .variant => true,
            else => false,
        };
    }

    pub fn isClassPtr(self: TypeRef) bool {
        return switch (self) {
            .class_ptr => true,
            else => false,
        };
    }

    /// The primitive category that carries a canonical ptrcall scalar.
    pub fn primitive(self: TypeRef) ?Primitive {
        return switch (self) {
            .integer => .integer,
            .boolean => .boolean,
            .floatValue => .float,
            else => null,
        };
    }

    pub fn builtinName(self: TypeRef) ?[]const u8 {
        return switch (self) {
            .builtin => |name| name,
            .typed_array => "Array",
            .typed_dictionary => "Dictionary",
            else => null,
        };
    }
};

pub fn hashInto(hasher: *std.hash.Wyhash, ref: TypeRef) void {
    hasher.update(&.{@backingInt(std.meta.activeTag(ref))});
    switch (ref) {
        .void, .boolean, .integer, .floatValue, .variant => {},
        .builtin => |name| hashStringInto(hasher, name),
        .typed_array => |element| hashStringInto(hasher, element),
        .typed_dictionary => |element| hashStringInto(hasher, element),
        .enum_ref => |info| {
            hashOptionalStringInto(hasher, info.owner);
            hashStringInto(hasher, info.name);
            hasher.update(&.{@as(u8, @intFromBool(info.bitfield))});
            hasher.update(&.{info.bitfield_bits});
        },
        .class_ptr => |info| {
            hashStringInto(hasher, info.name);
            hasher.update(&.{@as(u8, @intFromBool(info.nullable))});
        },
        .native_ptr => |name| hashStringInto(hasher, name),
        .native_structure => |name| hashStringInto(hasher, name),
        .native_primitive => |spelling| hashStringInto(hasher, spelling),
        .object_id => {},
        .primitive_ptr => |name| hashStringInto(hasher, name),
        .c_ptr => |spelling| hashStringInto(hasher, spelling),
    }
}

pub fn eql(a: TypeRef, b: TypeRef) bool {
    if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
    return switch (a) {
        .void, .boolean, .integer, .floatValue, .variant => true,
        .builtin => |name| std.mem.eql(u8, name, b.builtin),
        .typed_array => |element| std.mem.eql(u8, element, b.typed_array),
        .typed_dictionary => |element| std.mem.eql(u8, element, b.typed_dictionary),
        .enum_ref => |info| {
            const other = b.enum_ref;
            return info.bitfield == other.bitfield and
                info.bitfield_bits == other.bitfield_bits and
                std.mem.eql(u8, info.name, other.name) and
                eqlOptionalString(info.owner, other.owner);
        },
        .class_ptr => |info| info.nullable == b.class_ptr.nullable and
            std.mem.eql(u8, info.name, b.class_ptr.name),
        .native_ptr => |name| std.mem.eql(u8, name, b.native_ptr),
        .native_structure => |name| std.mem.eql(u8, name, b.native_structure),
        .native_primitive => |spelling| std.mem.eql(u8, spelling, b.native_primitive),
        .object_id => true,
        .primitive_ptr => |name| std.mem.eql(u8, name, b.primitive_ptr),
        .c_ptr => |spelling| std.mem.eql(u8, spelling, b.c_ptr),
    };
}

fn hashStringInto(hasher: *std.hash.Wyhash, text: []const u8) void {
    const length: u64 = text.len;
    hasher.update(std.mem.asBytes(&length));
    hasher.update(text);
}

fn hashOptionalStringInto(hasher: *std.hash.Wyhash, text: ?[]const u8) void {
    if (text) |value| {
        hasher.update(&.{1});
        hashStringInto(hasher, value);
    } else {
        hasher.update(&.{0});
    }
}

fn eqlOptionalString(a: ?[]const u8, b: ?[]const u8) bool {
    const left = a orelse return b == null;
    const right = b orelse return false;
    return std.mem.eql(u8, left, right);
}

test "TypeRef tags and payloads" {
    const refs = [_]TypeRef{
        .void,
        .boolean,
        .integer,
        .floatValue,
        .variant,
        .{ .builtin = "Vector2" },
        .{ .typed_array = "Node2D" },
        .{ .typed_dictionary = "StringName;Variant" },
        .{ .enum_ref = .{ .owner = "Node", .name = "Mode" } },
        .{ .enum_ref = .{ .owner = null, .name = "MouseButtonMask", .bitfield = true, .bitfield_bits = 64 } },
        .{ .class_ptr = .{ .name = "Node", .nullable = true } },
        .{ .native_ptr = "AudioFrame" },
        .{ .native_structure = "GDExtensionInterface" },
        .{ .native_primitive = "u64" },
        .object_id,
        .{ .primitive_ptr = "uint8_t" },
        .{ .c_ptr = "const uint8_t **" },
    };
    const expected_tags = [_]std.meta.Tag(TypeRef){
        .void,
        .boolean,
        .integer,
        .floatValue,
        .variant,
        .builtin,
        .typed_array,
        .typed_dictionary,
        .enum_ref,
        .enum_ref,
        .class_ptr,
        .native_ptr,
        .native_structure,
        .native_primitive,
        .object_id,
        .primitive_ptr,
        .c_ptr,
    };
    for (refs, expected_tags) |ref, expected| {
        try std.testing.expectEqual(expected, std.meta.activeTag(ref));
    }

    try std.testing.expectEqualStrings("Vector2", refs[5].builtin);
    try std.testing.expectEqualStrings("Node2D", refs[6].typed_array);
    try std.testing.expectEqualStrings("StringName;Variant", refs[7].typed_dictionary);

    const class_enum = refs[8].enum_ref;
    try std.testing.expectEqualStrings("Node", class_enum.owner.?);
    try std.testing.expectEqualStrings("Mode", class_enum.name);
    try std.testing.expect(!class_enum.bitfield);
    try std.testing.expectEqual(@as(u8, 32), class_enum.bitfield_bits);

    const global_bitfield = refs[9].enum_ref;
    try std.testing.expect(global_bitfield.owner == null);
    try std.testing.expectEqualStrings("MouseButtonMask", global_bitfield.name);
    try std.testing.expect(global_bitfield.bitfield);
    try std.testing.expectEqual(@as(u8, 64), global_bitfield.bitfield_bits);

    try std.testing.expectEqualStrings("Node", refs[10].class_ptr.name);
    try std.testing.expect(refs[10].class_ptr.nullable);
    try std.testing.expectEqualStrings("AudioFrame", refs[11].native_ptr);
    try std.testing.expectEqualStrings("GDExtensionInterface", refs[12].native_structure);
    try std.testing.expectEqualStrings("u64", refs[13].native_primitive);
    try std.testing.expectEqualStrings("uint8_t", refs[15].primitive_ptr);
    try std.testing.expectEqualStrings("const uint8_t **", refs[16].c_ptr);
}

test "EnumInfo and ClassRef defaults" {
    const enum_info: EnumInfo = .{ .name = "Error" };
    try std.testing.expect(enum_info.owner == null);
    try std.testing.expect(!enum_info.bitfield);
    try std.testing.expectEqual(@as(u8, 32), enum_info.bitfield_bits);

    const class_ref: ClassRef = .{ .name = "Resource", .nullable = false };
    try std.testing.expectEqualStrings("Resource", class_ref.name);
    try std.testing.expect(!class_ref.nullable);
}

test "TypeRef semantic helpers" {
    const void_ref: TypeRef = .void;
    try std.testing.expect(void_ref.isVoid());
    try std.testing.expect(!void_ref.isVariant());
    try std.testing.expect(void_ref.builtinName() == null);

    const variant_ref: TypeRef = .variant;
    try std.testing.expect(variant_ref.isVariant());
    try std.testing.expect(!variant_ref.isVoid());
    try std.testing.expect(variant_ref.builtinName() == null);

    const class_ref: TypeRef = .{ .class_ptr = .{ .name = "Node", .nullable = false } };
    try std.testing.expect(class_ref.isClassPtr());
    try std.testing.expect(!class_ref.isVoid());
    try std.testing.expect(!void_ref.isClassPtr());

    const builtin_ref: TypeRef = .{ .builtin = "Vector3" };
    try std.testing.expectEqualStrings("Vector3", builtin_ref.builtinName().?);
    const array_ref: TypeRef = .{ .typed_array = "Node" };
    try std.testing.expectEqualStrings("Array", array_ref.builtinName().?);
    const dictionary_ref: TypeRef = .{ .typed_dictionary = "String;Variant" };
    try std.testing.expectEqualStrings("Dictionary", dictionary_ref.builtinName().?);
    const int_ref: TypeRef = .integer;
    try std.testing.expect(int_ref.builtinName() == null);
}

test "int meta classification" {
    const cases = [_]struct { raw: ?[]const u8, meta: IntMeta }{
        .{ .raw = null, .meta = .default },
        .{ .raw = "", .meta = .default },
        .{ .raw = "required", .meta = .default },
        .{ .raw = "int8", .meta = .int8 },
        .{ .raw = "uint8", .meta = .uint8 },
        .{ .raw = "int16", .meta = .int16 },
        .{ .raw = "uint16", .meta = .uint16 },
        .{ .raw = "int32", .meta = .int32 },
        .{ .raw = "uint32", .meta = .uint32 },
        .{ .raw = "int64", .meta = .int64 },
        .{ .raw = "uint64", .meta = .uint64 },
        .{ .raw = "char32", .meta = .char32 },
    };
    for (cases) |case| {
        try std.testing.expectEqual(case.meta, IntMeta.fromString(case.raw));
    }
}

test "float meta classification" {
    const cases = [_]struct { raw: ?[]const u8, meta: FloatMeta }{
        .{ .raw = null, .meta = .real },
        .{ .raw = "", .meta = .real },
        .{ .raw = "float", .meta = .real },
        .{ .raw = "real", .meta = .real },
        .{ .raw = "double", .meta = .double },
        .{ .raw = "required", .meta = .real },
    };
    for (cases) |case| {
        try std.testing.expectEqual(case.meta, FloatMeta.fromString(case.raw));
    }
}

const std = @import("std");
