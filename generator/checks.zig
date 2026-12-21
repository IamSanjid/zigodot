test "output ownership manifests match the generated trees" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;
    const cache_root = try cache_mod.resolveRoot(arena, io, generated.cache_root);
    const paths = checkPaths(generated);

    const schema = try load.loadExtensionApi(arena, io, paths.extension_api_json);
    const interface_json = try load.loadInterface(arena, io, paths.interface_json);
    const build_configuration = std.meta.stringToEnum(
        BuildConfiguration,
        generated.build_configuration,
    ) orelse return error.InvalidBuildConfiguration;
    const member_initialization = std.meta.stringToEnum(
        MemberInitialization,
        generated.member_initialization,
    ) orelse return error.InvalidMemberInitialization;

    const bindgen_opts = bindgenOptions(paths, build_configuration, member_initialization, generated.strip_deprecation);
    var bindgen_custom_cache = bindgen_custom.Cache.init(arena, io);
    var bindgen_run_opts = bindgen_opts;
    bindgen_run_opts.custom_cache = &bindgen_custom_cache;
    const bindgen_templates_set = try bindgen_templates.load(arena, io, bindgen_options.default_custom_root);
    const bindgen_builtins = try bindgen_catalog.BuiltinCatalog.init(arena, io, schema, bindgen_run_opts);
    const bindgen_api = try Api.initWithInterface(
        arena,
        schema,
        build_configuration,
        bindgen_builtins.entries,
        .{
            .names = .bindgen,
            .interface = try interface_types.Registry.init(arena, interface_json.types, false),
        },
    );
    const bindgen_planned = try bindgen_plan_build.build(arena, io, bindgen_api, bindgen_run_opts, &bindgen_templates_set);
    try bindgen_plan_verify.verify(&bindgen_planned);
    const bindgen_set = try bindgen_output.plannedArtifacts(arena, &bindgen_planned);
    const bindgen_manifest = try bindgen_output.plannedManifest(arena, &bindgen_set, bindgen_opts);
    try checkRoot(
        arena,
        io,
        cache_root,
        paths.bindgen_output_dir,
        &bindgen_manifest,
        &bindgen_output.owned_subtrees,
        &bindgen_output.owned_files,
    );

    const codegen_opts = codegenOptions(paths, build_configuration, member_initialization, generated.strip_deprecation);
    var codegen_custom_cache = codegen_custom.Cache.init(arena, io);
    var codegen_run_opts = codegen_opts;
    codegen_run_opts.custom_cache = &codegen_custom_cache;
    const codegen_templates_set = try codegen_templates.load(arena, io, codegen_options.default_custom_root);
    const codegen_builtins = try builtin_catalog.collect(arena, schema, build_configuration);
    const codegen_api = try Api.initWithInterface(
        arena,
        schema,
        build_configuration,
        codegen_builtins,
        .{
            .names = .codegen,
            .interface = try interface_types.Registry.init(arena, interface_json.types, false),
        },
    );
    const codegen_planned = try codegen_plan_build.build(arena, io, codegen_api, codegen_run_opts, &codegen_templates_set);
    try codegen_plan_verify.verify(&codegen_planned);
    const codegen_set = try codegen_output.plannedArtifacts(arena, &codegen_planned);
    const codegen_manifest = try codegen_output.plannedManifest(arena, &codegen_set, codegen_opts);
    try checkRoot(
        arena,
        io,
        cache_root,
        paths.codegen_output_dir,
        &codegen_manifest,
        &codegen_output.owned_subtrees,
        &codegen_output.owned_files,
    );
}

test "check option plumbing carries non-default paths and roots" {
    const paths = checkPaths(.{
        .extension_api_json = "probe/extension_api.json",
        .interface_json = "probe/gdextension_interface.json",
        .bindgen_output_dir = "probe/bindgen",
        .codegen_output_dir = "probe/codegen",
    });
    const bindgen = bindgenOptions(paths, .float_32, .zero, true);
    try std.testing.expectEqualStrings("probe/extension_api.json", bindgen.api.extension_api_json);
    try std.testing.expectEqualStrings("probe/gdextension_interface.json", bindgen.interface_json);
    try std.testing.expectEqualStrings("probe/bindgen", bindgen.output_dir);
    try std.testing.expectEqual(BuildConfiguration.float_32, bindgen.api.build_configuration);
    try std.testing.expectEqual(MemberInitialization.zero, bindgen.api.member_initialization);
    try std.testing.expect(bindgen.api.strip_deprecation);

    const codegen = codegenOptions(paths, .double_32, .undefined, true);
    try std.testing.expectEqualStrings("probe/extension_api.json", codegen.api.extension_api_json);
    try std.testing.expectEqualStrings("probe/gdextension_interface.json", codegen.interface_json.?);
    try std.testing.expectEqualStrings("probe/codegen", codegen.output_dir);
    try std.testing.expectEqual(BuildConfiguration.double_32, codegen.api.build_configuration);
    try std.testing.expectEqual(MemberInitialization.undefined, codegen.api.member_initialization);
    try std.testing.expect(codegen.api.strip_deprecation);
}

const CheckPaths = struct {
    extension_api_json: []const u8,
    interface_json: []const u8,
    bindgen_output_dir: []const u8,
    codegen_output_dir: []const u8,
};

fn checkPaths(options: anytype) CheckPaths {
    return .{
        .extension_api_json = options.extension_api_json,
        .interface_json = options.interface_json,
        .bindgen_output_dir = options.bindgen_output_dir,
        .codegen_output_dir = options.codegen_output_dir,
    };
}

fn bindgenOptions(
    paths: CheckPaths,
    build_configuration: BuildConfiguration,
    member_initialization: MemberInitialization,
    strip_deprecation: bool,
) bindgen_options {
    return .{
        .api = .{
            .extension_api_json = paths.extension_api_json,
            .build_configuration = build_configuration,
            .member_initialization = member_initialization,
            .strip_deprecation = strip_deprecation,
        },
        .interface_json = paths.interface_json,
        .output_dir = paths.bindgen_output_dir,
    };
}

fn codegenOptions(
    paths: CheckPaths,
    build_configuration: BuildConfiguration,
    member_initialization: MemberInitialization,
    strip_deprecation: bool,
) codegen_options {
    return .{
        .api = .{
            .extension_api_json = paths.extension_api_json,
            .build_configuration = build_configuration,
            .member_initialization = member_initialization,
            .strip_deprecation = strip_deprecation,
        },
        .interface_json = paths.interface_json,
        .output_dir = paths.codegen_output_dir,
    };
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

const cli = @import("cli.zig");
const load = cli.load;
const MemberInitialization = cli.api_options.MemberInitialization;
const model = @import("model.zig");
const Api = model.Api;
const builtin_catalog = model.builtin_catalog;
const BuildConfiguration = model.build_configuration.BuildConfiguration;
const interface_types = model.interface_types;

const bindgen_mod = @import("bindgen.zig");
const bindgen_options = bindgen_mod.Options;
const bindgen_custom = bindgen_mod.custom;
const bindgen_templates = bindgen_mod.templates;
const bindgen_catalog = bindgen_mod.builtin_catalog;
const bindgen_output = bindgen_mod.output;
const bindgen_plan_build = bindgen_mod.plan.build;
const bindgen_plan_verify = bindgen_mod.plan.verify;
const codegen_mod = @import("codegen.zig");
const codegen_options = codegen_mod.Options;
const codegen_custom = codegen_mod.custom;
const codegen_templates = codegen_mod.templates;
const codegen_output = codegen_mod.output;
const codegen_plan_build = codegen_mod.plan.build;
const codegen_plan_verify = codegen_mod.plan.verify;
