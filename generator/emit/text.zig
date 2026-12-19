pub fn writeRaw(writer: *Io.Writer, code: []const u8) !void {
    if (code.len == 0) return;
    try writer.writeAll(code);
    if (code[code.len - 1] != '\n') try writer.writeByte('\n');
}

pub fn writeIndented(writer: *Io.Writer, code: []const u8, indent: usize) !void {
    if (code.len == 0) return;
    const body = if (code[code.len - 1] == '\n') code[0 .. code.len - 1] else code;
    var lines = std.mem.splitScalar(u8, body, '\n');
    while (lines.next()) |line| {
        if (line.len != 0) {
            try writer.splatByteAll(' ', indent);
            try writer.writeAll(line);
        }
        try writer.writeByte('\n');
    }
}

pub fn writeOptionalString(writer: *Io.Writer, value: ?[]const u8) !void {
    if (value) |string| {
        try writer.writeAll("\"");
        try names.writeEscaped(writer, string);
        try writer.writeAll("\"");
    } else {
        try writer.writeAll("null");
    }
}

const std = @import("std");
const Io = std.Io;

const model = @import("../model.zig");
const names = model.names;
