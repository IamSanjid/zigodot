pub fn run(arena: Allocator, io: Io, args: []const [:0]const u8) !void {
    var options = try Options.parseFromArgs(args);
    var custom_cache = custom_code.Cache.init(arena, io);
    options.custom_cache = &custom_cache;
    std.debug.print("Parsed options: {f}\n", .{options});

    const cache_root = try cache_mod.resolveRoot(arena, io, options.cache_root);

    benchmark.mark("input load");
    const schema = try load.loadExtensionApi(arena, io, options.api.extension_api_json);
    // Interface declarations let the shared resolver spell C types that leak
    // into the extension API; generated code reaches them through `bindings`.
    const interface_lookup = if (options.interface_json) |path|
        try interface_types.Registry.init(arena, (try load.loadInterface(arena, io, path)).types, false)
    else
        interface_types.Registry{};
    benchmark.mark("catalog/Api");
    std.debug.print("Parsed extension API JSON: builtin classes: {}, classes: {}, singletons: {}, native: {}, global constants: {}, global enums: {}\n", .{
        schema.builtin_classes.len,
        schema.classes.len,
        schema.singletons.len,
        schema.native_structures.len,
        schema.global_constants.len,
        schema.global_enums.len,
    });

    const catalog = try builtin_catalog.collect(arena, schema, options.api.builtin_build_conf);
    const api = try Api.initWithInterface(
        arena,
        schema,
        options.api.builtin_build_conf,
        catalog,
        .{ .names = .codegen, .interface = interface_lookup },
    );

    const templates = try template_mod.load(arena, io);
    try templates.validate(api.schema);

    const planned = try plan_build.build(arena, io, api, options, &templates);
    benchmark.mark("plan verify");
    try codegen_plan_verify.verify(&planned, &api, io, options, &templates);

    try validate.validate(arena, io, &planned, &templates, options.custom_cache);

    try custom_code.warnUnsupportedArtifacts(arena, io);

    const artifacts = try output.plannedArtifacts(arena, &planned);
    const planned_manifest = try output.plannedManifest(arena, &artifacts, options);

    var staging = try staging_mod.Staging.begin(arena, io, cache_root, options.output_dir);
    defer staging.deinit();

    const previous_manifest = try manifest_mod.loadPrevious(arena, io, cache_root, options.output_dir);
    const previous: ?*const manifest_mod.Manifest = if (previous_manifest) |*prev| prev else null;

    var staged_options = options;
    staged_options.output_dir = staging.root;
    benchmark.mark("render/stage");

    try dispatch.render(arena, io, &planned, staged_options, &templates);

    benchmark.mark("stage verify");
    try artifact_set.verifyStaged(arena, io, staging.root, &artifacts);
    benchmark.mark("commit");
    try staging.commit(&output.owned_subtrees, &output.owned_files);

    try manifest_mod.reconcile(arena, io, cache_root, options.output_dir, previous, &planned_manifest);
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const artifact_set = @import("../artifact_set.zig");
const benchmark = @import("../benchmark.zig");
const cache_mod = @import("../cache.zig");
const load = @import("../cli/load.zig");
const Api = @import("../model/Api.zig").Api;
const builtin_catalog = @import("../model/builtin_catalog.zig");
const interface_types = @import("../model/interface_types.zig");
const manifest_mod = @import("../manifest.zig");
const staging_mod = @import("../staging.zig");
const Options = @import("Options.zig");
const custom_code = @import("custom.zig");
const codegen_plan_verify = @import("plan/verify.zig");
const dispatch = @import("dispatch.zig");
const output = @import("output.zig");
const plan_build = @import("plan/build.zig");
const template_mod = @import("templates.zig");
const validate = @import("validate.zig");
