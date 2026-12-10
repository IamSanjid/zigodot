const extension_api_path = "gd_interface/extension_api.json";
const interface_json_path = "gd_interface/gdextension_interface.json";
const bindgen_root = "src/godot/bindings";
const codegen_root = "src/godot";

test "output ownership manifests match the generated trees" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;
    const cache_root = try cache_mod.resolveRoot(arena, io, generated.cache_root);

    const schema = try load.loadExtensionApi(arena, io, extension_api_path);
    const interface_json = try load.loadInterface(arena, io, interface_json_path);
    const builtin_build_conf = std.meta.stringToEnum(
        BuildConfiguration,
        generated.builtin_build_conf,
    ) orelse return error.InvalidBuildConfiguration;
    const member_initialization = std.meta.stringToEnum(
        MemberInitialization,
        generated.member_initialization,
    ) orelse return error.InvalidMemberInitialization;

    const bindgen_opts: bindgen_options = .{
        .api = .{
            .extension_api_json = extension_api_path,
            .builtin_build_conf = builtin_build_conf,
            .member_initialization = member_initialization,
            .strip_deprecation = generated.strip_deprecation,
        },
        .interface_json = interface_json_path,
        .output_dir = bindgen_root,
    };
    var bindgen_custom_cache = bindgen_custom.Cache.init(arena, io);
    var bindgen_run_opts = bindgen_opts;
    bindgen_run_opts.custom_cache = &bindgen_custom_cache;
    const bindgen_templates_set = try bindgen_templates.load(arena, io, bindgen_options.default_custom_root);
    const bindgen_builtins = try bindgen_catalog.BuiltinCatalog.init(arena, io, schema, bindgen_run_opts);
    const bindgen_api = try Api.initWithInterface(
        arena,
        schema,
        builtin_build_conf,
        bindgen_builtins.entries,
        .{
            .names = .bindgen,
            .interface = try interface_types.Registry.init(arena, interface_json.types, false),
        },
    );
    const bindgen_planned = try bindgen_plan_build.build(arena, io, bindgen_api, bindgen_run_opts, &bindgen_templates_set);
    try bindgen_plan_verify.verify(&bindgen_planned, &bindgen_api, io, bindgen_run_opts, &bindgen_templates_set);
    const bindgen_set = try bindgen_output.plannedArtifacts(arena, &bindgen_planned);
    const bindgen_manifest = try bindgen_output.plannedManifest(arena, &bindgen_set, bindgen_opts);
    try checkRoot(
        arena,
        io,
        cache_root,
        bindgen_root,
        &bindgen_manifest,
        &bindgen_output.owned_subtrees,
        &bindgen_output.owned_files,
    );

    const codegen_opts: codegen_options = .{
        .api = .{
            .extension_api_json = extension_api_path,
            .builtin_build_conf = builtin_build_conf,
            .member_initialization = member_initialization,
            .strip_deprecation = generated.strip_deprecation,
        },
        .output_dir = codegen_root,
    };
    var codegen_custom_cache = codegen_custom.Cache.init(arena, io);
    var codegen_run_opts = codegen_opts;
    codegen_run_opts.custom_cache = &codegen_custom_cache;
    const codegen_templates_set = try codegen_templates.load(arena, io, codegen_options.default_custom_root);
    const codegen_builtins = try model_catalog.collect(arena, schema, builtin_build_conf);
    const codegen_api = try Api.initWithInterface(
        arena,
        schema,
        builtin_build_conf,
        codegen_builtins,
        .{
            .names = .codegen,
            .interface = try interface_types.Registry.init(arena, interface_json.types, false),
        },
    );
    const codegen_planned = try codegen_plan_build.build(arena, io, codegen_api, codegen_run_opts, &codegen_templates_set);
    try codegen_plan_verify.verify(&codegen_planned, &codegen_api, io, codegen_run_opts, &codegen_templates_set);
    const codegen_set = try codegen_output.plannedArtifacts(arena, &codegen_planned);
    const codegen_manifest = try codegen_output.plannedManifest(arena, &codegen_set, codegen_opts);
    try checkRoot(
        arena,
        io,
        cache_root,
        codegen_root,
        &codegen_manifest,
        &codegen_output.owned_subtrees,
        &codegen_output.owned_files,
    );
}

fn checkRoot(
    arena: std.mem.Allocator,
    io: Io,
    cache_root: []const u8,
    root: []const u8,
    expected: *const manifest_mod.Manifest,
    subtrees: []const []const u8,
    files: []const []const u8,
) !void {
    var loaded = manifest_mod.load(arena, io, cache_root, root) catch |err| {
        std.debug.print(
            "Ownership manifest for `{s}` under cache root `{s}` is unreadable: {}; regenerate with `zig build gen`\n",
            .{ root, cache_root, err },
        );
        return error.UnreadableManifest;
    };
    if (loaded) |*actual| {
        manifest_mod.check(arena, io, root, expected, actual) catch |err| {
            std.debug.print(
                "Generated tree `{s}` does not match its ownership manifest: {}\n",
                .{ root, err },
            );
            return err;
        };
        return;
    }

    if (try anyOwnedUnitExists(arena, io, root, subtrees, files)) {
        std.debug.print(
            "Generated output in `{s}` has no ownership manifest under cache root `{s}`; regenerate with `zig build gen`\n",
            .{ root, cache_root },
        );
        return error.MissingManifest;
    }
}

fn anyOwnedUnitExists(
    arena: std.mem.Allocator,
    io: Io,
    root: []const u8,
    subtrees: []const []const u8,
    files: []const []const u8,
) !bool {
    const cwd = Io.Dir.cwd();
    for (subtrees) |subtree| {
        const path = try std.fs.path.join(arena, &.{ root, subtree });
        cwd.access(io, path, .{}) catch continue;
        return true;
    }
    for (files) |file| {
        const path = try std.fs.path.join(arena, &.{ root, file });
        cwd.access(io, path, .{}) catch continue;
        return true;
    }
    return false;
}

const std = @import("std");
const Io = std.Io;

const generated = @import("generated_tree_options");
const cache_mod = @import("cache.zig");
const manifest_mod = @import("manifest.zig");

const load = @import("cli/load.zig");
const Api = @import("model/Api.zig").Api;
const model_catalog = @import("model/builtin_catalog.zig");
const BuildConfiguration = @import("model/build_configuration.zig").BuildConfiguration;
const interface_types = @import("model/interface_types.zig");

const MemberInitialization = @import("cli/api_options.zig").MemberInitialization;
const bindgen_options = @import("bindgen/Options.zig");
const bindgen_custom = @import("bindgen/custom.zig");
const bindgen_templates = @import("bindgen/templates.zig");
const bindgen_catalog = @import("bindgen/builtin_catalog.zig");
const bindgen_output = @import("bindgen/output.zig");
const bindgen_plan = @import("bindgen/plan.zig");
const bindgen_plan_build = @import("bindgen/plan/build.zig");
const bindgen_plan_verify = @import("bindgen/plan/verify.zig");
const codegen_options = @import("codegen/Options.zig");
const codegen_custom = @import("codegen/custom.zig");
const codegen_templates = @import("codegen/templates.zig");
const codegen_output = @import("codegen/output.zig");
const codegen_plan = @import("codegen/plan.zig");
const codegen_plan_build = @import("codegen/plan/build.zig");
const codegen_plan_verify = @import("codegen/plan/verify.zig");
