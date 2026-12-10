//! Naming policy for generator output: engine spelling -> emitted Zig
//! identifier, including argument/raw forms and identifier quoting.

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
