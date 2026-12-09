pub const Entry = shared.Entry;

pub const BuiltinCatalog = struct {
    entries: []const Entry,

    pub fn init(arena: Allocator, io: Io, api: Api.Schema, options: Options) !BuiltinCatalog {
        const config = options.api.builtin_build_conf;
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
        try entries.appendSlice(arena, try shared.collect(arena, api, config));
        for (sizes) |size_entry| {
            if (type_rules.isBuiltinPrimitiveName(size_entry.name) or api.hasBuiltin(size_entry.name)) continue;
            if (size_entry.size == 0) continue;
            if (!try hasCustom(arena, io, options.custom_root, size_entry.name)) continue;
            try entries.append(arena, .{ .name = size_entry.name, .class = null, .size = size_entry.size });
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
    const file_name = try std.mem.concat(arena, u8, &.{ try names.snake(arena, name), ".zig" });
    const relative_path = try std.fmt.allocPrint(arena, "builtins/{s}", .{file_name});
    return (try custom_code.readForOutput(arena, io, custom_root, relative_path, null)) != null;
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const diagnostics = @import("../diagnostics.zig");
const Api = @import("../model/Api.zig");
const shared = @import("../model/builtin_catalog.zig");
const names = @import("../model/names.zig");
const type_rules = @import("../model/types/rules.zig");
const Options = @import("Options.zig");
const custom_code = @import("custom.zig");
