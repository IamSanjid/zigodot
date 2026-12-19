pub const Format = enum { interface, extension };

pub const Description = union(enum) {
    lines: []const []const u8,
    text: []const u8,
};

pub const EnumValue = struct {
    name: []const u8,
    value: i64,
    description: ?Description = null,
};

pub const View = struct {
    format: Format,

    name: []const u8,
    zig_name: ?[]const u8 = null,
    is_bitfield: bool,
    values: []const EnumValue,

    header_description: ?[]const []const u8 = null,
    deprecated: ?common.Deprecated = null,
};

pub fn fromInterface(arena: Allocator, planned: interface_plan.Enum) !View {
    const values = try arena.alloc(EnumValue, planned.values.len);
    for (planned.values, 0..) |value, index| {
        values[index] = .{
            .name = value.name,
            .value = value.value,
            .description = if (value.description) |lines| .{ .lines = lines } else null,
        };
    }
    return .{
        .format = .interface,
        .name = planned.header.name,
        .zig_name = planned.zig_name,
        .is_bitfield = planned.is_bitfield,
        .values = values,
        .header_description = planned.header.description,
        .deprecated = planned.header.deprecated,
    };
}

pub fn fromExtension(
    arena: Allocator,
    name: []const u8,
    is_bitfield: bool,
    values: []const lowered.GlobalEnumValue,
) !View {
    const planned = try arena.alloc(EnumValue, values.len);
    for (values, 0..) |value, index| {
        planned[index] = .{
            .name = value.name,
            .value = value.value,
            .description = if (value.description) |body| .{ .text = body } else null,
        };
    }
    return .{
        .format = .extension,
        .name = name,
        .is_bitfield = is_bitfield,
        .values = planned,
    };
}

pub fn write(writer: *Io.Writer, arena: Allocator, view: View, indent: usize) !void {
    try writeWithExtra(writer, arena, view, indent, "");
}

pub fn writeWithExtra(
    writer: *Io.Writer,
    arena: Allocator,
    view: View,
    indent: usize,
    extra_code: []const u8,
) !void {
    if (view.format == .interface) {
        try common.writeDeprecated(writer, view.deprecated, 0, 3);
        try common.writeDesc(writer, view.header_description, 0, 3);
    }
    const prefix_len = commonPrefixLen(view.values);
    if (view.is_bitfield) {
        try writeBitfield(writer, arena, view, prefix_len, indent, extra_code);
    } else {
        try writePlain(writer, arena, view, prefix_len, indent, extra_code);
    }
}

pub fn zigTypeName(arena: Allocator, name: []const u8) ![]const u8 {
    return names.pascal(arena, name);
}

fn writePlain(
    writer: *Io.Writer,
    arena: Allocator,
    view: View,
    prefix_len: usize,
    indent: usize,
    extra_code: []const u8,
) !void {
    try writeIndent(writer, indent);
    try writer.writeAll("pub const ");
    try writeTypeName(writer, view);
    if (view.format == .interface) {
        try writer.print(" = enum(gdi.{s}) {{\n", .{view.name});
    } else {
        var negative = false;
        for (view.values) |value| {
            if (value.value < 0) negative = true;
        }
        try writer.print(" = enum({s}) {{\n", .{if (negative) "i32" else "u32"});
    }

    var alias_count: usize = 0;
    for (view.values, 0..) |value, index| {
        if (isDuplicate(view.values, index)) {
            alias_count += 1;
            continue;
        }
        try writeDescription(writer, arena, value.description, indent + 4);
        try writeIndent(writer, indent + 4);
        try writeVariantName(writer, view.format, enum_utils.variantName(value.name, prefix_len));
        try writer.print(" = {d},\n", .{value.value});
    }

    if (alias_count != 0) try writer.writeAll("\n");
    for (view.values, 0..) |value, index| {
        if (!isDuplicate(view.values, index)) continue;
        try writeDescription(writer, arena, value.description, indent + 4);
        try writeIndent(writer, indent + 4);
        try writer.writeAll("pub const ");
        try writeVariantName(writer, view.format, enum_utils.variantName(value.name, prefix_len));
        try writer.print(": @This() = @fromBackingInt(@intCast({d}));\n", .{value.value});
    }

    try writeExtra(writer, extra_code, indent);
    try writeIndent(writer, indent);
    try writer.writeAll("};\n");
}

const Bit = struct {
    pos: u6,

    index: usize,
};

fn writeBitfield(
    writer: *Io.Writer,
    arena: Allocator,
    view: View,
    prefix_len: usize,
    indent: usize,
    extra_code: []const u8,
) !void {
    const bits = try arena.alloc(Bit, view.values.len);
    defer arena.free(bits);

    var bit_count: usize = 0;
    var seen: u64 = 0;
    var has_alias = false;
    for (view.values, 0..) |value, index| {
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

    var backing_bits: u7 = 32;
    if (view.format == .extension and bit_count != 0 and bits[bit_count - 1].pos >= 32) {
        backing_bits = 64;
    }

    try writeIndent(writer, indent);
    try writer.writeAll("pub const ");
    try writeTypeName(writer, view);
    if (view.format == .interface) {
        try writer.print(" = bitpack struct(gdi.{s}) {{\n", .{view.name});
    } else {
        try writer.print(" = bitpack struct(u{d}) {{\n", .{backing_bits});
    }

    var next: u7 = 0;
    var pad_index: usize = 0;
    for (bits[0..bit_count]) |bit| {
        const value = view.values[bit.index];
        if (bit.pos > next) {
            try writeIndent(writer, indent + 4);
            try writer.print("_pad{d}: u{d} = 0,\n", .{ pad_index, bit.pos - next });
            pad_index += 1;
        }
        try writeDescription(writer, arena, value.description, indent + 4);
        try writeIndent(writer, indent + 4);
        try writeVariantName(writer, view.format, enum_utils.variantName(value.name, prefix_len));
        try writer.writeAll(": bool = false,\n");
        next = @as(u7, bit.pos) + 1;
    }
    if (view.format == .interface) {
        if (next < 64) {
            try writeIndent(writer, indent + 4);
            try writer.print("_pad{d}: @Int(.unsigned, @bitSizeOf(gdi.{s}) - {d}) = 0,\n", .{ pad_index, view.name, next });
        }
    } else if (next < backing_bits) {
        try writeIndent(writer, indent + 4);
        try writer.print("_pad{d}: u{d} = 0,\n", .{ pad_index, backing_bits - next });
    }

    if (has_alias) try writer.writeAll("\n");
    var alias_seen: u64 = 0;
    for (view.values) |value| {
        const unsigned: u64 = @intCast(value.value);
        const is_field = unsigned != 0 and std.math.isPowerOfTwo(unsigned) and (alias_seen & unsigned) == 0;
        if (is_field) {
            alias_seen |= unsigned;
            continue;
        }
        try writeDescription(writer, arena, value.description, indent + 4);
        try writeIndent(writer, indent + 4);
        try writer.writeAll("pub const ");
        try writeVariantName(writer, view.format, enum_utils.variantName(value.name, prefix_len));
        if (view.format == .interface) {
            try writer.print(": @This() = @bitCast(gdi.{s});\n", .{value.name});
        } else {
            try writer.print(": @This() = @bitCast(@as(u{d}, {d}));\n", .{ backing_bits, value.value });
        }
    }

    try writeExtra(writer, extra_code, indent);
    try writeIndent(writer, indent);
    try writer.writeAll("};\n");
}

fn writeTypeName(writer: *Io.Writer, view: View) !void {
    if (view.format == .interface) {
        try writer.writeAll(view.zig_name.?);
    } else {
        try names.writeTypeName(writer, view.name);
    }
}

fn writeVariantName(writer: *Io.Writer, format: Format, name: []const u8) !void {
    if (format == .interface) {
        try names.writeEnumVariant(writer, name);
    } else {
        try names.writeConstant(writer, name);
    }
}

fn writeDescription(
    writer: *Io.Writer,
    arena: Allocator,
    description: ?Description,
    indent: usize,
) !void {
    const desc = description orelse return;
    switch (desc) {
        .lines => |lines| {
            for (lines) |line| {
                try writer.splatByteAll(' ', indent);
                try writer.writeAll("/// ");
                try writer.writeAll(line);
                try writer.writeByte('\n');
            }
        },
        .text => |body| try docs.write(writer, arena, body, indent, "///"),
    }
}

fn writeExtra(writer: *Io.Writer, extra_code: []const u8, indent: usize) !void {
    if (extra_code.len == 0) return;
    try writer.writeAll("\n");
    try text.writeIndented(writer, extra_code, indent + 4);
}

fn writeIndent(writer: *Io.Writer, indent: usize) !void {
    try writer.splatByteAll(' ', indent);
}

fn bitLessThan(_: void, a: Bit, b: Bit) bool {
    return a.pos < b.pos;
}

fn isDuplicate(values: []const EnumValue, index: usize) bool {
    for (values[0..index]) |previous| {
        if (previous.value == values[index].value) return true;
    }
    return false;
}

fn commonPrefixLen(values: []const EnumValue) usize {
    if (values.len == 0) return 0;

    var len = values[0].name.len;
    for (values[1..]) |value| {
        len = std.mem.indexOfDiff(u8, values[0].name[0..len], value.name) orelse len;
    }
    while (len > 0 and values[0].name[len - 1] != '_') len -= 1;
    return len;
}

test "common prefix stripping" {
    const values = [_]EnumValue{
        .{ .name = "JOY_BUTTON_A", .value = 0 },
        .{ .name = "JOY_BUTTON_B", .value = 1 },
        .{ .name = "JOY_BUTTON_INVALID", .value = 2 },
    };
    try std.testing.expectEqual(@as(usize, "JOY_BUTTON_".len), commonPrefixLen(&values));
    try std.testing.expectEqualStrings("A", enum_utils.variantName("JOY_BUTTON_A", "JOY_BUTTON_".len));
}

test "plain enums keep aliases for duplicate values" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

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
    try writeWithExtra(&aw.writer, arena, try fromInterface(arena, planned), 0, "");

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
    const arena = arena_state.allocator();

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
    try writeWithExtra(&aw.writer, arena, try fromInterface(arena, planned), 0,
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
    const arena = arena_state.allocator();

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
    try writeWithExtra(&aw.writer, arena, try fromInterface(arena, planned), 0, "");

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

test "bitfield selects a backing integer wide enough for its values" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const values = [_]lowered.GlobalEnumValue{
        .{ .name = "FLAG_LOW", .value = 1 },
        .{ .name = "FLAG_HIGH", .value = 1 << 35 },
        .{ .name = "MASK", .value = 7 },
    };

    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try write(&aw.writer, arena, try fromExtension(arena, "Flags", true, &values), 0);
    const output = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, output, "bitpack struct(u64)") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "_pad0: u34") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "@as(u64, 7)") != null);
}

test "extension code is inserted before the closing brace" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const values = [_]lowered.GlobalEnumValue{
        .{ .name = "FLAG_A", .value = 1 },
        .{ .name = "FLAG_B", .value = 2 },
    };

    const extra =
        \\/// Preset combination.
        \\pub const exported: @This() = .{ .flag_a = true };
        \\
    ;

    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeWithExtra(&aw.writer, arena, try fromExtension(arena, "Flags", true, &values), 0, extra);
    const output = aw.writer.buffered();

    try std.testing.expect(std.mem.endsWith(u8, output,
        \\    /// Preset combination.
        \\    pub const exported: @This() = .{ .flag_a = true };
        \\};
        \\
    ));
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const emit = @import("../emit.zig");
const docs = emit.docs;
const text = emit.text;
const model = @import("../model.zig");
const lowered = model.lowered;
const names = model.names;
const common = @import("common.zig");
const enum_utils = @import("enum_utils.zig");
const interface_plan = @import("interface_plan.zig");
