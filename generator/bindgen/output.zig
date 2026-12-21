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

pub const spec: emit_output.Spec = .{
    .builtin_dir = "builtins",
    .extra_builtin_files = &.{
        "builtins/builtins.zig",
        "builtins/traits.zig",
    },
    .owned_files = &owned_files,
};

pub fn plannedArtifacts(arena: Allocator, planned: *const plan.Plan) !artifact_set.Set {
    const builtin_file_names = try arena.alloc([]const u8, planned.builtins.len);
    for (planned.builtins, builtin_file_names) |builtin, *file_name| {
        file_name.* = builtin.file_name;
    }
    const classes = try arena.alloc(emit_output.ClassArtifact, planned.classes.len);
    for (planned.classes, classes) |planned_class, *artifact| {
        artifact.* = .{ .path = planned_class.path, .api_type = planned_class.api_type };
    }
    const utility_categories = try arena.alloc(plan.UtilityCategory, planned.utility_functions.len);
    for (planned.utility_functions, utility_categories) |function, *category| {
        category.* = .{ .name = function.category, .file_name = function.category_file };
    }
    return emit_output.plannedArtifacts(arena, .{
        .builtin_file_names = builtin_file_names,
        .classes = classes,
        .utility_categories = utility_categories,
    }, spec);
}

pub fn plannedManifest(
    arena: Allocator,
    artifacts: *const artifact_set.Set,
    options: Options,
) !manifest_mod.Manifest {
    return emit_output.plannedManifest(arena, artifacts, "bindgen", &.{
        try std.fmt.allocPrint(arena, "build-configuration={s}", .{@tagName(options.api.build_configuration)}),
        try std.fmt.allocPrint(arena, "interface-import={s}", .{options.interface_import}),
        try std.fmt.allocPrint(arena, "member-initialization={s}", .{@tagName(options.api.member_initialization)}),
        try std.fmt.allocPrint(arena, "strip-deprecation={}", .{options.api.strip_deprecation}),
    }, &owned_subtrees);
}

test "owned units stay inside the generated subtrees and top-level files" {
    const expected_subtrees = [_][]const u8{ "builtins", "classes", "utility" };
    try std.testing.expectEqual(expected_subtrees.len, owned_subtrees.len);
    for (expected_subtrees, owned_subtrees) |expected, actual| {
        try std.testing.expectEqualStrings(expected, actual);
    }
    const expected_files = [_][]const u8{
        "interface.zig",
        "constants.zig",
        "enums.zig",
        "native.zig",
        "singletons.zig",
    };
    try std.testing.expectEqual(expected_files.len, owned_files.len);
    for (expected_files, owned_files) |expected, actual| {
        try std.testing.expectEqualStrings(expected, actual);
    }
}

const std = @import("std");
const Allocator = std.mem.Allocator;

const artifact_set = @import("../artifact_set.zig");
const emit = @import("../emit.zig");
const emit_output = emit.output;
const manifest_mod = @import("../manifest.zig");
const Options = @import("Options.zig");
const model = @import("../model.zig");
const plan = model.plan;
