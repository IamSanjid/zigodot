pub fn constructorName(arena: Allocator, constructor: anytype) ![]const u8 {
    var buf: [160]u8 = undefined;
    var fixed: Io.Writer = .fixed(&buf);

    for (constructor.arguments, 0..) |argument, index| {
        if (std.mem.eql(u8, argument.name, "from")) {
            try fixed.writeAll("from");
            naming.writeConvert(&fixed, .zig, .type, argument.type) catch return error.IdentifierTooLong;
            for (constructor.arguments, 0..) |other, other_index| {
                if (other_index == index) continue;
                const source = if (other.name.len != 0) other.name else other.type;
                naming.writeConvert(&fixed, .zig, .type, source) catch return error.IdentifierTooLong;
            }
            return arena.dupe(u8, fixed.buffered());
        }
    }

    if (constructor.index == 0) {
        try fixed.writeAll("init");
    } else {
        try fixed.writeAll("init");
        for (constructor.arguments) |argument| {
            const source = if (argument.name.len != 0) argument.name else argument.type;
            naming.writeConvert(&fixed, .zig, .type, source) catch return error.IdentifierTooLong;
        }
    }
    return arena.dupe(u8, fixed.buffered());
}

pub fn operatorName(arena: Allocator, operator: anytype) ![]const u8 {
    var buf: [160]u8 = undefined;
    var fixed: Io.Writer = .fixed(&buf);
    const row = operator_rows.get(operator.name) orelse OperatorRow{};
    const base = if (operator.right_type == null) row.unary else row.binary;
    try fixed.writeAll("op");
    try fixed.writeByte(std.ascii.toUpper(base[0]));
    try fixed.writeAll(base[1..]);
    if (operator.right_type) |right_type| try fixed.writeAll(right_type);
    return arena.dupe(u8, fixed.buffered());
}

pub fn operatorTag(operator: anytype) []const u8 {
    const row = operator_rows.get(operator.name) orelse OperatorRow{};
    if (operator.right_type == null) {
        if (row.unary_tag) |tag| return tag;
    }
    return row.tag;
}

const OperatorRow = struct {
    unary: []const u8 = "op",
    binary: []const u8 = "op",
    tag: []const u8 = "max",
    unary_tag: ?[]const u8 = null,
};

const operator_rows = std.StaticStringMap(OperatorRow).initComptime(.{
    .{ "==", OperatorRow{ .binary = "eql", .tag = "equal" } },
    .{ "!=", OperatorRow{ .binary = "notEql", .tag = "not_equal" } },
    .{ "<", OperatorRow{ .binary = "lt", .tag = "less" } },
    .{ "<=", OperatorRow{ .binary = "lte", .tag = "less_equal" } },
    .{ ">", OperatorRow{ .binary = "gt", .tag = "greater" } },
    .{ ">=", OperatorRow{ .binary = "gte", .tag = "greater_equal" } },
    .{ "+", OperatorRow{ .unary = "positive", .binary = "add", .tag = "add", .unary_tag = "positive" } },
    .{ "unary+", OperatorRow{ .unary = "positive", .unary_tag = "positive" } },
    .{ "-", OperatorRow{ .unary = "negate", .binary = "sub", .tag = "subtract", .unary_tag = "negate" } },
    .{ "unary-", OperatorRow{ .unary = "negate", .unary_tag = "negate" } },
    .{ "*", OperatorRow{ .binary = "mul", .tag = "multiply" } },
    .{ "/", OperatorRow{ .binary = "div", .tag = "divide" } },
    .{ "%", OperatorRow{ .binary = "mod", .tag = "module" } },
    .{ "**", OperatorRow{ .binary = "pow", .tag = "power" } },
    .{ "<<", OperatorRow{ .binary = "shl", .tag = "shift_left" } },
    .{ ">>", OperatorRow{ .binary = "shr", .tag = "shift_right" } },
    .{ "&", OperatorRow{ .binary = "bitAnd", .tag = "bit_and" } },
    .{ "|", OperatorRow{ .binary = "bitOr", .tag = "bit_or" } },
    .{ "^", OperatorRow{ .binary = "bitXor", .tag = "bit_xor" } },
    .{ "~", OperatorRow{ .unary = "bitNegate", .tag = "bit_negate", .unary_tag = "bit_negate" } },
    .{ "and", OperatorRow{ .binary = "and", .tag = "and" } },
    .{ "or", OperatorRow{ .binary = "or", .tag = "or" } },
    .{ "xor", OperatorRow{ .binary = "xor", .tag = "xor" } },
    .{ "not", OperatorRow{ .unary = "not", .binary = "not", .tag = "not" } },
    .{ "in", OperatorRow{ .binary = "in", .tag = "in" } },
});

pub fn variantTypeName(arena: Allocator, raw: []const u8) ![]const u8 {
    if (std.mem.eql(u8, raw, "Variant")) return arena.dupe(u8, "variant_max");
    if (std.mem.eql(u8, raw, "Nil")) return arena.dupe(u8, "nil");
    return names.snake(arena, raw);
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const naming = @import("naming");

const names = @import("names.zig");
