pub fn emit(writer: *Io.Writer, function: interface_plan.Function) !void {
    try common.writeDeprecated(writer, function.header.deprecated, 0, 3);
    try common.writeDesc(writer, function.header.description, 0, 3);

    try writer.print("pub const {s} = ?*const fn(", .{function.zig_name});
    for (function.arguments, 0..) |argument, index| {
        if (argument.name) |name| {
            try common.writeArgument(writer, name);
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

test "function typedefs write planned arguments and returns" {
    const arguments = [_]interface_plan.Argument{
        .{ .name = "p_instance", .zig = "?*anyopaque" },
        .{ .zig = "bool" },
    };
    const callback: interface_plan.Function = .{
        .header = .{
            .name = "GDExtensionClassSet",
            .description = &.{"Sets a property."},
        },
        .zig_name = "ClassSet",
        .arguments = &arguments,
        .return_value = .{ .zig = "bool" },
    };

    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try emit(&aw.writer, callback);
    try std.testing.expectEqualStrings(
        "/// Sets a property.\n" ++
            "pub const ClassSet = ?*const fn(p_instance: ?*anyopaque, bool) callconv(.c) bool;\n",
        aw.writer.buffered(),
    );

    const empty: interface_plan.Function = .{
        .header = .{ .name = "GDExtensionVoidCall" },
        .zig_name = "VoidCall",
        .arguments = &.{},
        .return_value = null,
    };
    var void_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer void_aw.deinit();
    try emit(&void_aw.writer, empty);
    try std.testing.expectEqualStrings(
        "pub const VoidCall = ?*const fn() callconv(.c) void;\n",
        void_aw.writer.buffered(),
    );
}

const std = @import("std");
const Io = std.Io;

const common = @import("common.zig");
const interface_plan = @import("interface_plan.zig");
