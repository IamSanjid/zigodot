pub const SlotKind = primitive_table.SlotKind;

pub const Scalar = struct {
    slot: SlotKind,
    public_type: []const u8,
};

pub const Conversion = struct {
    prefix: []const u8,
    suffix: []const u8,
};

pub fn scalar(raw: []const u8, meta: ?[]const u8, real_name: []const u8) ?Scalar {
    const spelling = type_rules.split(raw);
    if (spelling.pointer_depth != 0) return null;
    return switch (spelling.base) {
        .int => .{
            .slot = if (type_ref.IntMeta.fromString(meta) == .uint64)
                primitive_table.ptrcallSlot("uint64_t").?
            else
                primitive_table.ptrcallSlot("int").?,
            .public_type = intPublicTypeName(meta),
        },
        .boolean => .{
            .slot = primitive_table.ptrcallSlot("bool").?,
            .public_type = primitive_table.ptrcallPublicType("bool").?,
        },
        .float => .{
            .slot = primitive_table.ptrcallSlot("float").?,
            .public_type = floatPublicTypeName(meta, real_name),
        },
        else => null,
    };
}

pub fn utilityScalar(raw: []const u8, real_name: []const u8) ?Scalar {
    var value = scalar(raw, null, real_name) orelse return null;
    if (value.slot == .float64) value.public_type = "f64";
    return value;
}

/// Whether `zig` is a public integer spelling: `iN` or `uN` with at least one
/// digit.
pub fn isIntegerSpelling(zig: []const u8) bool {
    if (zig.len < 2) return false;
    if (zig[0] != 'i' and zig[0] != 'u') return false;
    for (zig[1..]) |c| switch (c) {
        '0'...'9' => {},
        else => return false,
    };
    return true;
}

const float_spellings = std.StaticStringMap(void).initComptime(.{
    .{ "f128", {} },
    .{ "f16", {} },
    .{ "f32", {} },
    .{ "f64", {} },
    .{ "f80", {} },
});

/// Whether `zig` is a public float spelling: `f16`, `f32`, `f64`, `f80`, or
/// `f128`.
pub fn isFloatSpelling(zig: []const u8) bool {
    return float_spellings.has(zig);
}

pub fn intPublicTypeName(meta: ?[]const u8) []const u8 {
    const value = type_ref.IntMeta.fromString(meta);
    if (value == .default) return primitive_table.ptrcallPublicType("int").?;
    return primitive_table.ptrcallPublicTypeForMeta(@tagName(value)).?;
}

pub fn floatPublicTypeName(meta: ?[]const u8, real_name: []const u8) []const u8 {
    return switch (type_ref.FloatMeta.fromString(meta)) {
        .real => real_name,
        .double => primitive_table.ptrcallPublicTypeForMeta("double").?,
    };
}

pub fn slotTypeName(kind: SlotKind) []const u8 {
    return switch (kind) {
        .int64 => "i64",
        .uint64 => "u64",
        .float64 => "f64",
        .bool8 => "u8",
    };
}

pub fn argumentConversion(value: Scalar) ?Conversion {
    return switch (value.slot) {
        .int64 => if (std.mem.eql(u8, value.public_type, "i64"))
            null
        else
            .{ .prefix = "@intCast(", .suffix = ")" },
        .uint64 => if (std.mem.eql(u8, value.public_type, "u64"))
            null
        else
            .{ .prefix = "@intCast(", .suffix = ")" },
        .float64 => if (std.mem.eql(u8, value.public_type, "f64"))
            null
        else
            .{ .prefix = "@floatCast(", .suffix = ")" },
        .bool8 => .{ .prefix = "@intFromBool(", .suffix = ")" },
    };
}

pub fn returnConversion(value: Scalar) ?Conversion {
    return switch (value.slot) {
        .int64 => if (std.mem.eql(u8, value.public_type, "i64"))
            null
        else
            .{ .prefix = "@intCast(", .suffix = ")" },
        .uint64 => if (std.mem.eql(u8, value.public_type, "u64"))
            null
        else
            .{ .prefix = "@intCast(", .suffix = ")" },
        .float64 => if (std.mem.eql(u8, value.public_type, "f64"))
            null
        else
            .{ .prefix = "@floatCast(", .suffix = ")" },
        .bool8 => .{ .prefix = "(", .suffix = " != 0)" },
    };
}

test "scalar classification and public scalar types" {
    const int_cases = [_]struct { meta: ?[]const u8, slot: SlotKind, public: []const u8 }{
        .{ .meta = null, .slot = .int64, .public = "i64" },
        .{ .meta = "", .slot = .int64, .public = "i64" },
        .{ .meta = "required", .slot = .int64, .public = "i64" },
        .{ .meta = "int8", .slot = .int64, .public = "i8" },
        .{ .meta = "uint8", .slot = .int64, .public = "u8" },
        .{ .meta = "int16", .slot = .int64, .public = "i16" },
        .{ .meta = "uint16", .slot = .int64, .public = "u16" },
        .{ .meta = "int32", .slot = .int64, .public = "i32" },
        .{ .meta = "uint32", .slot = .int64, .public = "u32" },
        .{ .meta = "int64", .slot = .int64, .public = "i64" },
        .{ .meta = "uint64", .slot = .uint64, .public = "u64" },
        .{ .meta = "char32", .slot = .int64, .public = "u32" },
    };
    for (int_cases) |case| {
        const value = scalar("int", case.meta, "f32").?;
        try std.testing.expectEqual(case.slot, value.slot);
        try std.testing.expectEqualStrings(case.public, value.public_type);
        try std.testing.expectEqualStrings(case.public, intPublicTypeName(case.meta));
    }

    const float_cases = [_]struct { meta: ?[]const u8, real: []const u8, public: []const u8 }{
        .{ .meta = null, .real = "f32", .public = "f32" },
        .{ .meta = null, .real = "f64", .public = "f64" },
        .{ .meta = "float", .real = "f64", .public = "f64" },
        .{ .meta = "required", .real = "f32", .public = "f32" },
        .{ .meta = "double", .real = "f32", .public = "f64" },
    };
    for (float_cases) |case| {
        const value = scalar("float", case.meta, case.real).?;
        try std.testing.expectEqual(SlotKind.float64, value.slot);
        try std.testing.expectEqualStrings(case.public, value.public_type);
        try std.testing.expectEqualStrings(case.public, floatPublicTypeName(case.meta, case.real));
    }

    const bool_value = scalar("bool", null, "f32").?;
    try std.testing.expectEqual(SlotKind.bool8, bool_value.slot);
    try std.testing.expectEqualStrings("bool", bool_value.public_type);

    try std.testing.expect(scalar("void", null, "f32") == null);
    try std.testing.expect(scalar("Nil", null, "f32") == null);
    try std.testing.expect(scalar("Variant", null, "f32") == null);
    try std.testing.expect(scalar("Vector2", null, "f32") == null);
    try std.testing.expect(scalar("int32_t", null, "f32") == null);
    try std.testing.expect(scalar("enum::Node.Mode", null, "f32") == null);
    try std.testing.expect(scalar("float*", null, "f32") == null);
    try std.testing.expect(scalar("const int*", null, "f32") == null);
}

test "utility scalar public types" {
    const sin_value = utilityScalar("float", "f32").?;
    try std.testing.expectEqual(SlotKind.float64, sin_value.slot);
    try std.testing.expectEqualStrings("f64", sin_value.public_type);

    const int_value = utilityScalar("int", "f32").?;
    try std.testing.expectEqual(SlotKind.int64, int_value.slot);
    try std.testing.expectEqualStrings("i64", int_value.public_type);

    try std.testing.expect(utilityScalar("Vector2", "f32") == null);
}

test "slot conversions" {
    try std.testing.expect(argumentConversion(scalar("int", null, "f32").?) == null);
    try std.testing.expect(argumentConversion(scalar("int", "int64", "f32").?) == null);
    try std.testing.expect(argumentConversion(scalar("int", "uint64", "f32").?) == null);
    try std.testing.expect(argumentConversion(scalar("float", "double", "f32").?) == null);
    try std.testing.expect(argumentConversion(scalar("float", null, "f64").?) == null);

    const int32_to_slot = argumentConversion(scalar("int", "int32", "f32").?) orelse return error.MissingConversion;
    try std.testing.expectEqualStrings("@intCast(", int32_to_slot.prefix);
    try std.testing.expectEqualStrings(")", int32_to_slot.suffix);

    const char32_to_slot = argumentConversion(scalar("int", "char32", "f32").?) orelse return error.MissingConversion;
    try std.testing.expectEqualStrings("@intCast(", char32_to_slot.prefix);

    const float_to_slot = argumentConversion(scalar("float", null, "f32").?) orelse return error.MissingConversion;
    try std.testing.expectEqualStrings("@floatCast(", float_to_slot.prefix);
    try std.testing.expectEqualStrings(")", float_to_slot.suffix);

    const bool_to_slot = argumentConversion(scalar("bool", null, "f32").?) orelse return error.MissingConversion;
    try std.testing.expectEqualStrings("@intFromBool(", bool_to_slot.prefix);

    try std.testing.expect(returnConversion(scalar("int", "int64", "f32").?) == null);
    try std.testing.expect(returnConversion(scalar("int", "uint64", "f32").?) == null);

    const slot_to_int32 = returnConversion(scalar("int", "int32", "f32").?) orelse return error.MissingConversion;
    try std.testing.expectEqualStrings("@intCast(", slot_to_int32.prefix);

    const slot_to_char32 = returnConversion(scalar("int", "char32", "f32").?) orelse return error.MissingConversion;
    try std.testing.expectEqualStrings("@intCast(", slot_to_char32.prefix);

    const slot_to_float = returnConversion(scalar("float", null, "f32").?) orelse return error.MissingConversion;
    try std.testing.expectEqualStrings("@floatCast(", slot_to_float.prefix);
    try std.testing.expect(returnConversion(scalar("float", "double", "f32").?) == null);

    const slot_to_bool = returnConversion(scalar("bool", null, "f32").?) orelse return error.MissingConversion;
    try std.testing.expectEqualStrings("(", slot_to_bool.prefix);
    try std.testing.expectEqualStrings(" != 0)", slot_to_bool.suffix);
}

const std = @import("std");

const primitive_table = @import("primitive.zig");
const type_ref = @import("types/ref.zig");
const type_rules = @import("types/rules.zig");
