pub fn writeBitfieldArgSlot(
    writer: *Io.Writer,
    bits: u8,
    index: usize,
    indent: []const u8,
    source: []const u8,
) !void {
    if (bits > 32) {
        try writer.print("{s}const arg{d}_slot: i64 = @bitCast(@as(u64, @bitCast({s})));\n", .{ indent, index, source });
    } else {
        try writer.print("{s}const arg{d}_slot: i64 = @intCast(@as(u{d}, @bitCast({s})));\n", .{ indent, index, bits, source });
    }
}

pub fn writeEnumArgSlot(
    writer: *Io.Writer,
    bits: u8,
    is_bitfield: bool,
    index: usize,
    indent: []const u8,
    source: []const u8,
) !void {
    if (is_bitfield) {
        try writeBitfieldArgSlot(writer, bits, index, indent, source);
    } else {
        try writer.print("{s}const arg{d}_slot: i64 = @backingInt({s});\n", .{ indent, index, source });
    }
    try writer.print("{s}args[{d}] = @ptrCast(&arg{d}_slot);\n", .{ indent, index, index });
}

pub fn writeBitfieldResultSlot(writer: *Io.Writer, _: u8, indent: []const u8) !void {
    try writer.print("{s}var result: i64 = undefined;\n", .{indent});
}

pub fn writeBitfieldReturnSlot(writer: *Io.Writer, bits: u8, indent: []const u8) !void {
    if (bits > 32) {
        try writer.print("{s}return @bitCast(@as(u64, @bitCast(result)));\n", .{indent});
    } else {
        try writer.print("{s}return @bitCast(@as(u{d}, @intCast(result)));\n", .{ indent, bits });
    }
}

pub fn writeArgSlot(
    writer: *Io.Writer,
    value: abi.Scalar,
    index: usize,
    indent: []const u8,
    source: []const u8,
) !void {
    const conversion = abi.argumentConversion(value) orelse {
        try writer.print("{s}args[{d}] = @ptrCast(&{s});\n", .{ indent, index, source });
        return;
    };
    try writer.print("{s}const arg{d}_slot: {s} = {s}{s}{s};\n", .{
        indent, index, abi.slotTypeName(value.slot), conversion.prefix, source, conversion.suffix,
    });
    try writer.print("{s}args[{d}] = @ptrCast(&arg{d}_slot);\n", .{ indent, index, index });
}

pub fn writeConvertedSlot(
    writer: *Io.Writer,
    value: abi.Scalar,
    local_name: []const u8,
    indent: []const u8,
    source: []const u8,
) !bool {
    const conversion = abi.argumentConversion(value) orelse return false;
    try writer.print("{s}const {s}: {s} = {s}{s}{s};\n", .{
        indent, local_name, abi.slotTypeName(value.slot), conversion.prefix, source, conversion.suffix,
    });
    return true;
}

pub fn writeResultSlot(writer: *Io.Writer, value: abi.Scalar, indent: []const u8) !void {
    try writer.print("{s}var result: {s} = undefined;\n", .{ indent, abi.slotTypeName(value.slot) });
}

pub fn writeReturnSlot(writer: *Io.Writer, value: abi.Scalar, indent: []const u8) !void {
    try writer.print("{s}return ", .{indent});
    if (abi.returnConversion(value)) |conversion| {
        try writer.print("{s}result{s}", .{ conversion.prefix, conversion.suffix });
    } else {
        try writer.writeAll("result");
    }
    try writer.writeAll(";\n");
}

test "argument and return slot emission" {
    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();

    try writeArgSlot(&aw.writer, abi.scalar("float", null, "f32").?, 0, "    ", "p_value");
    try writeArgSlot(&aw.writer, abi.scalar("float", "double", "f32").?, 1, "    ", "p_value");
    try writeArgSlot(&aw.writer, abi.scalar("bool", null, "f32").?, 2, "    ", "p_enabled");
    try writeArgSlot(&aw.writer, abi.scalar("int", null, "f32").?, 3, "    ", "p_count");
    try writeArgSlot(&aw.writer, abi.scalar("int", "int8", "f32").?, 4, "    ", "p_small");
    try writeArgSlot(&aw.writer, abi.scalar("int", "uint64", "f32").?, 5, "    ", "p_id");
    try std.testing.expectEqualStrings(
        \\    const arg0_slot: f64 = @floatCast(p_value);
        \\    args[0] = @ptrCast(&arg0_slot);
        \\    args[1] = @ptrCast(&p_value);
        \\    const arg2_slot: u8 = @intFromBool(p_enabled);
        \\    args[2] = @ptrCast(&arg2_slot);
        \\    args[3] = @ptrCast(&p_count);
        \\    const arg4_slot: i64 = @intCast(p_small);
        \\    args[4] = @ptrCast(&arg4_slot);
        \\    args[5] = @ptrCast(&p_id);
        \\
    , aw.writer.buffered());

    var rw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer rw.deinit();

    try writeResultSlot(&rw.writer, abi.scalar("float", null, "f32").?, "    ");
    try writeReturnSlot(&rw.writer, abi.scalar("float", null, "f32").?, "    ");
    try writeResultSlot(&rw.writer, abi.scalar("float", "double", "f32").?, "    ");
    try writeReturnSlot(&rw.writer, abi.scalar("float", "double", "f32").?, "    ");
    try writeResultSlot(&rw.writer, abi.scalar("bool", null, "f32").?, "    ");
    try writeReturnSlot(&rw.writer, abi.scalar("bool", null, "f32").?, "    ");
    try writeResultSlot(&rw.writer, abi.scalar("int", null, "f32").?, "    ");
    try writeReturnSlot(&rw.writer, abi.scalar("int", null, "f32").?, "    ");
    try writeResultSlot(&rw.writer, abi.scalar("int", "int8", "f32").?, "    ");
    try writeReturnSlot(&rw.writer, abi.scalar("int", "int8", "f32").?, "    ");
    try writeResultSlot(&rw.writer, abi.scalar("int", "char32", "f32").?, "    ");
    try writeReturnSlot(&rw.writer, abi.scalar("int", "char32", "f32").?, "    ");
    try writeResultSlot(&rw.writer, abi.scalar("int", "uint64", "f32").?, "    ");
    try writeReturnSlot(&rw.writer, abi.scalar("int", "uint64", "f32").?, "    ");
    try std.testing.expectEqualStrings(
        \\    var result: f64 = undefined;
        \\    return @floatCast(result);
        \\    var result: f64 = undefined;
        \\    return result;
        \\    var result: u8 = undefined;
        \\    return (result != 0);
        \\    var result: i64 = undefined;
        \\    return result;
        \\    var result: i64 = undefined;
        \\    return @intCast(result);
        \\    var result: i64 = undefined;
        \\    return @intCast(result);
        \\    var result: u64 = undefined;
        \\    return result;
        \\
    , rw.writer.buffered());
}

const std = @import("std");
const Io = std.Io;

const model = @import("../model.zig");
const abi = model.abi;
