pub fn emit(
    writer: *Io.Writer,
    functions: []const interface_plan.Proc,
) !void {
    try writer.writeAll("pub const ProcsTag = enum {\n");
    for (functions) |function| {
        try writeComment(writer, function);
        try writer.writeAll("    ");
        try writeRawIdent(writer, function.name);
        try writer.writeAll(",\n");
    }
    try writer.writeAll("};\n\n");

    try writer.writeAll("pub const ProcsTypes = struct {\n");
    for (functions) |function| {
        try writeComment(writer, function);
        try writer.writeAll("    pub const ");
        try writeRawIdent(writer, function.name);
        try writer.writeAll(" = *const fn (");
        for (function.arguments, 0..) |argument, index| {
            if (argument.name) |name| {
                try writeRawIdent(writer, name);
                try writer.writeAll(": ");
            }
            try writer.writeAll(argument.zig);
            if (index + 1 < function.arguments.len) try writer.writeAll(", ");
        }
        try writer.print(") callconv(.{s}) ", .{@tagName(.c)});
        if (function.return_value) |return_value| {
            try writer.writeAll(return_value.zig);
        } else {
            try writer.writeAll("void");
        }
        try writer.writeAll(";\n");
    }
    try writer.writeAll("};\n");
}

fn writeRawIdent(writer: *Io.Writer, name: []const u8) !void {
    if (std.zig.isValidId(name)) {
        try writer.writeAll(name);
    } else {
        try writer.print("@\"{s}\"", .{name});
    }
}

fn writeComment(writer: *Io.Writer, function: interface_plan.Proc) !void {
    var wrote_content = false;

    if (function.description.len != 0) {
        try common.writeDesc(writer, function.description, 4, 3);
        wrote_content = true;
    }

    if (function.return_value) |return_value| {
        if (return_value.description) |description| {
            if (description.len != 0) {
                if (wrote_content) try writer.writeAll("    ///\n");
                try writer.writeAll("    /// Returns:\n");
                for (description) |line| {
                    try writer.print("    ///   {s}\n", .{line});
                }
                wrote_content = true;
            }
        }
    }

    var has_argument_docs = false;
    for (function.arguments) |argument| {
        if (argument.description) |description| {
            if (description.len != 0) {
                has_argument_docs = true;
                break;
            }
        }
    }

    if (has_argument_docs) {
        if (wrote_content) try writer.writeAll("    ///\n");
        try writer.writeAll("    /// Arguments:\n");
        for (function.arguments) |argument| {
            const description = argument.description orelse continue;
            if (description.len == 0) continue;

            const name = argument.name orelse "arg";
            try writer.print("    ///   {s}: {s}\n", .{ name, description[0] });
            for (description[1..]) |line| {
                try writer.print("    ///       {s}\n", .{line});
            }
        }
        wrote_content = true;
    }

    if (wrote_content) try writer.writeAll("    ///\n");

    try writer.print("    /// Since: {s}\n", .{function.since});
    try common.writeDeprecated(writer, function.deprecated, 4, 3);
    if (function.see) |see| {
        for (see) |link| try writer.print("    /// See: {s}\n", .{link});
    }
    if (function.legacy_type_name) |legacy_type_name| {
        try writer.print("    /// Legacy type name: {s}\n", .{legacy_type_name});
    }
}

test "interface tags, type aliases, and deprecation notes" {
    const functions = [_]interface_plan.Proc{
        .{
            .name = "mem_alloc2",
            .description = &.{"Allocates memory."},
            .since = "4.6",
            .arguments = &.{
                .{
                    .name = "p_bytes",
                    .description = &.{"The amount of memory to allocate in bytes."},
                    .zig = "usize",
                },
                .{
                    .name = "p_padding",
                    .description = &.{"Whether to request padding."},
                    .zig = "bool",
                },
            },
            .return_value = .{
                .description = &.{"A pointer to the allocated memory."},
                .zig = "?*anyopaque",
            },
        },
        .{
            .name = "old_function",
            .description = &.{},
            .since = "4.1",
            .deprecated = .{ .since = "4.4", .replace_with = "new_function" },
            .arguments = &.{},
            .return_value = null,
        },
    };

    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try emit(&aw.writer, &functions);

    const output = aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, output, "pub const ProcsTag = enum {") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "pub const ProcsTypes = struct {") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "\n    mem_alloc2,\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "pub const mem_alloc2 = *const fn (p_bytes: usize, p_padding: bool) callconv(.c) ?*anyopaque;") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "/// Arguments:") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "///   p_bytes: The amount of memory to allocate in bytes.") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "/// Returns:") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "/// Since: 4.6") != null);

    try std.testing.expect(std.mem.indexOf(u8, output, "old_function") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "/// Deprecated since 4.4, in favor of new_function.") != null);

    try std.testing.expect(std.mem.indexOf(u8, output, "memAlloc2") == null);
    try std.testing.expect(std.mem.indexOf(u8, output, "pub const Procs = struct") == null);
    try std.testing.expect(std.mem.indexOf(u8, output, "Diagnostics") == null);
    try std.testing.expect(std.mem.indexOf(u8, output, "pub fn init") == null);
}

const std = @import("std");
const Io = std.Io;

const common = @import("common.zig");
const interface_plan = @import("interface_plan.zig");
