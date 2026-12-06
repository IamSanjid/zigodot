pub fn emit(
    arena: Allocator,
    writer: *Io.Writer,
    planned: interface_plan.Enum,
    extra_code: []const u8,
) !void {
    try common.writeDeprecated(writer, planned.header.deprecated, 0, 3);
    try common.writeDesc(writer, planned.header.description, 0, 3);

    if (planned.is_bitfield) {
        try emitBitfield(arena, writer, planned.zig_name, planned.header.name, planned.values, extra_code);
    } else {
        try emitPlain(writer, planned.zig_name, planned.header.name, planned.values, extra_code);
    }
}

fn emitPlain(
    writer: *Io.Writer,
    zig_name: []const u8,
    raw_name: []const u8,
    values: []const interface_plan.EnumValue,
    extra_code: []const u8,
) !void {
    const prefix_len = enum_utils.commonPrefixLen(values);

    try writer.print("pub const {s} = enum(gdi.{s}) {{\n", .{ zig_name, raw_name });

    var alias_count: usize = 0;
    for (values, 0..) |value, index| {
        if (isDuplicate(values, index)) {
            alias_count += 1;
            continue;
        }

        const variant = enum_utils.variantName(value.name, prefix_len);
        try common.writeDesc(writer, value.description, 4, 3);
        try writer.writeAll("    ");
        try common.writeEnumVariant(writer, variant);
        try writer.print(" = {d},\n", .{value.value});
    }

    if (alias_count != 0) try writer.writeAll("\n");
    for (values, 0..) |value, index| {
        if (!isDuplicate(values, index)) continue;

        const variant = enum_utils.variantName(value.name, prefix_len);
        try common.writeDesc(writer, value.description, 4, 3);
        try writer.writeAll("    pub const ");
        try common.writeEnumVariant(writer, variant);
        try writer.print(": @This() = @fromBackingInt(@intCast({d}));\n", .{value.value});
    }

    try writeExtra(writer, extra_code);
    try writer.writeAll("};\n");
}

const Bit = struct {
    pos: u6,

    index: usize,
};

fn emitBitfield(
    arena: Allocator,
    writer: *Io.Writer,
    zig_name: []const u8,
    raw_name: []const u8,
    values: []const interface_plan.EnumValue,
    extra_code: []const u8,
) !void {
    const prefix_len = enum_utils.commonPrefixLen(values);

    const bits = try arena.alloc(Bit, values.len);
    defer arena.free(bits);

    var bit_count: usize = 0;
    var seen: u64 = 0;
    var has_alias = false;
    for (values, 0..) |value, index| {
        const unsigned: u64 = @intCast(value.value);
        if (unsigned != 0 and std.math.isPowerOfTwo(unsigned) and (seen & unsigned) == 0) {
            const pos: u6 = @intCast(@ctz(unsigned));
            seen |= unsigned;
            bits[bit_count] = .{ .pos = pos, .index = index };
            bit_count += 1;
        } else {
            has_alias = true;
        }
    }
    std.mem.sort(Bit, bits[0..bit_count], {}, bitLessThan);

    try writer.print("pub const {s} = bitpack struct(gdi.{s}) {{\n", .{ zig_name, raw_name });

    var next: u7 = 0;
    var pad_index: usize = 0;
    for (bits[0..bit_count]) |bit| {
        const value = values[bit.index];
        if (bit.pos > next) {
            try writer.print("    _pad{d}: u{d} = 0,\n", .{ pad_index, bit.pos - next });
            pad_index += 1;
        }
        try common.writeDesc(writer, value.description, 4, 3);
        try writer.writeAll("    ");
        try common.writeEnumVariant(writer, enum_utils.variantName(value.name, prefix_len));
        try writer.writeAll(": bool = false,\n");
        next = @as(u7, bit.pos) + 1;
    }
    if (next < 64) {
        try writer.print("    _pad{d}: @Int(.unsigned, @bitSizeOf(gdi.{s}) - {d}) = 0,\n", .{ pad_index, raw_name, next });
    }

    if (has_alias) try writer.writeAll("\n");
    var alias_seen: u64 = 0;
    for (values) |value| {
        const unsigned: u64 = @intCast(value.value);
        const is_field = unsigned != 0 and std.math.isPowerOfTwo(unsigned) and (alias_seen & unsigned) == 0;
        if (is_field) {
            alias_seen |= unsigned;
            continue;
        }

        try common.writeDesc(writer, value.description, 4, 3);
        try writer.writeAll("    pub const ");
        try common.writeEnumVariant(writer, enum_utils.variantName(value.name, prefix_len));
        try writer.print(": @This() = @bitCast(gdi.{s});\n", .{value.name});
    }

    try writeExtra(writer, extra_code);
    try writer.writeAll("};\n");
}

fn writeExtra(writer: *Io.Writer, extra_code: []const u8) !void {
    if (extra_code.len == 0) return;
    try writer.writeAll("\n");
    try custom.writeIndented(writer, extra_code, 4);
}

fn bitLessThan(_: void, a: Bit, b: Bit) bool {
    return a.pos < b.pos;
}

fn isDuplicate(values: []const interface_plan.EnumValue, index: usize) bool {
    for (values[0..index]) |previous| {
        if (previous.value == values[index].value) return true;
    }
    return false;
}

test "plain enums keep aliases for duplicate values" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const values = [_]interface_plan.EnumValue{
        .{ .name = "GDEXTENSION_CALL_OK", .value = 0 },
        .{ .name = "GDEXTENSION_CALL_ERROR_INVALID_METHOD", .value = 1, .description = &.{"Bad method."} },
        .{ .name = "GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT", .value = 2 },
        .{ .name = "GDEXTENSION_CALL_ERROR_ALIAS", .value = 2 },
    };
    const planned: interface_plan.Enum = .{
        .header = .{ .name = "GDExtensionCallErrorType" },
        .zig_name = "CallErrorType",
        .is_bitfield = false,
        .values = &values,
    };

    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try emit(arena_state.allocator(), &aw.writer, planned, "");

    try std.testing.expectEqualStrings(
        \\pub const CallErrorType = enum(gdi.GDExtensionCallErrorType) {
        \\    ok = 0,
        \\    /// Bad method.
        \\    invalid_method = 1,
        \\    invalid_argument = 2,
        \\
        \\    pub const alias: @This() = @fromBackingInt(@intCast(2));
        \\};
        \\
    , aw.writer.buffered());
}

test "interface enums append extension code before the closing brace" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const values = [_]interface_plan.EnumValue{
        .{ .name = "GDEXTENSION_CALL_OK", .value = 0 },
        .{ .name = "GDEXTENSION_CALL_ERROR", .value = 1 },
    };
    const planned: interface_plan.Enum = .{
        .header = .{ .name = "GDExtensionCallErrorType" },
        .zig_name = "CallErrorType",
        .is_bitfield = false,
        .values = &values,
    };

    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try emit(arena_state.allocator(), &aw.writer, planned,
        \\/// Preset value.
        \\pub const preset: @This() = @fromBackingInt(@intCast(0));
        \\
    );

    try std.testing.expect(std.mem.endsWith(u8, aw.writer.buffered(),
        \\    /// Preset value.
        \\    pub const preset: @This() = @fromBackingInt(@intCast(0));
        \\};
        \\
    ));
}

test "bitfields pad gaps and expose aliases" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const values = [_]interface_plan.EnumValue{
        .{ .name = "GDEXTENSION_METHOD_FLAG_NORMAL", .value = 1 },
        .{ .name = "GDEXTENSION_METHOD_FLAG_EDITOR", .value = 2 },
        .{ .name = "GDEXTENSION_METHOD_FLAG_CONST", .value = 4 },
        .{ .name = "GDEXTENSION_METHOD_FLAG_VIRTUAL", .value = 8 },
        .{ .name = "GDEXTENSION_METHOD_FLAG_VARARG", .value = 16 },
        .{ .name = "GDEXTENSION_METHOD_FLAG_STATIC", .value = 32 },
        .{ .name = "GDEXTENSION_METHOD_FLAG_VIRTUAL_REQUIRED", .value = 128 },
        .{ .name = "GDEXTENSION_METHOD_FLAGS_DEFAULT", .value = 1 },
    };
    const planned: interface_plan.Enum = .{
        .header = .{ .name = "GDExtensionClassMethodFlags" },
        .zig_name = "ClassMethodFlags",
        .is_bitfield = true,
        .values = &values,
    };

    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try emit(arena_state.allocator(), &aw.writer, planned, "");

    try std.testing.expectEqualStrings(
        \\pub const ClassMethodFlags = bitpack struct(gdi.GDExtensionClassMethodFlags) {
        \\    normal: bool = false,
        \\    editor: bool = false,
        \\    @"const": bool = false,
        \\    virtual: bool = false,
        \\    vararg: bool = false,
        \\    static: bool = false,
        \\    _pad0: u1 = 0,
        \\    virtual_required: bool = false,
        \\    _pad1: @Int(.unsigned, @bitSizeOf(gdi.GDExtensionClassMethodFlags) - 8) = 0,
        \\
        \\    pub const default: @This() = @bitCast(gdi.GDEXTENSION_METHOD_FLAGS_DEFAULT);
        \\};
        \\
    , aw.writer.buffered());
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const common = @import("common.zig");
const custom = @import("custom.zig");
const enum_utils = @import("enum_utils.zig");
const interface_plan = @import("interface_plan.zig");
