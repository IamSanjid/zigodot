//! Generated output-path vocabulary shared by lowering, plans, emit, and verifiers.
//! Paths are output layout relative to a backend's output root: class files
//! (`classes/<api_type>/<snake>.zig`), aggregators, utility and builtin files.
//! The qualified name is the dotted path inside the `classes` namespace
//! (`core.Engine`); a builtin's custom-section key (`builtins/<stem>.zig`) is
//! distinct from its backend-specific output directory.

pub const output_root = "classes";
pub const classesAggregatorFile = "classes/classes.zig";
pub const utilityAggregatorFile = "utility/utility.zig";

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
    try writer.writeByte('.');
    try writeQualifiedName(writer, class);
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

/// Output-relative path of the aggregator for one api folder, e.g. `classes/core/core.zig`.
pub fn writeApiAggregatorFile(writer: *Io.Writer, api_type: []const u8) !void {
    try writer.writeAll(output_root);
    try writer.writeByte('/');
    try writer.writeAll(api_type);
    try writer.writeByte('/');
    try writer.writeAll(api_type);
    try writer.writeAll(".zig");
}

pub fn apiAggregatorFile(arena: Allocator, api_type: []const u8) ![]const u8 {
    var buffer: Io.Writer.Allocating = .init(arena);
    try writeApiAggregatorFile(&buffer.writer, api_type);
    return buffer.written();
}

/// Output-relative path of a utility category file, e.g. `utility/math.zig`;
/// `category_file` is the category stem, without the `.zig` suffix.
pub fn writeUtilityFile(writer: *Io.Writer, category_file: []const u8) !void {
    try writer.writeAll("utility/");
    try writer.writeAll(category_file);
    try writer.writeAll(".zig");
}

pub fn utilityFile(arena: Allocator, category_file: []const u8) ![]const u8 {
    var buffer: Io.Writer.Allocating = .init(arena);
    try writeUtilityFile(&buffer.writer, category_file);
    return buffer.written();
}

/// Output-relative path of a builtin file under `dir`, e.g.
/// `builtins/generated/vector2.zig` for codegen's builtin output directory.
pub fn writeBuiltinFile(writer: *Io.Writer, dir: []const u8, stem: []const u8) !void {
    try writer.writeAll(dir);
    try writer.writeByte('/');
    try writer.writeAll(stem);
    try writer.writeAll(".zig");
}

pub fn builtinFile(arena: Allocator, dir: []const u8, stem: []const u8) ![]const u8 {
    var buffer: Io.Writer.Allocating = .init(arena);
    try writeBuiltinFile(&buffer.writer, dir, stem);
    return buffer.written();
}

/// Custom-section key of a builtin, `builtins/<stem>.zig`, independent of the
/// backend's builtin output directory (`builtinFile`).
pub fn writeCustomBuiltinPath(writer: *Io.Writer, stem: []const u8) !void {
    try writeBuiltinFile(writer, "builtins", stem);
}

pub fn customBuiltinPath(arena: Allocator, stem: []const u8) ![]const u8 {
    return builtinFile(arena, "builtins", stem);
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
    try std.testing.expectEqualStrings(
        "classes.core.Engine",
        try bindingName(arena, &.{ .name = "Engine", .api_type = "Core" }),
    );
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

test "aggregator, utility, and builtin files follow the output layout" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try std.testing.expectEqualStrings(
        "classes/core/core.zig",
        try apiAggregatorFile(arena, "core"),
    );
    try std.testing.expectEqualStrings("utility/math.zig", try utilityFile(arena, "math"));
    try std.testing.expectEqualStrings(
        "builtins/generated/vector2.zig",
        try builtinFile(arena, "builtins/generated", "vector2"),
    );
    try std.testing.expectEqualStrings(
        "builtins/vector2.zig",
        try builtinFile(arena, "builtins", "vector2"),
    );
    try std.testing.expectEqualStrings("classes/classes.zig", classesAggregatorFile);
    try std.testing.expectEqualStrings("utility/utility.zig", utilityAggregatorFile);

    var buffer: [64]u8 = undefined;
    var writer: Io.Writer = .fixed(&buffer);
    try writeApiAggregatorFile(&writer, "core");
    try std.testing.expectEqualStrings("classes/core/core.zig", writer.buffered());
}

test "builtin custom key stays distinct from the builtin output directory" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try std.testing.expectEqualStrings(
        "builtins/vector2.zig",
        try customBuiltinPath(arena, "vector2"),
    );
    try std.testing.expectEqualStrings(
        "builtins/generated/vector2.zig",
        try builtinFile(arena, "builtins/generated", "vector2"),
    );

    var buffer: [64]u8 = undefined;
    var writer: Io.Writer = .fixed(&buffer);
    try writeCustomBuiltinPath(&writer, "vector2");
    try std.testing.expectEqualStrings("builtins/vector2.zig", writer.buffered());

    var utility_buffer: [64]u8 = undefined;
    var utility_writer: Io.Writer = .fixed(&utility_buffer);
    try writeUtilityFile(&utility_writer, "math");
    try std.testing.expectEqualStrings("utility/math.zig", utility_writer.buffered());

    var builtin_buffer: [64]u8 = undefined;
    var builtin_writer: Io.Writer = .fixed(&builtin_buffer);
    try writeBuiltinFile(&builtin_writer, "builtins/generated", "vector2");
    try std.testing.expectEqualStrings("builtins/generated/vector2.zig", builtin_writer.buffered());
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const ExtensionApiJson = @import("../input/ExtensionApiJson.zig");
const names = @import("names.zig");
