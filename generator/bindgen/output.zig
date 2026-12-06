pub const owned_subtrees = [_][]const u8{
    "builtins",
    "classes",
    "utility",
};

pub const owned_files = [_][]const u8{
    "interface.zig",
    "constants.zig",
    "enums.zig",
    "native.zig",
    "singletons.zig",
};

pub fn plannedArtifacts(arena: Allocator, planned: *const plan.Plan) !artifact_set.Set {
    var set: artifact_set.Set = .init(arena);

    for (owned_files) |file| try set.add(file);

    for (planned.builtins) |builtin| {
        try set.add(try std.fmt.allocPrint(arena, "builtins/{s}.zig", .{
            try names.snake(arena, builtin.name),
        }));
    }
    try set.add("builtins/builtins.zig");
    try set.add("builtins/traits.zig");

    for (planned.classes) |planned_class| try set.add(planned_class.path);
    try set.add("classes/classes.zig");
    var api_types: std.ArrayList([]const u8) = .empty;
    for (planned.classes) |planned_class| {
        const api_type = planned_class.api_type orelse continue;
        if (imports_mod.contains(api_types.items, api_type)) continue;
        try api_types.append(arena, api_type);
        try set.add(try std.fmt.allocPrint(
            arena,
            "classes/{s}/{s}.zig",
            .{ api_type, api_type },
        ));
    }

    var categories: std.ArrayList([]const u8) = .empty;
    for (planned.utility_functions) |function| {
        if (imports_mod.contains(categories.items, function.category)) continue;
        try categories.append(arena, function.category);
        try set.add(try std.fmt.allocPrint(arena, "utility/{s}.zig", .{
            try names.snake(arena, function.category),
        }));
    }
    try set.add("utility/utility.zig");

    try set.seal();
    return set;
}

pub fn plannedManifest(
    arena: Allocator,
    artifacts: *const artifact_set.Set,
    options: Options,
) !manifest_mod.Manifest {
    std.debug.assert(artifacts.sealed);
    return manifest_mod.build(arena, .{
        .generator = "bindgen",
        .identity = &.{
            try std.fmt.allocPrint(arena, "builtin-build-conf={s}", .{@tagName(options.api.builtin_build_conf)}),
            try std.fmt.allocPrint(arena, "interface-import={s}", .{options.interface_import}),
            try std.fmt.allocPrint(arena, "member-initialization={s}", .{@tagName(options.api.member_initialization)}),
            try std.fmt.allocPrint(arena, "strip-deprecation={}", .{options.api.strip_deprecation}),
        },
        .subtrees = &owned_subtrees,
        .files = artifacts.paths.items,
    });
}

test "owned units stay inside the generated subtrees and top-level files" {
    try std.testing.expectEqual(@as(usize, 3), owned_subtrees.len);
    try std.testing.expectEqual(@as(usize, 5), owned_files.len);
}

const std = @import("std");
const Allocator = std.mem.Allocator;

const artifact_set = @import("../artifact_set.zig");
const imports_mod = @import("../emit/imports.zig");
const manifest_mod = @import("../manifest.zig");
const names = @import("../model/names.zig");
const Options = @import("Options.zig");
const plan = @import("plan.zig");
