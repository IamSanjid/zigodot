pub fn write(
    writer: *Io.Writer,
    member_names: []const []const u8,
    static_flags: []const bool,
    owner: []const u8,
    top_level: bool,
    indent: usize,
) !void {
    std.debug.assert(member_names.len == static_flags.len);

    if (top_level) {
        try writer.writeAll("const _self = @This();\n\n");
    }
    const owner_expr = if (top_level) "_self" else owner;

    try writeGroup(writer, "MemberFunctions", member_names, static_flags, owner_expr, indent, false);
    try writeGroup(writer, "StaticFunctions", member_names, static_flags, owner_expr, indent, true);
}

fn writeGroup(
    writer: *Io.Writer,
    group_name: []const u8,
    member_names: []const []const u8,
    static_flags: []const bool,
    owner: []const u8,
    indent: usize,
    want_static: bool,
) !void {
    try writeSpaces(writer, indent);
    try writer.print("pub const {s} = struct {{\n", .{group_name});
    for (member_names, static_flags) |name, is_static| {
        if (is_static != want_static) continue;
        try writeSpaces(writer, indent + 4);
        try writer.writeAll("pub const ");
        try names.writeRawIdent(writer, name);
        try writer.writeAll(" = ");
        try writer.writeAll(owner);
        try writer.writeAll(".");
        try names.writeRawIdent(writer, name);
        try writer.writeAll(";\n");
    }
    try writeSpaces(writer, indent);
    try writer.writeAll("};\n");
}

fn writeSpaces(writer: *Io.Writer, count: usize) !void {
    try writer.splatByteAll(' ', count);
}

const std = @import("std");
const Io = std.Io;

const model = @import("../model.zig");
const names = model.names;
