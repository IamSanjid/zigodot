pub const Entry = builtin_catalog.Entry;

pub const BuiltinCatalog = struct {
    entries: []const Entry,

    pub fn init(arena: Allocator, io: Io, api: Schema, options: Options) !BuiltinCatalog {
        const config = options.api.build_configuration;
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
        try entries.appendSlice(arena, try builtin_catalog.collect(arena, api, config));
        for (sizes) |size_entry| {
            if (type_rules.isBuiltinPrimitiveName(size_entry.name) or api.hasBuiltin(size_entry.name)) continue;
            if (size_entry.size == 0) continue;
            if (!try hasCustom(arena, io, options.custom_root, size_entry.name)) continue;
            try entries.append(arena, .{ .name = size_entry.name, .size = size_entry.size });
        }

        return .{ .entries = try entries.toOwnedSlice(arena) };
    }

    pub fn isGenerated(self: BuiltinCatalog, name: []const u8) bool {
        for (self.entries) |entry| {
            if (std.mem.eql(u8, entry.name, name)) return true;
        }
        return false;
    }
};

fn hasCustom(arena: Allocator, io: Io, custom_root: []const u8, name: []const u8) !bool {
    const relative_path = try class_path.customBuiltinPath(arena, try names.snake(arena, name));
    return (try custom_code.read(arena, io, custom_root, relative_path, null)) != null;
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const diagnostics = @import("../diagnostics.zig");
const model = @import("../model.zig");
const builtin_catalog = model.builtin_catalog;
const class_path = model.class_path;
const names = model.names;
const type_rules = model.types.rules;
const Schema = model.Api.Schema;
const Options = @import("Options.zig");
const custom_code = @import("custom.zig");
