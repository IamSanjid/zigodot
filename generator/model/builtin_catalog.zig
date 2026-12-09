pub const Entry = struct {
    name: []const u8,
    class: ?*const ExtensionApiJson.BuiltinClass,
    size: usize,
};

pub fn collect(arena: Allocator, api: ExtensionApiJson, config: BuildConfiguration) ![]Entry {
    const sizes = api.sizesFor(@tagName(config)) orelse {
        diagnostics.reportWith(
            .missing_builtin_sizes,
            .{ .input = .extension_api_json, .spelling = @tagName(config) },
            .err,
            "No builtin_class_sizes entry for {s}",
            .{@tagName(config)},
        );
        return error.MissingBuildConfiguration;
    };

    var entries: std.ArrayList(Entry) = .empty;
    for (api.builtin_classes) |*class| {
        if (type_rules.isBuiltinPrimitiveName(class.name)) continue;
        const size = findSize(sizes, class.name) orelse continue;
        if (size == 0) continue;
        try entries.append(arena, .{ .name = class.name, .class = class, .size = size });
    }
    return entries.toOwnedSlice(arena);
}

pub fn names(arena: Allocator, entries: []const Entry) ![]const []const u8 {
    const result = try arena.alloc([]const u8, entries.len);
    for (entries, 0..) |entry, index| result[index] = entry.name;
    return result;
}

pub fn findSize(sizes: ?[]const ExtensionApiJson.Size, name: []const u8) ?usize {
    const entries = sizes orelse return null;
    for (entries) |size| {
        if (std.mem.eql(u8, size.name, name)) return size.size;
    }
    return null;
}

pub fn findOffsets(
    offsets: ?[]const ExtensionApiJson.ClassOffsets,
    name: []const u8,
) ?[]const ExtensionApiJson.MemberOffset {
    const entries = offsets orelse return null;
    for (entries) |entry| {
        if (std.mem.eql(u8, entry.name, name)) return entry.members;
    }
    return null;
}

test "collect keeps declared builtins in order" {
    const src =
        \\{
        \\  "builtin_class_sizes": [
        \\    {
        \\      "build_configuration": "float_64",
        \\      "sizes": [
        \\        { "name": "Nil", "size": 0 },
        \\        { "name": "String", "size": 8 },
        \\        { "name": "Array", "size": 0 },
        \\        { "name": "StringName", "size": 8 }
        \\      ]
        \\    }
        \\  ],
        \\  "builtin_classes": [
        \\    { "name": "Nil" },
        \\    { "name": "bool" },
        \\    { "name": "String" },
        \\    { "name": "Signal" },
        \\    { "name": "Array" },
        \\    { "name": "StringName" }
        \\  ]
        \\}
    ;
    const parsed = try ExtensionApiJson.parse(std.testing.allocator, src);
    defer parsed.deinit();

    const entries = try collect(std.testing.allocator, parsed.value, .float_64);
    defer std.testing.allocator.free(entries);

    try std.testing.expectEqual(@as(usize, 2), entries.len);
    try std.testing.expectEqualStrings("String", entries[0].name);
    try std.testing.expectEqual(@as(usize, 8), entries[0].size);
    try std.testing.expect(entries[0].class != null);
    try std.testing.expectEqualStrings("StringName", entries[1].name);

    const collected_names = try names(std.testing.allocator, entries);
    defer std.testing.allocator.free(collected_names);
    try std.testing.expectEqual(@as(usize, 2), collected_names.len);
    try std.testing.expectEqualStrings("String", collected_names[0]);
    try std.testing.expectEqualStrings("StringName", collected_names[1]);
}

const std = @import("std");
const Allocator = std.mem.Allocator;

const diagnostics = @import("../diagnostics.zig");
const ExtensionApiJson = @import("../input/ExtensionApiJson.zig");
const BuildConfiguration = @import("build_configuration.zig").BuildConfiguration;
const type_rules = @import("types/rules.zig");
