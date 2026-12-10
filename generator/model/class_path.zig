//! Generated class path vocabulary shared by lowering, plans, and verifiers.
//! The file path is output layout (`classes/<api_type>/<snake>.zig`), relative
//! to a backend's output root; the qualified name is the dotted path inside the
//! `classes` namespace (`core.Engine`).

pub const output_root = "classes";

pub fn writeFile(writer: *Io.Writer, class: *const ExtensionApiJson.Class, root: []const u8) !void {
    try writer.writeAll(root);
    try writer.writeByte('/');
    if (class.api_type) |api_type| {
        try writer.writeAll(api_type);
        try writer.writeByte('/');
    }
    try names.writeSnake(writer, class.name);
    try writer.writeAll(".zig");
}

pub fn file(arena: Allocator, class: *const ExtensionApiJson.Class, root: []const u8) ![]const u8 {
    var buffer: Io.Writer.Allocating = .init(arena);
    try writeFile(&buffer.writer, class, root);
    return buffer.written();
}

/// Output-relative path of the class file a backend generates.
pub fn outputFile(arena: Allocator, class: *const ExtensionApiJson.Class) ![]const u8 {
    return file(arena, class, output_root);
}

/// Dotted binding path including the `classes` root, e.g. `classes.core.Engine`.
pub fn writeBindingName(writer: *Io.Writer, class: *const ExtensionApiJson.Class) !void {
    try writer.writeAll(output_root);
    if (class.api_type) |api_type| {
        try writer.writeByte('.');
        try writer.writeAll(api_type);
    }
    try writer.writeByte('.');
    try writer.writeAll(class.name);
}

pub fn bindingName(arena: Allocator, class: *const ExtensionApiJson.Class) ![]const u8 {
    var buffer: Io.Writer.Allocating = .init(arena);
    try writeBindingName(&buffer.writer, class);
    return buffer.written();
}

/// Dotted path inside the `classes` namespace, e.g. `core.Engine`.
pub fn writeQualifiedName(writer: *Io.Writer, class: *const ExtensionApiJson.Class) !void {
    if (class.api_type) |api_type| {
        try names.writeFile(writer, api_type);
        try writer.writeAll(".");
    }
    try names.writeRawIdent(writer, class.name);
}

test "class paths group by api type and snake-case the file name" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const grouped: ExtensionApiJson.Class = .{ .name = "TextServerManager", .api_type = "core" };
    const root: ExtensionApiJson.Class = .{ .name = "MainLoop" };
    try std.testing.expectEqualStrings(
        "classes/core/text_server_manager.zig",
        try file(arena, &grouped, output_root),
    );
    try std.testing.expectEqualStrings(
        "classes/main_loop.zig",
        try file(arena, &root, output_root),
    );
}

test "binding names keep the classes root" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const grouped: ExtensionApiJson.Class = .{ .name = "Engine", .api_type = "core" };
    const root: ExtensionApiJson.Class = .{ .name = "Performance" };
    try std.testing.expectEqualStrings("classes.core.Engine", try bindingName(arena, &grouped));
    try std.testing.expectEqualStrings("classes.Performance", try bindingName(arena, &root));

    var buffer: [64]u8 = undefined;
    var writer: Io.Writer = .fixed(&buffer);
    try writeBindingName(&writer, &grouped);
    try std.testing.expectEqualStrings("classes.core.Engine", writer.buffered());
}

test "qualified names drop the classes root" {
    var buffer: [64]u8 = undefined;
    var writer: Io.Writer = .fixed(&buffer);
    try writeQualifiedName(&writer, &.{ .name = "Engine", .api_type = "core" });
    try std.testing.expectEqualStrings("core.Engine", writer.buffered());

    var root_buffer: [64]u8 = undefined;
    var root_writer: Io.Writer = .fixed(&root_buffer);
    try writeQualifiedName(&root_writer, &.{ .name = "Performance" });
    try std.testing.expectEqualStrings("Performance", root_writer.buffered());
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const ExtensionApiJson = @import("../input/ExtensionApiJson.zig");
const names = @import("names.zig");
