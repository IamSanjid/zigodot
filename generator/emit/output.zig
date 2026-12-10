pub const Spec = struct {
    builtin_dir: []const u8,

    extra_builtin_files: []const []const u8 = &.{},

    owned_files: []const []const u8,

    pub fn builtinDir(self: Spec, arena: Allocator, output_dir: []const u8) ![]const u8 {
        return std.fs.path.join(arena, &.{ output_dir, self.builtin_dir });
    }
};

pub const ClassArtifact = struct {
    path: []const u8,
    api_type: ?[]const u8,
};

pub const ArtifactInputs = struct {
    builtin_file_names: []const []const u8,
    classes: []const ClassArtifact,
    utility_categories: []const UtilityCategory,
};

pub fn plannedArtifacts(arena: Allocator, inputs: ArtifactInputs, spec: Spec) !artifact_set.Set {
    var set: artifact_set.Set = .init(arena);

    for (spec.owned_files) |file| try set.add(file);

    for (inputs.builtin_file_names) |file_name| {
        try set.add(try class_path.builtinFile(arena, spec.builtin_dir, file_name));
    }
    for (spec.extra_builtin_files) |file| try set.add(file);

    for (inputs.classes) |planned_class| try set.add(planned_class.path);
    try set.add(class_path.classesAggregatorFile);
    var api_types: std.ArrayList([]const u8) = .empty;
    for (inputs.classes) |planned_class| {
        const api_type = planned_class.api_type orelse continue;
        if (imports_mod.contains(api_types.items, api_type)) continue;
        try api_types.append(arena, api_type);
        try set.add(try class_path.apiAggregatorFile(arena, api_type));
    }

    var categories: std.ArrayList([]const u8) = .empty;
    for (inputs.utility_categories) |category| {
        if (imports_mod.contains(categories.items, category.name)) continue;
        try categories.append(arena, category.name);
        try set.add(try class_path.utilityFile(arena, category.file_name));
    }
    try set.add(class_path.utilityAggregatorFile);

    try set.seal();
    return set;
}

pub fn plannedManifest(
    arena: Allocator,
    artifacts: *const artifact_set.Set,
    generator: []const u8,
    identity: []const []const u8,
    subtrees: []const []const u8,
) !manifest_mod.Manifest {
    std.debug.assert(artifacts.sealed);
    return manifest_mod.build(arena, .{
        .generator = generator,
        .identity = identity,
        .subtrees = subtrees,
        .files = artifacts.paths.items,
    });
}

test "planned artifacts follow the backend spec" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const builtin_file_names = [_][]const u8{ "vector2", "string" };
    const classes = [_]ClassArtifact{
        .{ .path = "classes/core/node.zig", .api_type = null },
        .{ .path = "classes/editor/node_editor.zig", .api_type = "editor" },
    };
    const categories = [_]UtilityCategory{
        .{ .name = "Math", .file_name = "math" },
        .{ .name = "Math", .file_name = "math" },
        .{ .name = "General", .file_name = "general" },
    };

    const spec: Spec = .{
        .builtin_dir = "builtins/generated",
        .extra_builtin_files = &.{"builtins/builtins.zig"},
        .owned_files = &.{"constants.zig"},
    };
    try std.testing.expectEqualStrings("builtins/generated", try spec.builtinDir(arena, ""));

    const set = try plannedArtifacts(arena, .{
        .builtin_file_names = &builtin_file_names,
        .classes = &classes,
        .utility_categories = &categories,
    }, spec);

    try std.testing.expectEqual(@as(usize, 11), set.count());
    try std.testing.expect(set.contains("constants.zig"));
    try std.testing.expect(set.contains("builtins/generated/vector2.zig"));
    try std.testing.expect(set.contains("builtins/generated/string.zig"));
    try std.testing.expect(set.contains("builtins/builtins.zig"));
    try std.testing.expect(set.contains("classes/core/node.zig"));
    try std.testing.expect(set.contains("classes/editor/node_editor.zig"));
    try std.testing.expect(set.contains("classes/classes.zig"));
    try std.testing.expect(set.contains("classes/editor/editor.zig"));
    try std.testing.expect(set.contains("utility/math.zig"));
    try std.testing.expect(set.contains("utility/general.zig"));
    try std.testing.expect(set.contains("utility/utility.zig"));
}

const std = @import("std");
const Allocator = std.mem.Allocator;

const artifact_set = @import("../artifact_set.zig");
const manifest_mod = @import("../manifest.zig");
const class_path = @import("../model/class_path.zig");
const model_plan = @import("../model/plan.zig");
const UtilityCategory = model_plan.UtilityCategory;
const imports_mod = @import("imports.zig");
