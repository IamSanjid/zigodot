pub const Entry = struct {
    file_name: []const u8,

    type_name: []const u8,
};

pub fn addEntry(arena: Allocator, entries: *std.ArrayList(Entry), type_name: []const u8) !void {
    try entries.append(arena, .{
        .file_name = try names.snake(arena, type_name),
        .type_name = type_name,
    });
}

pub fn sortEntries(entries: []Entry) void {
    std.mem.sort(Entry, entries, {}, struct {
        fn lessThan(_: void, a: Entry, b: Entry) bool {
            return std.mem.order(u8, a.file_name, b.file_name) == .lt;
        }
    }.lessThan);
}

pub fn sortNames(module_names: [][]const u8) void {
    std.mem.sort([]const u8, module_names, {}, struct {
        fn lessThan(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.order(u8, a, b) == .lt;
        }
    }.lessThan);
}

pub fn writeEntryAliases(writer: *Io.Writer, entries: []const Entry) !void {
    for (entries) |entry| {
        try writer.print("pub const {s} = @import(\"{s}.zig\");\n", .{ entry.file_name, entry.file_name });
        try writer.print("pub const {s} = {s}.{s};\n", .{ entry.type_name, entry.file_name, entry.type_name });
    }
}

pub fn writeApiTypeAliases(writer: *Io.Writer, api_types: []const []const u8) !void {
    for (api_types) |api_type| {
        try writer.writeAll("pub const ");
        try names.writeFile(writer, api_type);
        try writer.print(" = @import(\"{s}/{s}.zig\");\n", .{ api_type, api_type });
    }
}

pub fn writeCategoryAliases(writer: *Io.Writer, categories: []const UtilityCategory) !void {
    for (categories) |category| {
        try writer.writeAll("pub const ");
        try names.writeFile(writer, category.name);
        try writer.print(" = @import(\"{s}.zig\");\n", .{category.file_name});
    }
}

pub fn writePerApiTypeModule(writer: *Io.Writer, header: []const u8, entries: []const Entry) !void {
    try writer.writeAll(header);
    try writeEntryAliases(writer, entries);
}

pub fn writeRootClassModule(
    writer: *Io.Writer,
    header: []const u8,
    api_types: []const []const u8,
    classes_without_api_type: []const Entry,
) !void {
    try writer.writeAll(header);
    try writeApiTypeAliases(writer, api_types);
    try writeEntryAliases(writer, classes_without_api_type);
}

pub fn writeCategoryModule(
    writer: *Io.Writer,
    header: []const u8,
    categories: []const UtilityCategory,
) !void {
    try writer.writeAll(header);
    try writeCategoryAliases(writer, categories);
}

test "entry aliases render the generated module shape" {
    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();

    const entries = [_]Entry{
        .{ .file_name = "node", .type_name = "Node" },
        .{ .file_name = "node_2d", .type_name = "Node2D" },
    };
    try writeEntryAliases(&aw.writer, &entries);
    try std.testing.expectEqualStrings(
        "pub const node = @import(\"node.zig\");\n" ++
            "pub const Node = node.Node;\n" ++
            "pub const node_2d = @import(\"node_2d.zig\");\n" ++
            "pub const Node2D = node_2d.Node2D;\n",
        aw.writer.buffered(),
    );
}

test "entries sort by module file name" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var entries: std.ArrayList(Entry) = .empty;
    try addEntry(arena, &entries, "Node2D");
    try addEntry(arena, &entries, "Node");
    sortEntries(entries.items);

    try std.testing.expectEqualStrings("node", entries.items[0].file_name);
    try std.testing.expectEqualStrings("node2d", entries.items[1].file_name);
}

test "api-type and category aliases render the generated module shape" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();

    const api_types = [_][]const u8{ "core", "editor" };
    const categories = [_]UtilityCategory{.{ .name = "global_scope", .file_name = "global_scope" }};
    const entries = [_]Entry{.{ .file_name = "node", .type_name = "Node" }};
    try writePerApiTypeModule(&aw.writer, "// header\n", &entries);
    try writeRootClassModule(&aw.writer, "// header\n", &api_types, &entries);
    try writeCategoryModule(&aw.writer, "// header\n", &categories);
    try std.testing.expectEqualStrings(
        "// header\n" ++
            "pub const node = @import(\"node.zig\");\n" ++
            "pub const Node = node.Node;\n" ++
            "// header\n" ++
            "pub const core = @import(\"core/core.zig\");\n" ++
            "pub const editor = @import(\"editor/editor.zig\");\n" ++
            "pub const node = @import(\"node.zig\");\n" ++
            "pub const Node = node.Node;\n" ++
            "// header\n" ++
            "pub const global_scope = @import(\"global_scope.zig\");\n",
        aw.writer.buffered(),
    );
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const names = @import("../model/names.zig");
const model_plan = @import("../model/plan.zig");
const UtilityCategory = model_plan.UtilityCategory;
