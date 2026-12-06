pub const writeFile = names.writeFile;
pub const writeConstant = names.writeConstant;
pub const writeEnumVariant = names.writeEnumVariant;
pub const writeArgument = names.writeArgument;
pub const writeField = names.writeField;
pub const writeProperty = names.writeProperty;
pub const writeMethod = names.writeMethod;
pub const writeFunc = names.writeFunc;
pub const writeTypeName = names.writeTypeName;
pub const writeSignal = names.writeSignal;

pub const Description = []const []const u8;

pub const Deprecated = struct {
    since: []const u8,
    message: ?[]const u8 = null,

    replace_with: ?[]const u8 = null,
};

pub fn writeDesc(
    writer: *Io.Writer,
    maybe_desc: ?Description,
    comptime indent: usize,
    comptime comment_slashes: usize,
) !void {
    const desc = maybe_desc orelse return;
    for (desc) |line| {
        try writer.splatByteAll(' ', indent);
        try writer.print("{s}", .{@as([comment_slashes]u8, @splat('/'))});
        try writer.print(" {s}\n", .{line});
    }
}

pub fn writeDeprecated(
    writer: *Io.Writer,
    maybe_deprecated: ?Deprecated,
    comptime indent: usize,
    comptime comment_slashes: usize,
) !void {
    const deprecated = maybe_deprecated orelse return;

    try writer.splatByteAll(' ', indent);
    try writer.print("{s}", .{@as([comment_slashes]u8, @splat('/'))});
    try writer.print(" Deprecated since {s}", .{deprecated.since});

    if (deprecated.replace_with) |replace_with| {
        try writer.print(", in favor of {s}", .{replace_with});
    }

    if (deprecated.message) |msg| {
        try writer.print(". {s}", .{msg});
        if (msg.len == 0 or msg[msg.len - 1] != '.') try writer.writeAll(".");
    } else {
        try writer.writeAll(".");
    }
    try writer.writeAll("\n");
}

const std = @import("std");
const Io = std.Io;

const names = @import("../model/names.zig");
