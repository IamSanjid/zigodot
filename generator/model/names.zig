//! Naming policy for generator output: engine spelling -> emitted Zig
//! identifier, including argument/raw forms and identifier quoting, builtin
//! constructor/operator names, and Variant tags.

pub fn writeFile(writer: *Io.Writer, name: []const u8) !void {
    try writeConverted(writer, .zig, .file, name);
}

pub fn writeConstant(writer: *Io.Writer, name: []const u8) !void {
    try writeConverted(writer, .zig, .constant, name);
}

pub fn writeEnumVariant(writer: *Io.Writer, name: []const u8) !void {
    try writeConverted(writer, .zig, .enum_variant, name);
}

pub fn writeArgument(writer: *Io.Writer, name: []const u8) !void {
    try writeConverted(writer, .zig, .argument, name);
}

pub fn writeField(writer: *Io.Writer, name: []const u8) !void {
    try writeConverted(writer, .zig, .field, name);
}

pub fn writeProperty(writer: *Io.Writer, name: []const u8) !void {
    try writeConverted(writer, .zig, .property, name);
}

pub fn writeMethod(writer: *Io.Writer, name: []const u8) !void {
    try writeConverted(writer, .zig, .method, name);
}

pub fn writeFunc(writer: *Io.Writer, name: []const u8) !void {
    try writeConverted(writer, .zig, .func, name);
}

pub fn writeTypeName(writer: *Io.Writer, name: []const u8) !void {
    try writeConverted(writer, .zig, .type, name);
}

pub fn writeSignal(writer: *Io.Writer, name: []const u8) !void {
    try writeConverted(writer, .zig, .signal, name);
}

pub fn snake(arena: Allocator, raw: []const u8) ![]const u8 {
    return rawConvert(arena, .snake, raw);
}

pub fn writeSnake(writer: *Io.Writer, raw: []const u8) !void {
    try naming.snake(writer, raw);
}

pub fn camel(arena: Allocator, raw: []const u8) ![]const u8 {
    return rawConvert(arena, .camel, raw);
}

pub fn pascal(arena: Allocator, raw: []const u8) ![]const u8 {
    return rawConvert(arena, .pascal, raw);
}

pub fn methodName(arena: Allocator, raw: []const u8) ![]const u8 {
    var buffer: Io.Writer.Allocating = .init(arena);
    try writeMethod(&buffer.writer, raw);
    return buffer.written();
}

pub fn methodOptionsName(arena: Allocator, raw: []const u8) ![]const u8 {
    return std.fmt.allocPrint(arena, "{s}Options", .{try pascal(arena, raw)});
}

pub fn constant(arena: Allocator, raw: []const u8) ![]const u8 {
    return convert(arena, .constant, raw);
}

pub fn memberIdent(arena: Allocator, raw: []const u8) ![]const u8 {
    return convert(arena, .property, raw);
}

pub fn writeRawIdent(writer: *Io.Writer, name: []const u8) !void {
    if (std.zig.isValidId(name) and !std.zig.isPrimitive(name)) {
        try writer.writeAll(name);
    } else {
        try writer.print("@\"{s}\"", .{name});
    }
}

pub fn isValidMemberName(name: []const u8) bool {
    if (name.len == 0) return false;
    for (name) |c| {
        if (c == '"' or c == '\\' or c == '\n' or c == '\r') return false;
    }
    if (std.zig.isValidId(name)) return true;
    if (std.zig.Token.getKeyword(name) != null) return true;
    return std.zig.isPrimitive(name);
}

pub fn writeMemberIdent(writer: *Io.Writer, name: []const u8) !void {
    var buf: [160]u8 = undefined;
    var fixed: Io.Writer = .fixed(&buf);
    try naming.writeConvert(&fixed, .zig, .property, name);
    try writeRawIdent(writer, fixed.buffered());
}

pub fn writeArgName(writer: *Io.Writer, raw_name: []const u8, index: usize) !void {
    if (raw_name.len == 0) {
        try writer.print("arg{d}", .{index});
        return;
    }
    if (std.mem.startsWith(u8, raw_name, "p_")) {
        try writeSnakeIdent(writer, raw_name);
    } else {
        try writePrefixedIdent(writer, "p_", raw_name);
    }
}

pub fn writePrefixedIdent(writer: *Io.Writer, prefix: []const u8, raw_name: []const u8) !void {
    var buf: [160]u8 = undefined;
    var fixed: Io.Writer = .fixed(&buf);
    try fixed.writeAll(prefix);
    try naming.writeConvert(&fixed, .zig, .argument, raw_name);
    try writeRawIdent(writer, fixed.buffered());
}

fn writeSnakeIdent(writer: *Io.Writer, raw_name: []const u8) !void {
    var buf: [160]u8 = undefined;
    var fixed: Io.Writer = .fixed(&buf);
    try naming.writeConvert(&fixed, .zig, .argument, raw_name);
    try writeRawIdent(writer, fixed.buffered());
}

pub fn argName(arena: Allocator, raw_name: []const u8, index: usize) ![]const u8 {
    var buffer: Io.Writer.Allocating = .init(arena);
    try writeArgName(&buffer.writer, raw_name, index);
    return buffer.written();
}

pub fn memberName(arena: Allocator, raw_name: []const u8) ![]const u8 {
    var buffer: Io.Writer.Allocating = .init(arena);
    try writeMemberIdent(&buffer.writer, raw_name);
    return buffer.written();
}

pub fn actualName(arena: Allocator, raw_name: []const u8) ![]const u8 {
    var buffer: Io.Writer.Allocating = .init(arena);
    try writePrefixedIdent(&buffer.writer, "actual_", raw_name);
    return buffer.written();
}

/// Builtin constructor name for a value with:
/// - `index`: `usize`
/// - `arguments`: slice of structs with `name: []const u8` and `type: []const u8`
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

/// Builtin operator name for a value with:
/// - `name`: `[]const u8`
/// - `right_type`: `?[]const u8`, `null` for a unary operator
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

/// Variant operator tag for a value with:
/// - `name`: `[]const u8`
/// - `right_type`: `?[]const u8`, `null` for a unary operator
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
    return snake(arena, raw);
}

pub fn writeEscaped(writer: *Io.Writer, value: []const u8) !void {
    try std.zig.stringEscape(value, writer);
}

pub fn writeGodotClassName(writer: *Io.Writer, raw_name: []const u8) !void {
    try writer.writeAll("    pub const GodotClassName = \"");
    try writeEscaped(writer, raw_name);
    try writer.writeAll("\";\n");
}

fn writeConverted(
    writer: *Io.Writer,
    comptime case: naming.Case,
    comptime @"for": @EnumLiteral(),
    name: []const u8,
) !void {
    if (name.len == 0) {
        try writer.writeAll("_");
        return;
    }

    var buf: [128]u8 = undefined;
    var fixed: Io.Writer = .fixed(&buf);
    naming.writeConvert(&fixed, case, @"for", name) catch |err| switch (err) {
        error.NoSpaceLeft => return error.IdentifierTooLong,
        else => return err,
    };

    const converted = try convertedIdent(fixed.buffered());
    if (std.zig.isValidId(converted)) {
        try writer.writeAll(converted);
    } else {
        try writer.print("@\"{s}\"", .{converted});
    }
}

/// Trims casez padding and rejects unquotable bytes. Callers choose their
/// quoting: plain identifiers, or `writeRawIdent` when primitive names must be
/// escaped.
fn convertedIdent(raw: []const u8) ![]const u8 {
    const converted = std.mem.trim(u8, raw, "_");
    if (converted.len == 0) return "_";
    for (converted) |c| {
        if (c == '"' or c == '\\' or c == '\n' or c == '\r') return error.InvalidIdentifier;
    }
    return converted;
}

fn convert(
    arena: Allocator,
    comptime @"for": @EnumLiteral(),
    raw: []const u8,
) ![]const u8 {
    var buf: [160]u8 = undefined;
    var fixed: Io.Writer = .fixed(&buf);
    naming.writeConvert(&fixed, .zig, @"for", raw) catch return error.IdentifierTooLong;
    return arena.dupe(u8, fixed.buffered());
}

fn rawConvert(
    arena: Allocator,
    comptime to: @EnumLiteral(),
    raw: []const u8,
) ![]const u8 {
    var buf: [160]u8 = undefined;
    var fixed: Io.Writer = .fixed(&buf);
    const func = @field(naming, @tagName(to));
    func(&fixed, raw) catch return error.IdentifierTooLong;
    return arena.dupe(u8, fixed.buffered());
}

test "argName matches writeArgName over representative names" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const long_name = "p_get_instance_id_from_the_current_scene_tree_node_by_its_long_registered_name";
    for ([_][]const u8{ "", "p_foo", "foo", "_get_packet", "type", "u8", "get_instance_id", long_name }) |raw| {
        var buf: [256]u8 = undefined;
        var fixed: Io.Writer = .fixed(&buf);
        try writeArgName(&fixed, raw, 0);
        try std.testing.expectEqualStrings(fixed.buffered(), try argName(arena, raw, 0));
    }
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const naming = @import("naming");
