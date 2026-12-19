pub fn writeMathLiteral(writer: *Io.Writer, prefix: []const u8, literal: defaults.MathLiteral) !void {
    const args = literal.elements;
    const name = literal.kind.name();
    switch (literal.kind) {
        .color => try writer.print("{s}Color{{ .r = {s}, .g = {s}, .b = {s}, .a = {s} }}", .{ prefix, args[0], args[1], args[2], args[3] }),
        .vector2, .vector2i => try writer.print("{s}{s}{{ .x = {s}, .y = {s} }}", .{ prefix, name, args[0], args[1] }),
        .vector3, .vector3i => try writer.print("{s}{s}{{ .x = {s}, .y = {s}, .z = {s} }}", .{ prefix, name, args[0], args[1], args[2] }),
        .vector4, .vector4i => try writer.print("{s}{s}{{ .x = {s}, .y = {s}, .z = {s}, .w = {s} }}", .{ prefix, name, args[0], args[1], args[2], args[3] }),
        .rect2, .rect2i => {
            const vector_type = if (literal.kind == .rect2i) "Vector2i" else "Vector2";
            try writer.print("{s}{s}{{ .position = {s}{s}{{ .x = {s}, .y = {s} }}, .size = {s}{s}{{ .x = {s}, .y = {s} }} }}", .{
                prefix, name, prefix, vector_type, args[0], args[1], prefix, vector_type, args[2], args[3],
            });
        },
        .transform2d => try writer.print("{s}Transform2D{{ .x = {s}Vector2{{ .x = {s}, .y = {s} }}, .y = {s}Vector2{{ .x = {s}, .y = {s} }}, .origin = {s}Vector2{{ .x = {s}, .y = {s} }} }}", .{
            prefix, prefix, args[0], args[1], prefix, args[2], args[3], prefix, args[4], args[5],
        }),
        .transform3d => try writer.print("{s}Transform3D{{ .basis = {s}Basis{{ .x = {s}Vector3{{ .x = {s}, .y = {s}, .z = {s} }}, .y = {s}Vector3{{ .x = {s}, .y = {s}, .z = {s} }}, .z = {s}Vector3{{ .x = {s}, .y = {s}, .z = {s} }} }}, .origin = {s}Vector3{{ .x = {s}, .y = {s}, .z = {s} }} }}", .{
            prefix, prefix, prefix, args[0], args[1], args[2], prefix, args[3], args[4], args[5], prefix, args[6], args[7], args[8], prefix, args[9], args[10], args[11],
        }),
    }
}

pub fn writeStringLiteral(writer: *Io.Writer, prefix: []const u8, literal: defaults.StringLiteral) !void {
    try writer.print("{s}{s}.fromComptimeLatin1(dispatcher, \"", .{ prefix, literal.kind.name() });
    if (literal.contents) |contents| try names.writeEscaped(writer, contents);
    try writer.writeAll("\")");
}

pub fn writeNodePathLiteral(writer: *Io.Writer, prefix: []const u8, contents: ?[]const u8) !void {
    if (contents == null) {
        try writer.print("{s}NodePath.fromComptimeLatin1(dispatcher, \"\")", .{prefix});
        return;
    }
    try writer.print("{s}NodePath.fromComptimeLatin1(dispatcher, \"", .{prefix});
    try names.writeEscaped(writer, contents.?);
    try writer.writeAll("\")");
}

pub fn writeVariantLiteral(writer: *Io.Writer, prefix: []const u8, parsed: ?defaults.ParsedDefault, dispatcher: []const u8) !bool {
    const facts = parsed orelse return false;
    switch (facts) {
        .variant_null => {
            try writer.print("{s}Variant.nil", .{prefix});
            return true;
        },
        .variant_integer => |spelling| {
            try writer.print("blk: {{ var value: i64 = {s}; break :blk {s}Variant.borrow({s}, i64, &value); }}", .{ spelling, prefix, dispatcher });
            return true;
        },
        else => return false,
    }
}

pub fn writeEmptyContainer(writer: *Io.Writer, prefix: []const u8, parsed: ?defaults.ParsedDefault) !bool {
    const facts = parsed orelse return false;
    switch (facts) {
        .empty_array => {
            try writer.print("{s}Array.init(dispatcher)", .{prefix});
            return true;
        },
        .empty_dictionary => {
            try writer.print("{s}Dictionary.init(dispatcher)", .{prefix});
            return true;
        },
        else => return false,
    }
}

pub fn writeEnumLiteral(
    writer: *Io.Writer,
    zig_type: []const u8,
    is_bitfield: bool,
    bitfield_bits: u8,
    backing: []const u8,
) !void {
    try writer.writeAll("@as(");
    try writer.writeAll(zig_type);
    if (is_bitfield) {
        try writer.print(", @bitCast(@as(u{d}, ", .{bitfield_bits});
        try writer.writeAll(backing);
        try writer.writeAll(")))");
    } else {
        try writer.writeAll(", @fromBackingInt(@intCast(");
        try writer.writeAll(backing);
        try writer.writeAll(")))");
    }
}

test "math literals write struct spellings with the prefix applied" {
    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();

    try writeMathLiteral(&aw.writer, "builtins.", parse("Vector2", "Vector2(1, 2)").?.math);
    try std.testing.expectEqualStrings("builtins.Vector2{ .x = 1, .y = 2 }", aw.writer.buffered());
    try writeMathLiteral(&aw.writer, "", parse("Transform2D", "Transform2D(1, 0, 0, 1, 0, 0)").?.math);
    try std.testing.expectEqualStrings(
        "builtins.Vector2{ .x = 1, .y = 2 }Transform2D{ .x = Vector2{ .x = 1, .y = 0 }, .y = Vector2{ .x = 0, .y = 1 }, .origin = Vector2{ .x = 0, .y = 0 } }",
        aw.writer.buffered(),
    );
}

test "string, node-path, variant and container facts write their spellings" {
    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();

    try writeStringLiteral(&aw.writer, "builtins.", parse("String", "&\"a/b\"").?.string);
    try std.testing.expectEqualStrings("builtins.String.fromComptimeLatin1(dispatcher, \"a/b\")", aw.writer.buffered());

    try writeNodePathLiteral(&aw.writer, "", parse("NodePath", "NodePath()").?.node_path);
    try std.testing.expectEqualStrings(
        "builtins.String.fromComptimeLatin1(dispatcher, \"a/b\")NodePath.fromComptimeLatin1(dispatcher, \"\")",
        aw.writer.buffered(),
    );

    try std.testing.expect(try writeVariantLiteral(&aw.writer, "", parse("Variant", "null"), "dispatcher"));
    try std.testing.expect(try writeEmptyContainer(&aw.writer, "", parse("Array", "[]")));
    try std.testing.expectEqualStrings(
        "builtins.String.fromComptimeLatin1(dispatcher, \"a/b\")NodePath.fromComptimeLatin1(dispatcher, \"\")Variant.nilArray.init(dispatcher)",
        aw.writer.buffered(),
    );
    try std.testing.expect(!try writeEmptyContainer(&aw.writer, "", parse("Array", "Array()")));
}

test "enum defaults write typed backing-int and bitfield literals" {
    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();

    try writeEnumLiteral(&aw.writer, "enums.Error", false, 32, "2");
    try std.testing.expectEqualStrings("@as(enums.Error, @fromBackingInt(@intCast(2)))", aw.writer.buffered());

    try writeEnumLiteral(&aw.writer, "enums.EulerOrder", true, 64, "0");
    try std.testing.expectEqualStrings(
        "@as(enums.Error, @fromBackingInt(@intCast(2)))" ++
            "@as(enums.EulerOrder, @bitCast(@as(u64, 0)))",
        aw.writer.buffered(),
    );
}

fn parse(raw_type: []const u8, value: []const u8) ?defaults.ParsedDefault {
    return defaults.parseDefault(raw_type, value);
}

const std = @import("std");
const Io = std.Io;

const model = @import("../model.zig");
const defaults = model.defaults;
const names = model.names;
