pub fn write(
    writer: *Io.Writer,
    arena: Allocator,
    description: ?[]const u8,
    indent: usize,
    prefix: []const u8,
) !void {
    const text = description orelse return;
    const markdown = try markdownText(arena, text);
    var lines = std.mem.splitScalar(u8, markdown, '\n');
    while (lines.next()) |line| {
        const trimmed = std.mem.trimEnd(u8, line, "\r");
        try writer.splatByteAll(' ', indent);
        if (trimmed.len == 0) {
            try writer.print("{s}\n", .{prefix});
        } else {
            try writer.print("{s} ", .{prefix});
            try writeLine(writer, trimmed);
            try writer.writeAll("\n");
        }
    }
}

pub fn markdownText(arena: Allocator, text: []const u8) ![]const u8 {
    // Most descriptions carry no markup: hand them back without a copy.
    if (std.mem.indexOfScalar(u8, text, '[') == null) return text;

    var aw: Io.Writer.Allocating = .init(arena);

    var index: usize = 0;
    while (index < text.len) {
        const open = std.mem.indexOfScalarPos(u8, text, index, '[') orelse {
            try aw.writer.writeAll(text[index..]);
            break;
        };
        try aw.writer.writeAll(text[index..open]);
        index = open;

        const close = std.mem.indexOfScalar(u8, text[index + 1 ..], ']') orelse {
            try aw.writer.writeAll(text[index..]);
            break;
        };
        const end = index + 1 + close;
        const body = text[index + 1 .. end];
        const closing = body.len != 0 and body[0] == '/';
        const name = if (closing) body[1..] else body;
        const name_end = std.mem.indexOfAny(u8, name, " =") orelse name.len;

        if (tagReplacement(name[0..name_end], closing)) |replacement| {
            try aw.writer.writeAll(replacement);
        } else {
            try aw.writer.writeAll(text[index .. end + 1]);
        }
        index = end + 1;
    }

    return aw.writer.buffered();
}

pub fn hasText(description: ?[]const u8) bool {
    const text = description orelse return false;
    return std.mem.trim(u8, text, " \t\r\n").len != 0;
}

pub fn writeInheritedReference(
    writer: *Io.Writer,
    owner_has_docs: bool,
    owner: []const u8,
    symbol: []const u8,
    indent: usize,
) !void {
    if (!owner_has_docs) return;
    try writer.splatByteAll(' ', indent);
    try writer.print("/// Inherited from {s}.{s}.\n", .{ owner, symbol });
}

fn tagReplacement(tag: []const u8, closing: bool) ?[]const u8 {
    if (closing) {
        if (std.mem.eql(u8, tag, "codeblock") or std.mem.eql(u8, tag, "codeblocks")) return "```";
        if (std.mem.eql(u8, tag, "code")) return "`";
        if (std.mem.eql(u8, tag, "b")) return "**";
        if (std.mem.eql(u8, tag, "i")) return "*";
        if (std.mem.eql(u8, tag, "gdscript") or std.mem.eql(u8, tag, "csharp")) return "";
        return null;
    }

    if (std.mem.eql(u8, tag, "codeblock") or std.mem.eql(u8, tag, "codeblocks")) return "```";
    if (std.mem.eql(u8, tag, "code")) return "`";
    if (std.mem.eql(u8, tag, "b")) return "**";
    if (std.mem.eql(u8, tag, "i")) return "*";
    if (std.mem.eql(u8, tag, "gdscript")) return "## gdscript";
    if (std.mem.eql(u8, tag, "csharp")) return "## csharp";
    return null;
}

test "markdown tags ignore attributes" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const result = try markdownText(arena_state.allocator(),
        \\[codeblock lang=text]
        \\hello
        \\[/codeblock]
        \\[code skip-lint]x[/code] [param y]
    );
    try std.testing.expectEqualStrings(
        \\```
        \\hello
        \\```
        \\`x` [param y]
    , result);
}

fn writeLine(writer: *Io.Writer, line: []const u8) !void {
    var start: usize = 0;
    for (line, 0..) |c, index| {
        if (c != '\t') continue;
        try writer.writeAll(line[start..index]);
        try writer.writeAll("    ");
        start = index + 1;
    }
    try writer.writeAll(line[start..]);
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
