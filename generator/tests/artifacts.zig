const extension_api_path = "gd_interface/extension_api.json";
const interface_json_path = "gd_interface/gdextension_interface.json";

const Roots = struct {
    bindgen: []const u8,
    codegen: []const u8,
};

/// Selects the source roots for the repository or generated-project layout at the current directory.
fn probeRoots(io: Io) Roots {
    const cwd = Io.Dir.cwd();
    if (pathExists(io, cwd, "src/godot/godot.zig")) {
        return .{ .bindgen = "src/godot/bindings", .codegen = "src/godot" };
    }
    if (pathExists(io, cwd, "src/godot.zig")) {
        return .{ .bindgen = "src/bindings", .codegen = "src" };
    }
    @panic("tests must run from the repository or a generated project root");
}

const golden_root = "generator/tests/fixtures/generated/codegen";

const bindgen_golden_root = "generator/tests/fixtures/generated/bindgen";
const codegen_golden_root = "generator/tests/fixtures/generated/codegen";

const whole_file_artifacts = [_][]const u8{
    "constants.zig",
    "enums.zig",
    "native.zig",
    "singletons.zig",
};

test "staged render fails verification on missing, empty and unplanned files" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmpRoot(arena, &tmp);

    var planned: artifact_set.Set = .init(arena);
    try planned.add("constants.zig");
    try planned.add("classes/classes.zig");
    try planned.seal();

    try writeFile(io, tmp.dir, "constants.zig", "// constants\n");
    try writeFile(io, tmp.dir, "classes/classes.zig", "// aggregator\n");
    try artifact_set.verifyStaged(arena, io, root, &planned);

    try writeFile(io, tmp.dir, "classes/stale.zig", "// stale\n");
    try std.testing.expectError(error.UnplannedArtifact, artifact_set.verifyStaged(arena, io, root, &planned));
    try tmp.dir.deleteFile(io, "classes/stale.zig");

    try writeFile(io, tmp.dir, "constants.zig", "");
    try std.testing.expectError(error.EmptyArtifact, artifact_set.verifyStaged(arena, io, root, &planned));
    try writeFile(io, tmp.dir, "constants.zig", "// constants\n");

    try tmp.dir.deleteFile(io, "classes/classes.zig");
    try std.testing.expectError(error.MissingArtifact, artifact_set.verifyStaged(arena, io, root, &planned));
}

test "commit replaces generated units and keeps unowned files" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const tmp_root = try tmpRoot(arena, &tmp);
    const state_root = try testCacheRoot(arena, &tmp);

    const output_dir = try std.fs.path.join(arena, &.{ tmp_root, "out" });
    try writeFile(io, tmp.dir, "out/keep.zig", "// hand-written\n");
    try writeFile(io, tmp.dir, "out/classes/removed.zig", "// stale generated\n");
    try writeFile(io, tmp.dir, "out/constants.zig", "// old constants\n");

    var staging = try staging_mod.Staging.begin(arena, io, state_root, output_dir);
    defer staging.deinit();
    const cwd = Io.Dir.cwd();
    try writeFile(io, cwd, try std.fs.path.join(arena, &.{ staging.root, "classes/fresh.zig" }), "// fresh\n");
    try writeFile(io, cwd, try std.fs.path.join(arena, &.{ staging.root, "constants.zig" }), "// new constants\n");

    var planned: artifact_set.Set = .init(arena);
    try planned.add("classes/fresh.zig");
    try planned.add("constants.zig");
    try planned.seal();
    try artifact_set.verifyStaged(arena, io, staging.root, &planned);

    try staging.commit(codegen_output.owned_subtrees[0..1], codegen_output.owned_files[0..1]);

    try expectExists(io, cwd, try std.fs.path.join(arena, &.{ output_dir, "keep.zig" }));
    try expectExists(io, cwd, try std.fs.path.join(arena, &.{ output_dir, "classes/fresh.zig" }));
    try std.testing.expect(!pathExists(io, cwd, try std.fs.path.join(arena, &.{ output_dir, "classes/removed.zig" })));
    const constants = try cwd.readFileAlloc(io, try std.fs.path.join(arena, &.{ output_dir, "constants.zig" }), arena, .unlimited);
    try std.testing.expectEqualStrings("// new constants\n", constants);
}

test "missing staged subtree fails before touching final output and preserves staging" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const output_dir = try std.fs.path.join(arena, &.{ try tmpRoot(arena, &tmp), "out" });
    const state_root = try testCacheRoot(arena, &tmp);
    try writeFile(io, tmp.dir, "out/classes/keep.zig", "// previous\n");

    var staging = try staging_mod.Staging.begin(arena, io, state_root, output_dir);
    defer staging.deinit();

    const subtree_units = [_][]const u8{"classes"};
    const no_files = [_][]const u8{};
    try std.testing.expectError(error.MissingArtifact, staging.commit(&subtree_units, &no_files));
    try std.testing.expect(staging.preserve);
    try expectExists(io, Io.Dir.cwd(), try std.fs.path.join(arena, &.{ output_dir, "classes/keep.zig" }));
    staging.preserve = false;
}

test "a run that fails before commit leaves the output tree untouched and removes staging" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const output_dir = try std.fs.path.join(arena, &.{ try tmpRoot(arena, &tmp), "out" });
    const state_root = try testCacheRoot(arena, &tmp);
    try writeFile(io, tmp.dir, "out/classes/keep.zig", "// previous\n");
    try writeFile(io, tmp.dir, "out/interface.zig", "// previous wrapper\n");

    var staging = try staging_mod.Staging.begin(arena, io, state_root, output_dir);
    const staging_root = staging.root;
    const cwd = Io.Dir.cwd();
    try writeFile(io, cwd, try std.fs.path.join(arena, &.{ staging_root, "classes/partial.zig" }), "// partial\n");
    staging.deinit();

    try expectExists(io, cwd, try std.fs.path.join(arena, &.{ output_dir, "classes/keep.zig" }));
    const wrapper_path = try std.fs.path.join(arena, &.{ output_dir, "interface.zig" });
    try std.testing.expectEqualStrings("// previous wrapper\n", try Io.Dir.cwd().readFileAlloc(io, wrapper_path, arena, .unlimited));
    try std.testing.expect(!pathExists(io, cwd, staging_root));
}

test "mid-render failure through the real bindgen run discards staging and preserves the previous tree" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    const interface_json = try load.loadInterface(arena, io, interface_json_path);
    const schema = try load.loadExtensionApi(arena, io, extension_api_path);
    const roots = probeRoots(io);
    const fixture_options: bindgen_options = .{
        .api = .{ .extension_api_json = extension_api_path, .build_configuration = .float_64 },
        .interface_json = interface_json_path,
        .output_dir = roots.bindgen,
    };
    const catalog = try bindgen_catalog.BuiltinCatalog.init(arena, io, schema, fixture_options);
    const api = try Api.initWithInterface(
        arena,
        schema,
        .float_64,
        catalog.entries,
        .{
            .names = .bindgen,
            .interface = try interface_types.Registry.init(arena, interface_json.types, false),
        },
    );

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const tmp_root = try tmpRoot(arena, &tmp);
    const output_dir = try std.fs.path.join(arena, &.{ tmp_root, "out" });

    try writeFile(io, tmp.dir, "out/interface.zig", "// previous wrapper\n");
    try writeFile(io, tmp.dir, "out/constants.zig", "// previous constants\n");
    try writeFile(io, tmp.dir, "out/classes/old.zig", "// previous class\n");
    try writeFile(io, tmp.dir, "out/keep.zig", "// hand written\n");

    var options = fixture_options;
    options.output_dir = output_dir;
    options.cache_root = try testCacheRoot(arena, &tmp);

    faults.reset();
    defer faults.reset();

    faults.fail_after_render_units = 4;

    try std.testing.expectError(
        error.TestInjectedRenderFailure,
        bindgen_emit.run(arena, io, interface_json, &api, options),
    );

    try std.testing.expectEqualStrings("// previous wrapper\n", try readFileAt(arena, io, output_dir, "interface.zig"));
    try std.testing.expectEqualStrings("// previous constants\n", try readFileAt(arena, io, output_dir, "constants.zig"));
    try std.testing.expectEqualStrings("// previous class\n", try readFileAt(arena, io, output_dir, "classes/old.zig"));
    try std.testing.expectEqualStrings("// hand written\n", try readFileAt(arena, io, output_dir, "keep.zig"));
    try std.testing.expect(!pathExists(io, Io.Dir.cwd(), try std.fs.path.join(arena, &.{ output_dir, "builtins" })));

    try expectNoStagingDirs(arena, io, tmp_root);
}

test "failed publish rename rolls the previous subtree back and keeps staging" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const output_dir = try std.fs.path.join(arena, &.{ try tmpRoot(arena, &tmp), "out" });
    const state_root = try testCacheRoot(arena, &tmp);
    try writeFile(io, tmp.dir, "out/classes/old.zig", "// previous\n");

    var staging = try staging_mod.Staging.begin(arena, io, state_root, output_dir);
    defer staging.deinit();
    const cwd = Io.Dir.cwd();
    try writeFile(io, cwd, try std.fs.path.join(arena, &.{ staging.root, "classes/fresh.zig" }), "// fresh\n");

    const subtree_units = [_][]const u8{"classes"};
    const no_files = [_][]const u8{};
    staging.fail_commit_unit = 0;
    try std.testing.expectError(error.TestInjectedCommitFailure, staging.commit(&subtree_units, &no_files));
    try std.testing.expect(staging.preserve);
    try expectExists(io, cwd, try std.fs.path.join(arena, &.{ output_dir, "classes/old.zig" }));
    try std.testing.expect(!pathExists(io, cwd, try std.fs.path.join(arena, &.{ output_dir, "classes/fresh.zig" })));
    try expectExists(io, cwd, try std.fs.path.join(arena, &.{ staging.root, "classes/fresh.zig" }));

    staging.fail_commit_unit = null;
    staging.preserve = false;
    try staging.commit(&subtree_units, &no_files);
    try expectExists(io, cwd, try std.fs.path.join(arena, &.{ output_dir, "classes/fresh.zig" }));
    try std.testing.expect(!pathExists(io, cwd, try std.fs.path.join(arena, &.{ output_dir, "classes/old.zig" })));
}

test "commit failure during publish rolls every owned unit back" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const output_dir = try std.fs.path.join(arena, &.{ try tmpRoot(arena, &tmp), "out" });
    const state_root = try testCacheRoot(arena, &tmp);

    try writeFile(io, tmp.dir, "out/classes/old.zig", "// previous class\n");
    try writeFile(io, tmp.dir, "out/builtins/generated/old.zig", "// previous builtin\n");
    try writeFile(io, tmp.dir, "out/utility/old.zig", "// previous utility\n");
    for (codegen_output.owned_files) |file| {
        try writeFile(io, tmp.dir, try std.fs.path.join(arena, &.{ "out", file }), "// previous file\n");
    }
    try writeFile(io, tmp.dir, "out/keep.zig", "// hand written\n");
    try writeFile(io, tmp.dir, "out/builtins/keep.zig", "// hand written builtin root\n");

    var staging = try staging_mod.Staging.begin(arena, io, state_root, output_dir);
    defer staging.deinit();
    const cwd = Io.Dir.cwd();
    try writeFile(io, cwd, try std.fs.path.join(arena, &.{ staging.root, "classes/fresh.zig" }), "// new class\n");
    try writeFile(io, cwd, try std.fs.path.join(arena, &.{ staging.root, "builtins/generated/fresh.zig" }), "// new builtin\n");
    try writeFile(io, cwd, try std.fs.path.join(arena, &.{ staging.root, "utility/fresh.zig" }), "// new utility\n");
    for (codegen_output.owned_files) |file| {
        try writeFile(io, cwd, try std.fs.path.join(arena, &.{ staging.root, file }), "// new file\n");
    }

    var planned: artifact_set.Set = .init(arena);
    for (codegen_output.owned_subtrees) |subtree| {
        if (std.mem.eql(u8, subtree, "classes")) {
            try planned.add("classes/fresh.zig");
        } else if (std.mem.eql(u8, subtree, "builtins/generated")) {
            try planned.add("builtins/generated/fresh.zig");
        } else if (std.mem.eql(u8, subtree, "utility")) {
            try planned.add("utility/fresh.zig");
        } else unreachable;
    }
    for (codegen_output.owned_files) |file| try planned.add(file);
    try planned.seal();
    try artifact_set.verifyStaged(arena, io, staging.root, &planned);

    staging.fail_commit_unit = 4;
    try std.testing.expectError(error.TestInjectedCommitFailure, staging.commit(&codegen_output.owned_subtrees, &codegen_output.owned_files));
    try std.testing.expect(staging.preserve);

    try std.testing.expectEqualStrings("// previous class\n", try readFileAt(arena, io, output_dir, "classes/old.zig"));
    try std.testing.expectEqualStrings("// previous builtin\n", try readFileAt(arena, io, output_dir, "builtins/generated/old.zig"));
    try std.testing.expectEqualStrings("// previous utility\n", try readFileAt(arena, io, output_dir, "utility/old.zig"));
    for (codegen_output.owned_files) |file| {
        try std.testing.expectEqualStrings("// previous file\n", try readFileAt(arena, io, output_dir, file));
    }
    try std.testing.expectEqualStrings("// hand written\n", try readFileAt(arena, io, output_dir, "keep.zig"));
    try std.testing.expectEqualStrings("// hand written builtin root\n", try readFileAt(arena, io, output_dir, "builtins/keep.zig"));

    for ([_][]const u8{
        "classes/fresh.zig",
        "builtins/generated/fresh.zig",
        "utility/fresh.zig",
    }) |path| {
        try std.testing.expect(!pathExists(io, cwd, try std.fs.path.join(arena, &.{ output_dir, path })));
    }

    const journal = try readFileAt(arena, io, staging.root, "journal");
    try std.testing.expect(std.mem.indexOf(u8, journal, "phase=rolled-back") != null);

    staging.fail_commit_unit = null;
    staging.preserve = false;
    try staging.commit(&codegen_output.owned_subtrees, &codegen_output.owned_files);
    try expectExists(io, cwd, try std.fs.path.join(arena, &.{ output_dir, "classes/fresh.zig" }));
    try std.testing.expectEqualStrings("// new class\n", try readFileAt(arena, io, output_dir, "classes/fresh.zig"));
    for (codegen_output.owned_files) |file| {
        try std.testing.expectEqualStrings("// new file\n", try readFileAt(arena, io, output_dir, file));
    }
    try std.testing.expect(!pathExists(io, cwd, try std.fs.path.join(arena, &.{ output_dir, "classes/old.zig" })));
}

test "concurrent runs on one output root are rejected by the run lock" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const output_dir = try std.fs.path.join(arena, &.{ try tmpRoot(arena, &tmp), "out" });
    const state_root = try testCacheRoot(arena, &tmp);

    {
        var first = try staging_mod.Staging.begin(arena, io, state_root, output_dir);
        defer first.deinit();
        try std.testing.expectError(error.OutputBusy, staging_mod.Staging.begin(arena, io, state_root, output_dir));
    }

    var next = try staging_mod.Staging.begin(arena, io, state_root, output_dir);
    next.deinit();
}

test "two runs delete artifacts dropped from the plan and keep hand-written siblings" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;
    const cwd = Io.Dir.cwd();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const output_dir = try std.fs.path.join(arena, &.{ try tmpRoot(arena, &tmp), "out" });
    const cache_root = try testCacheRoot(arena, &tmp);
    try writeFile(io, tmp.dir, "out/hand_written.zig", "// hand written\n");

    var first_plan: artifact_set.Set = .init(arena);
    try first_plan.add("classes/old.zig");
    try first_plan.add("constants.zig");
    try first_plan.add("singletons.zig");
    try first_plan.seal();
    const first_manifest = try testManifest(arena, &first_plan, &.{"classes"});
    {
        var staging = try staging_mod.Staging.begin(arena, io, cache_root, output_dir);
        defer staging.deinit();
        try writeFile(io, cwd, try std.fs.path.join(arena, &.{ staging.root, "classes/old.zig" }), "// old class\n");
        try writeFile(io, cwd, try std.fs.path.join(arena, &.{ staging.root, "constants.zig" }), "// constants v1\n");
        try writeFile(io, cwd, try std.fs.path.join(arena, &.{ staging.root, "singletons.zig" }), "// singletons v1\n");
        try artifact_set.verifyStaged(arena, io, staging.root, &first_plan);
        try staging.commit(&.{"classes"}, &.{ "constants.zig", "singletons.zig" });
        try manifest_mod.reconcile(arena, io, cache_root, output_dir, null, &first_manifest);
    }
    try expectExists(io, cwd, try std.fs.path.join(arena, &.{ output_dir, "singletons.zig" }));
    try std.testing.expect((try manifest_mod.load(arena, io, cache_root, output_dir)) != null);

    var second_plan: artifact_set.Set = .init(arena);
    try second_plan.add("classes/new.zig");
    try second_plan.add("constants.zig");
    try second_plan.seal();
    const second_manifest = try testManifest(arena, &second_plan, &.{"classes"});
    const previous = (try manifest_mod.load(arena, io, cache_root, output_dir)).?;
    {
        var staging = try staging_mod.Staging.begin(arena, io, cache_root, output_dir);
        defer staging.deinit();
        try writeFile(io, cwd, try std.fs.path.join(arena, &.{ staging.root, "classes/new.zig" }), "// new class\n");
        try writeFile(io, cwd, try std.fs.path.join(arena, &.{ staging.root, "constants.zig" }), "// constants v2\n");
        try artifact_set.verifyStaged(arena, io, staging.root, &second_plan);
        try staging.commit(&.{"classes"}, &.{"constants.zig"});
        try manifest_mod.reconcile(arena, io, cache_root, output_dir, &previous, &second_manifest);
    }

    try std.testing.expect(!pathExists(io, cwd, try std.fs.path.join(arena, &.{ output_dir, "classes/old.zig" })));
    try std.testing.expect(!pathExists(io, cwd, try std.fs.path.join(arena, &.{ output_dir, "singletons.zig" })));
    try expectExists(io, cwd, try std.fs.path.join(arena, &.{ output_dir, "classes/new.zig" }));
    try std.testing.expectEqualStrings("// hand written\n", try readFileAt(arena, io, output_dir, "hand_written.zig"));
    try std.testing.expectEqualStrings("// constants v2\n", try readFileAt(arena, io, output_dir, "constants.zig"));

    const persisted = (try manifest_mod.load(arena, io, cache_root, output_dir)).?;
    try std.testing.expectEqualStrings(
        try manifest_mod.encode(arena, &second_manifest),
        try manifest_mod.encode(arena, &persisted),
    );
}

test "a failed commit leaves the previous manifest and tree intact" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;
    const cwd = Io.Dir.cwd();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const output_dir = try std.fs.path.join(arena, &.{ try tmpRoot(arena, &tmp), "out" });
    const cache_root = try testCacheRoot(arena, &tmp);

    try writeFile(io, tmp.dir, "out/classes/old.zig", "// previous class\n");
    try writeFile(io, tmp.dir, "out/constants.zig", "// previous constants\n");
    var previous_plan: artifact_set.Set = .init(arena);
    try previous_plan.add("classes/old.zig");
    try previous_plan.add("constants.zig");
    try previous_plan.seal();
    const previous = try testManifest(arena, &previous_plan, &.{"classes"});
    try manifest_mod.write(arena, io, cache_root, output_dir, &previous);
    const previous_bytes = try manifest_mod.encode(arena, &previous);

    var staging = try staging_mod.Staging.begin(arena, io, cache_root, output_dir);
    defer staging.deinit();
    try writeFile(io, cwd, try std.fs.path.join(arena, &.{ staging.root, "classes/fresh.zig" }), "// fresh class\n");
    try writeFile(io, cwd, try std.fs.path.join(arena, &.{ staging.root, "constants.zig" }), "// new constants\n");

    staging.fail_commit_unit = 0;
    try std.testing.expectError(
        error.TestInjectedCommitFailure,
        staging.commit(&.{"classes"}, &.{"constants.zig"}),
    );
    staging.preserve = false;

    try std.testing.expectEqualStrings("// previous class\n", try readFileAt(arena, io, output_dir, "classes/old.zig"));
    try std.testing.expectEqualStrings("// previous constants\n", try readFileAt(arena, io, output_dir, "constants.zig"));
    try std.testing.expect(!pathExists(io, cwd, try std.fs.path.join(arena, &.{ output_dir, "classes/fresh.zig" })));

    const persisted = (try manifest_mod.load(arena, io, cache_root, output_dir)).?;
    try std.testing.expectEqualStrings(previous_bytes, try manifest_mod.encode(arena, &persisted));
}

test "codegen whole-file artifacts render byte-identically twice and match the golden fixture" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    const interface_json = try load.loadInterface(arena, io, interface_json_path);
    const schema = try load.loadExtensionApi(arena, io, extension_api_path);
    const roots = probeRoots(io);

    const options: codegen_options = .{
        .api = .{ .extension_api_json = extension_api_path, .build_configuration = .float_64 },
        .output_dir = roots.codegen,
    };
    const builtins = try builtin_catalog.collect(arena, schema, .float_64);
    const api = try Api.initWithInterface(
        arena,
        schema,
        .float_64,
        builtins,
        .{
            .names = .codegen,
            .interface = try interface_types.Registry.init(arena, interface_json.types, false),
        },
    );
    const templates = try codegen_templates.load(arena, io, codegen_options.default_custom_root);
    const planned = try codegen_plan_build.build(arena, io, api, options, &templates);
    try codegen_plan_verify.verify(&planned);
    try std.testing.expect(planned.globals.constants.len > 0);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const tmp_root = try tmpRoot(arena, &tmp);

    var runs: [2][]const u8 = undefined;
    for (&runs, [_][]const u8{ "run-a", "run-b" }) |*run, name| {
        const run_dir = try std.fs.path.join(arena, &.{ tmp_root, name });
        try Io.Dir.cwd().createDirPath(io, run_dir);
        var run_options = options;
        run_options.output_dir = run_dir;
        try codegen_artifacts.generateGlobals(arena, io, planned.globals, run_options);
        try codegen_artifacts.generateNative(arena, io, planned.native_structures, run_options);
        try codegen_artifacts.generateSingletons(arena, io, planned.singletons, run_options);
        run.* = run_dir;
    }

    var expected: artifact_set.Set = .init(arena);
    for (whole_file_artifacts) |file| try expected.add(file);
    try expected.seal();
    for (runs) |run| try artifact_set.verifyStaged(arena, io, run, &expected);

    for (whole_file_artifacts) |file| {
        const first = try readFileAt(arena, io, runs[0], file);
        const second = try readFileAt(arena, io, runs[1], file);

        try std.testing.expectEqualStrings(first, second);

        const golden = try readFileAt(arena, io, golden_root, file);
        try std.testing.expectEqualStrings(golden, first);
    }
}

test "class and builtin fixture renders are idempotent and match the golden artifacts" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;
    const roots = probeRoots(io);

    const interface_json = try load.loadInterface(arena, io, interface_json_path);
    const schema = try load.loadExtensionApi(arena, io, extension_api_path);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const tmp_root = try tmpRoot(arena, &tmp);

    const bindgen_opts: bindgen_options = .{
        .api = .{ .extension_api_json = extension_api_path, .build_configuration = .float_64 },
        .interface_json = interface_json_path,
        .output_dir = roots.bindgen,
    };
    const bindgen_catalog_entries = try bindgen_catalog.BuiltinCatalog.init(arena, io, schema, bindgen_opts);
    const bindgen_api = try Api.initWithInterface(
        arena,
        schema,
        .float_64,
        bindgen_catalog_entries.entries,
        .{
            .names = .bindgen,
            .interface = try interface_types.Registry.init(arena, interface_json.types, false),
        },
    );
    const bindgen_template_set = try bindgen_templates.load(arena, io, bindgen_options.default_custom_root);
    const bindgen_planned = try bindgen_plan_build.build(arena, io, bindgen_api, bindgen_opts, &bindgen_template_set);
    try bindgen_plan_verify.verify(&bindgen_planned);
    const bindgen_fixture = try fixturePlan(
        plan.Plan,
        arena,
        &bindgen_planned,
        &.{
            try findBuiltinIndex(&bindgen_planned, "variant"),
            try findBuiltinIndex(&bindgen_planned, "rid"),
        },
        try findClassIndex(&bindgen_planned, "classes/core/script_language.zig"),
    );

    const bindgen_full = try bindgen_output.plannedArtifacts(arena, &bindgen_fixture);
    const bindgen_expected = try dispatchExpectedSet(
        arena,
        &bindgen_fixture,
        &bindgen_full,
        "builtins/",
        &.{ "builtins/rid.zig", "builtins/variant.zig" },
        "classes/core/script_language.zig",
        true,
    );

    var bindgen_runs: [2][]const u8 = undefined;
    for (&bindgen_runs, [_][]const u8{ "bindgen-a", "bindgen-b" }) |*run_dir, name| {
        run_dir.* = try std.fs.path.join(arena, &.{ tmp_root, name });
        try Io.Dir.cwd().createDirPath(io, run_dir.*);
        var run_options = bindgen_opts;
        run_options.output_dir = run_dir.*;
        try bindgen_dispatch.render(arena, io, &bindgen_fixture, run_options, &bindgen_template_set);
        try artifact_set.verifyStaged(arena, io, run_dir.*, &bindgen_expected);
    }
    try expectRunsEqual(arena, io, &bindgen_expected, bindgen_runs[0], bindgen_runs[1]);
    try expectGolden(arena, io, bindgen_runs[0], bindgen_golden_root, "builtins/rid.zig");
    try expectGolden(arena, io, bindgen_runs[0], bindgen_golden_root, "classes/core/script_language.zig");

    const codegen_opts: codegen_options = .{
        .api = .{ .extension_api_json = extension_api_path, .build_configuration = .float_64 },
        .output_dir = roots.codegen,
    };
    const codegen_catalog_entries = try builtin_catalog.collect(arena, schema, .float_64);
    const codegen_api = try Api.initWithInterface(
        arena,
        schema,
        .float_64,
        codegen_catalog_entries,
        .{
            .names = .codegen,
            .interface = try interface_types.Registry.init(arena, interface_json.types, false),
        },
    );
    const codegen_template_set = try codegen_templates.load(arena, io, codegen_options.default_custom_root);
    const codegen_planned = try codegen_plan_build.build(arena, io, codegen_api, codegen_opts, &codegen_template_set);
    try codegen_plan_verify.verify(&codegen_planned);
    const codegen_fixture = try fixturePlan(
        plan.Plan,
        arena,
        &codegen_planned,
        &.{try findBuiltinIndex(&codegen_planned, "rid")},
        try findClassIndex(&codegen_planned, "classes/core/script_language.zig"),
    );
    const codegen_full = try codegen_output.plannedArtifacts(arena, &codegen_fixture);
    const codegen_expected = try dispatchExpectedSet(
        arena,
        &codegen_fixture,
        &codegen_full,
        "builtins/generated/",
        &.{"builtins/generated/rid.zig"},
        "classes/core/script_language.zig",
        false,
    );

    var codegen_runs: [2][]const u8 = undefined;
    for (&codegen_runs, [_][]const u8{ "codegen-a", "codegen-b" }) |*run_dir, name| {
        run_dir.* = try std.fs.path.join(arena, &.{ tmp_root, name });
        try Io.Dir.cwd().createDirPath(io, run_dir.*);
        var run_options = codegen_opts;
        run_options.output_dir = run_dir.*;
        try codegen_dispatch.render(arena, io, &codegen_fixture, run_options, &codegen_template_set);
        try artifact_set.verifyStaged(arena, io, run_dir.*, &codegen_expected);
    }
    try expectRunsEqual(arena, io, &codegen_expected, codegen_runs[0], codegen_runs[1]);
    try expectGolden(arena, io, codegen_runs[0], codegen_golden_root, "classes/core/script_language.zig");
}

test "planned artifact sets cover the generated trees exactly" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;
    const roots = probeRoots(io);

    const interface_json = try load.loadInterface(arena, io, interface_json_path);
    const schema = try load.loadExtensionApi(arena, io, extension_api_path);

    const bindgen_opts: bindgen_options = .{
        .api = .{ .extension_api_json = extension_api_path, .build_configuration = .float_64 },
        .interface_json = interface_json_path,
        .output_dir = roots.bindgen,
    };
    const bindgen_builtins = try bindgen_catalog.BuiltinCatalog.init(arena, io, schema, bindgen_opts);
    const bindgen_api = try Api.initWithInterface(
        arena,
        schema,
        .float_64,
        bindgen_builtins.entries,
        .{
            .names = .bindgen,
            .interface = try interface_types.Registry.init(arena, interface_json.types, false),
        },
    );
    const bindgen_template_set = try bindgen_templates.load(arena, io, bindgen_options.default_custom_root);
    const bindgen_planned = try bindgen_plan_build.build(arena, io, bindgen_api, bindgen_opts, &bindgen_template_set);
    try bindgen_plan_verify.verify(&bindgen_planned);
    const bindgen_set = try bindgen_output.plannedArtifacts(arena, &bindgen_planned);
    try expectOwnedUnits(&bindgen_set, &bindgen_output.owned_subtrees, &bindgen_output.owned_files);
    try std.testing.expect(bindgen_set.count() > 0);

    const codegen_opts: codegen_options = .{
        .api = .{ .extension_api_json = extension_api_path, .build_configuration = .float_64 },
        .output_dir = roots.codegen,
    };
    const codegen_builtins = try builtin_catalog.collect(arena, schema, .float_64);
    const codegen_api = try Api.initWithInterface(
        arena,
        schema,
        .float_64,
        codegen_builtins,
        .{
            .names = .codegen,
            .interface = try interface_types.Registry.init(arena, interface_json.types, false),
        },
    );
    const codegen_template_set = try codegen_templates.load(arena, io, codegen_options.default_custom_root);
    const codegen_planned = try codegen_plan_build.build(arena, io, codegen_api, codegen_opts, &codegen_template_set);
    try codegen_plan_verify.verify(&codegen_planned);
    const codegen_set = try codegen_output.plannedArtifacts(arena, &codegen_planned);
    try expectOwnedUnits(&codegen_set, &codegen_output.owned_subtrees, &codegen_output.owned_files);
    try std.testing.expect(codegen_set.count() > 0);

    const second_codegen_set = try codegen_output.plannedArtifacts(arena, &codegen_planned);
    try std.testing.expectEqual(codegen_set.count(), second_codegen_set.count());
    for (codegen_set.paths.items, second_codegen_set.paths.items) |first, second| {
        try std.testing.expectEqualStrings(first, second);
    }

    if (try anyOwnedUnitExists(arena, io, roots.bindgen, &bindgen_output.owned_subtrees, &bindgen_output.owned_files)) {
        const bindgen_actual = try collectOwnedTree(arena, io, roots.bindgen, &bindgen_output.owned_subtrees, &bindgen_output.owned_files);
        try artifact_set.verifyPaths(&bindgen_set, bindgen_actual);
        try expectNonEmptyArtifacts(arena, io, roots.bindgen, &bindgen_set);
    }
    if (try anyOwnedUnitExists(arena, io, roots.codegen, &codegen_output.owned_subtrees, &codegen_output.owned_files)) {
        const codegen_actual = try collectOwnedTree(arena, io, roots.codegen, &codegen_output.owned_subtrees, &codegen_output.owned_files);
        try artifact_set.verifyPaths(&codegen_set, codegen_actual);
        try expectNonEmptyArtifacts(arena, io, roots.codegen, &codegen_set);
    }
}

test "generated codegen tree never imports the retired runtime module" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;
    const roots = probeRoots(io);

    if (!try anyOwnedUnitExists(arena, io, roots.codegen, &codegen_output.owned_subtrees, &codegen_output.owned_files)) {
        return;
    }

    const generated = try collectOwnedTree(
        arena,
        io,
        roots.codegen,
        &codegen_output.owned_subtrees,
        &codegen_output.owned_files,
    );
    for (generated) |path| {
        const contents = try readFileAt(arena, io, roots.codegen, path);
        try std.testing.expect(std.mem.indexOf(u8, contents, "runtime.zig") == null);
    }
}

fn anyOwnedUnitExists(
    arena: std.mem.Allocator,
    io: Io,
    root: []const u8,
    subtrees: []const []const u8,
    files: []const []const u8,
) !bool {
    for (subtrees) |subtree| {
        if (pathExists(io, Io.Dir.cwd(), try std.fs.path.join(arena, &.{ root, subtree }))) return true;
    }
    for (files) |file| {
        if (pathExists(io, Io.Dir.cwd(), try std.fs.path.join(arena, &.{ root, file }))) return true;
    }
    return false;
}

fn collectOwnedTree(
    arena: std.mem.Allocator,
    io: Io,
    root: []const u8,
    subtrees: []const []const u8,
    files: []const []const u8,
) ![][]const u8 {
    var paths: std.ArrayList([]const u8) = .empty;
    const cwd = Io.Dir.cwd();

    for (subtrees) |subtree| {
        const subtree_root = try std.fs.path.join(arena, &.{ root, subtree });
        var dir = cwd.openDir(io, subtree_root, .{ .iterate = true }) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        defer dir.close(io);
        var walker = try dir.walk(arena);
        defer walker.deinit(io);
        while (try walker.next(io)) |entry| {
            if (entry.kind != .file) continue;
            const relative = try arena.dupe(u8, entry.path);
            for (relative) |*byte| {
                if (byte.* == std.fs.path.sep) byte.* = '/';
            }
            try paths.append(arena, try std.mem.concat(arena, u8, &.{ subtree, "/", relative }));
        }
    }
    for (files) |file| {
        const path = try std.fs.path.join(arena, &.{ root, file });
        if (pathExists(io, cwd, path)) try paths.append(arena, try arena.dupe(u8, file));
    }

    return paths.toOwnedSlice(arena);
}

test "run lock and manifest share the explicit state root, never the output tree" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;
    const cwd = Io.Dir.cwd();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const tmp_root = try tmpRoot(arena, &tmp);
    const output_dir = try std.fs.path.join(arena, &.{ tmp_root, "out" });
    const state_root = try testCacheRoot(arena, &tmp);
    const lock_path = try cache_mod.lockPath(arena, io, state_root, output_dir);
    const manifest_path = try cache_mod.manifestPath(arena, io, state_root, output_dir);
    const resolved_output = try cache_mod.resolveOutputRoot(arena, io, output_dir);

    try std.testing.expect(std.mem.startsWith(u8, lock_path, state_root));
    try std.testing.expect(std.mem.indexOf(u8, lock_path, cache_mod.locks_dir) != null);
    try std.testing.expect(std.mem.startsWith(u8, manifest_path, state_root));
    try std.testing.expect(std.mem.indexOf(u8, manifest_path, cache_mod.manifests_dir) != null);
    try std.testing.expect(!std.mem.startsWith(u8, lock_path, resolved_output));
    try std.testing.expect(!std.mem.startsWith(u8, manifest_path, resolved_output));

    var planned: artifact_set.Set = .init(arena);
    try planned.add("constants.zig");
    try planned.seal();
    const expected = try testManifest(arena, &planned, &.{});

    {
        var staging = try staging_mod.Staging.begin(arena, io, state_root, output_dir);
        defer staging.deinit();

        try expectExists(io, cwd, lock_path);
        try std.testing.expect(!pathExists(io, cwd, manifest_path));

        try std.testing.expect(!pathExists(io, cwd, try std.fs.path.join(arena, &.{
            std.fs.path.dirname(output_dir).?, ".generator-locks",
        })));

        try writeFile(io, cwd, try std.fs.path.join(arena, &.{ staging.root, "constants.zig" }), "// constants\n");
        try artifact_set.verifyStaged(arena, io, staging.root, &planned);
        try staging.commit(&.{}, &.{"constants.zig"});
        try manifest_mod.reconcile(arena, io, state_root, output_dir, null, &expected);
    }

    try expectExists(io, cwd, manifest_path);
    const loaded = (try manifest_mod.load(arena, io, state_root, output_dir)).?;

    try manifest_mod.check(arena, io, output_dir, &expected, &loaded);

    const other_state_root = try std.fs.path.join(arena, &.{ tmp_root, "cache-alt" });
    try std.testing.expect(!std.mem.eql(
        u8,
        lock_path,
        try cache_mod.lockPath(arena, io, other_state_root, output_dir),
    ));
    try std.testing.expect((try manifest_mod.load(arena, io, other_state_root, output_dir)) == null);

    var next = try staging_mod.Staging.begin(arena, io, state_root, output_dir);
    next.deinit();
    try expectExists(io, cwd, lock_path);
}

test "one output root shares one lock and manifest whatever local cache dirs the builds used" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;
    const cwd = Io.Dir.cwd();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const tmp_root = try tmpRoot(arena, &tmp);
    const output_dir = try std.fs.path.join(arena, &.{ tmp_root, "out" });

    const local_cache_a = try std.fs.path.join(arena, &.{ tmp_root, "local-cache-a" });
    const local_cache_b = try std.fs.path.join(arena, &.{ tmp_root, "local-cache-b" });
    const state_root = try testCacheRoot(arena, &tmp);
    const lock_path = try cache_mod.lockPath(arena, io, state_root, output_dir);
    const manifest_path = try cache_mod.manifestPath(arena, io, state_root, output_dir);

    try std.testing.expect(!std.mem.startsWith(u8, lock_path, local_cache_a));
    try std.testing.expect(!std.mem.startsWith(u8, lock_path, local_cache_b));
    try std.testing.expect(!std.mem.startsWith(u8, manifest_path, local_cache_a));
    try std.testing.expect(!std.mem.startsWith(u8, manifest_path, local_cache_b));

    var planned: artifact_set.Set = .init(arena);
    try planned.add("constants.zig");
    try planned.seal();
    const manifest = try testManifest(arena, &planned, &.{});

    {
        var staging = try staging_mod.Staging.begin(arena, io, state_root, output_dir);
        defer staging.deinit();

        try std.testing.expectError(
            error.OutputBusy,
            staging_mod.Staging.begin(arena, io, state_root, output_dir),
        );

        try writeFile(io, cwd, try std.fs.path.join(arena, &.{ staging.root, "constants.zig" }), "// constants\n");
        try staging.commit(&.{}, &.{"constants.zig"});
        try manifest_mod.reconcile(arena, io, state_root, output_dir, null, &manifest);
    }

    try expectExists(io, cwd, manifest_path);
    try std.testing.expect((try manifest_mod.load(arena, io, state_root, output_dir)) != null);

    var second = try staging_mod.Staging.begin(arena, io, state_root, output_dir);
    second.deinit();
}

test "one state root with different output roots does not contend" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const tmp_root = try tmpRoot(arena, &tmp);
    const state_root = try testCacheRoot(arena, &tmp);
    const first_output = try std.fs.path.join(arena, &.{ tmp_root, "out-a" });
    const second_output = try std.fs.path.join(arena, &.{ tmp_root, "out-b" });

    try std.testing.expect(!std.mem.eql(
        u8,
        try cache_mod.manifestPath(arena, io, state_root, first_output),
        try cache_mod.manifestPath(arena, io, state_root, second_output),
    ));

    try std.testing.expect(!std.mem.eql(
        u8,
        try cache_mod.lockPath(arena, io, state_root, first_output),
        try cache_mod.lockPath(arena, io, state_root, second_output),
    ));
    var first = try staging_mod.Staging.begin(arena, io, state_root, first_output);
    defer first.deinit();
    var second = try staging_mod.Staging.begin(arena, io, state_root, second_output);
    defer second.deinit();
}

test "explicit and relative output root spellings share one run lock" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const output_dir = try std.fs.path.join(arena, &.{ try tmpRoot(arena, &tmp), "out" });
    const state_root = try testCacheRoot(arena, &tmp);

    {
        var first = try staging_mod.Staging.begin(arena, io, state_root, output_dir);
        defer first.deinit();

        const other_output = try std.fs.path.join(arena, &.{ output_dir, "." });
        const absolute_output = try cache_mod.resolveOutputRoot(arena, io, output_dir);
        try std.testing.expectEqualStrings(
            try cache_mod.lockPath(arena, io, state_root, output_dir),
            try cache_mod.lockPath(arena, io, state_root, other_output),
        );
        try std.testing.expectError(
            error.OutputBusy,
            staging_mod.Staging.begin(arena, io, state_root, other_output),
        );
        try std.testing.expectError(
            error.OutputBusy,
            staging_mod.Staging.begin(arena, io, state_root, absolute_output),
        );
    }
}

test "run lock leaves no generator-locks directory beside the output root" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;
    const cwd = Io.Dir.cwd();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const output_dir = try std.fs.path.join(arena, &.{ try tmpRoot(arena, &tmp), "out" });
    const state_root = try testCacheRoot(arena, &tmp);

    var staging = try staging_mod.Staging.begin(arena, io, state_root, output_dir);
    defer staging.deinit();

    const parent = std.fs.path.dirname(output_dir).?;
    try std.testing.expect(!pathExists(io, cwd, try std.fs.path.join(arena, &.{ parent, ".generator-locks" })));
    try expectExists(io, cwd, try cache_mod.lockPath(arena, io, state_root, output_dir));
    const gitignore = try cwd.readFileAlloc(io, ".gitignore", arena, .unlimited);
    try std.testing.expect(std.mem.indexOf(u8, gitignore, "generator-locks") == null);
}

fn tmpRoot(arena: std.mem.Allocator, tmp: *const std.testing.TmpDir) ![]const u8 {
    return std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{&tmp.sub_path});
}

fn testCacheRoot(arena: std.mem.Allocator, tmp: *const std.testing.TmpDir) ![]const u8 {
    return std.fs.path.join(arena, &.{ try tmpRoot(arena, tmp), "cache" });
}

fn testManifest(
    arena: std.mem.Allocator,
    planned: *const artifact_set.Set,
    subtrees: []const []const u8,
) !manifest_mod.Manifest {
    return manifest_mod.build(arena, .{
        .generator = "codegen",
        .identity = &.{"strip-deprecation=false"},
        .subtrees = subtrees,
        .files = planned.paths.items,
    });
}

fn writeFile(io: Io, dir: Io.Dir, path: []const u8, contents: []const u8) !void {
    if (std.fs.path.dirname(path)) |parent| try dir.createDirPath(io, parent);
    const file = try dir.createFile(io, path, .{});
    defer file.close(io);
    try file.writeStreamingAll(io, contents);
}

fn readFileAt(arena: std.mem.Allocator, io: Io, dir: []const u8, file: []const u8) ![]const u8 {
    const path = try std.fs.path.join(arena, &.{ dir, file });
    return Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited);
}

fn pathExists(io: Io, dir: Io.Dir, path: []const u8) bool {
    dir.access(io, path, .{}) catch return false;
    return true;
}

fn expectExists(io: Io, dir: Io.Dir, path: []const u8) !void {
    try std.testing.expect(pathExists(io, dir, path));
}

fn fixturePlan(
    comptime Plan: type,
    arena: std.mem.Allocator,
    base: *const Plan,
    builtin_indices: []const usize,
    class_index: usize,
) !Plan {
    const Class = std.meta.Child(@TypeOf(base.classes));
    const Declaration = std.meta.Child(@TypeOf(base.declarations));

    const selected = base.classes[class_index];
    var class_list: std.ArrayList(Class) = .empty;
    try class_list.append(arena, selected);
    for (selected.ancestors) |ancestor_name| {
        for (base.classes) |candidate| {
            if (std.mem.eql(u8, candidate.name, ancestor_name)) {
                try class_list.append(arena, candidate);
                break;
            }
        }
    }
    const classes = try class_list.toOwnedSlice(arena);
    if (@hasField(Class, "method_exposures")) {
        const Exposure = std.meta.Child(@TypeOf(selected.method_exposures));
        const exposures = try arena.dupe(Exposure, selected.method_exposures);
        for (exposures) |*exposure| {
            const owner_name = base.classes[exposure.owner_class_index].name;
            for (classes, 0..) |candidate, candidate_index| {
                if (std.mem.eql(u8, candidate.name, owner_name)) {
                    exposure.owner_class_index = candidate_index;
                    break;
                }
            }
        }
        classes[0].method_exposures = exposures;
    }
    if (@hasField(Class, "constant_exposures")) {
        const Exposure = std.meta.Child(@TypeOf(selected.constant_exposures));
        const exposures = try arena.dupe(Exposure, selected.constant_exposures);
        for (exposures) |*exposure| {
            const owner_name = base.classes[exposure.owner_class_index].name;
            for (classes, 0..) |candidate, candidate_index| {
                if (std.mem.eql(u8, candidate.name, owner_name)) {
                    exposure.owner_class_index = candidate_index;
                    break;
                }
            }
        }
        classes[0].constant_exposures = exposures;
    }
    if (@hasField(Class, "property_exposures")) {
        const Exposure = std.meta.Child(@TypeOf(selected.property_exposures));
        const exposures = try arena.dupe(Exposure, selected.property_exposures);
        for (exposures) |*exposure| {
            const owner_name = base.classes[exposure.owner_class_index].name;
            for (classes, 0..) |candidate, candidate_index| {
                if (std.mem.eql(u8, candidate.name, owner_name)) {
                    exposure.owner_class_index = candidate_index;
                    break;
                }
            }
        }
        classes[0].property_exposures = exposures;
    }
    if (@hasField(Class, "signal_exposures")) {
        const Exposure = std.meta.Child(@TypeOf(selected.signal_exposures));
        const exposures = try arena.dupe(Exposure, selected.signal_exposures);
        for (exposures) |*exposure| {
            const owner_name = base.classes[exposure.owner_class_index].name;
            for (classes, 0..) |candidate, candidate_index| {
                if (std.mem.eql(u8, candidate.name, owner_name)) {
                    exposure.owner_class_index = candidate_index;
                    break;
                }
            }
        }
        classes[0].signal_exposures = exposures;
    }
    if (@hasField(Class, "virtual_exposures")) {
        const Exposure = std.meta.Child(@TypeOf(selected.virtual_exposures));
        const exposures = try arena.dupe(Exposure, selected.virtual_exposures);
        for (exposures) |*exposure| {
            const owner_name = base.classes[exposure.owner_class_index].name;
            for (classes, 0..) |candidate, candidate_index| {
                if (std.mem.eql(u8, candidate.name, owner_name)) {
                    exposure.owner_class_index = candidate_index;
                    break;
                }
            }
        }
        classes[0].virtual_exposures = exposures;
    }
    const declarations = try arena.alloc(Declaration, builtin_indices.len + 1);
    for (builtin_indices, 0..) |builtin_index, index| {
        declarations[index] = .{ .builtin = &base.builtins[builtin_index] };
    }
    declarations[builtin_indices.len] = .{ .class = &classes[0] };
    var fixture = base.*;
    fixture.declarations = declarations;
    fixture.classes = classes;
    return fixture;
}

fn dispatchExpectedSet(
    arena: std.mem.Allocator,
    planned: *const plan.Plan,
    full: *const artifact_set.Set,
    builtin_prefix: []const u8,
    rendered_builtins: []const []const u8,
    rendered_class: []const u8,
    exclude_wrapper: bool,
) !artifact_set.Set {
    var excluded: std.ArrayList([]const u8) = .empty;
    if (exclude_wrapper) try excluded.append(arena, "interface.zig");
    for (planned.builtins) |builtin| {
        const path = try std.fmt.allocPrint(arena, "{s}{s}.zig", .{
            builtin_prefix,
            builtin.file_name,
        });
        if (!containsArtifact(rendered_builtins, path)) try excluded.append(arena, path);
    }
    for (planned.classes) |planned_class| {
        if (!std.mem.eql(u8, planned_class.path, rendered_class)) {
            try excluded.append(arena, planned_class.path);
        }
    }
    return withoutArtifacts(arena, full, excluded.items);
}

fn containsArtifact(haystack: []const []const u8, needle: []const u8) bool {
    for (haystack) |entry| {
        if (std.mem.eql(u8, entry, needle)) return true;
    }
    return false;
}

fn findBuiltinIndex(
    planned: *const plan.Plan,
    file_name: []const u8,
) !usize {
    for (planned.builtins, 0..) |builtin, index| {
        if (std.mem.eql(u8, builtin.file_name, file_name)) return index;
    }
    return error.TestExpectedBuiltinMissing;
}

fn findClassIndex(planned: *const plan.Plan, path: []const u8) !usize {
    for (planned.classes, 0..) |planned_class, index| {
        if (std.mem.eql(u8, planned_class.path, path)) return index;
    }
    return error.TestExpectedClassMissing;
}

fn withoutArtifacts(
    arena: std.mem.Allocator,
    full: *const artifact_set.Set,
    excluded: []const []const u8,
) !artifact_set.Set {
    var set: artifact_set.Set = .init(arena);
    for (full.paths.items) |path| {
        var skip = false;
        for (excluded) |excluded_path| {
            if (std.mem.eql(u8, path, excluded_path)) skip = true;
        }
        if (!skip) try set.add(path);
    }
    try set.seal();
    return set;
}

fn expectOwnedUnits(
    set: *const artifact_set.Set,
    subtrees: []const []const u8,
    files: []const []const u8,
) !void {
    for (files) |file| try std.testing.expect(set.contains(file));
    for (subtrees) |subtree| {
        var found = false;
        for (set.paths.items) |path| {
            if (isUnderSubtree(path, subtree)) {
                found = true;
                break;
            }
        }
        try std.testing.expect(found);
    }
    for (set.paths.items) |path| {
        var owned = false;
        for (files) |file| {
            if (std.mem.eql(u8, path, file)) {
                owned = true;
                break;
            }
        }
        if (!owned) {
            for (subtrees) |subtree| {
                if (isUnderSubtree(path, subtree)) {
                    owned = true;
                    break;
                }
            }
        }
        try std.testing.expect(owned);
    }
}

fn isUnderSubtree(path: []const u8, subtree: []const u8) bool {
    return std.mem.startsWith(u8, path, subtree) and
        path.len > subtree.len and path[subtree.len] == '/';
}

fn expectRunsEqual(
    arena: std.mem.Allocator,
    io: Io,
    artifacts: *const artifact_set.Set,
    first_dir: []const u8,
    second_dir: []const u8,
) !void {
    for (artifacts.paths.items) |path| {
        const first = try readFileAt(arena, io, first_dir, path);
        const second = try readFileAt(arena, io, second_dir, path);
        try std.testing.expectEqualStrings(first, second);
    }
}

fn expectGolden(
    arena: std.mem.Allocator,
    io: Io,
    run_dir: []const u8,
    golden_dir: []const u8,
    artifact: []const u8,
) !void {
    const rendered = try readFileAt(arena, io, run_dir, artifact);
    const golden = try readFileAt(arena, io, golden_dir, artifact);
    try std.testing.expectEqualStrings(golden, rendered);
}

fn expectNoStagingDirs(arena: std.mem.Allocator, io: Io, parent: []const u8) !void {
    var dir = try Io.Dir.cwd().openDir(io, parent, .{ .iterate = true });
    defer dir.close(io);
    var iterator = dir.iterate();
    while (try iterator.next(io)) |entry| {
        _ = arena;
        try std.testing.expect(!std.mem.startsWith(u8, entry.name, ".generator-staging-"));
    }
}

fn expectNonEmptyArtifacts(
    arena: std.mem.Allocator,
    io: Io,
    root: []const u8,
    artifacts: *const artifact_set.Set,
) !void {
    const cwd = Io.Dir.cwd();
    for (artifacts.paths.items) |path| {
        const full_path = try std.fs.path.join(arena, &.{ root, path });
        const stat = try cwd.statFile(io, full_path, .{});
        try std.testing.expect(stat.size > 0);
    }
}

const std = @import("std");
const Io = std.Io;

const artifact_set = @import("../artifact_set.zig");
const bindgen = @import("../bindgen.zig");
const bindgen_options = bindgen.Options;
const bindgen_catalog = bindgen.builtin_catalog;
const bindgen_dispatch = bindgen.dispatch;
const bindgen_emit = bindgen.emit;
const bindgen_output = bindgen.output;
const bindgen_plan_build = bindgen.plan.build;
const bindgen_plan_verify = bindgen.plan.verify;
const bindgen_templates = bindgen.templates;
const cache_mod = @import("../cache.zig");
const cli = @import("../cli.zig");
const load = cli.load;
const codegen = @import("../codegen.zig");
const codegen_options = codegen.Options;
const codegen_artifacts = codegen.artifacts;
const codegen_dispatch = codegen.dispatch;
const codegen_output = codegen.output;
const codegen_plan_build = codegen.plan.build;
const codegen_plan_verify = codegen.plan.verify;
const codegen_templates = codegen.templates;
const faults = @import("../faults.zig");
const manifest_mod = @import("../manifest.zig");
const model = @import("../model.zig");
const Api = model.Api;
const builtin_catalog = model.builtin_catalog;
const interface_types = model.interface_types;
const plan = model.plan;
const staging_mod = @import("../staging.zig");
