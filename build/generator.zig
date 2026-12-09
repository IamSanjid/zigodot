//! Build helper for the unified generator executable.

pub const ApiOptions = api_options.ApiOptions;
pub const BuildConfiguration = build_configuration.BuildConfiguration;
pub const MemberInitialization = api_options.MemberInitialization;

pub const RunBindgenOptions = struct {
    api: ApiOptions,
    generator: *std.Build.Step.Compile,
    interface_json: []const u8,
    output_dir: []const u8,
    interface_import: []const u8 = "godot_interface",
};

pub const RunCodegenOptions = struct {
    api: ApiOptions,
    generator: *std.Build.Step.Compile,
    output_dir: []const u8,
    bindings_module: []const u8 = "bindings",
    /// Interface declarations let codegen spell C types that leak into the
    /// extension API; the generated code reaches them through `bindings`.
    interface_json: []const u8,
};

pub const BuildTestOptions = struct {
    naming: *std.Build.Module,
};

pub const GeneratedTreeCheckOptions = struct {
    naming: *std.Build.Module,
    /// Output options of the generation run that `zig build gen` just performed.
    /// The check compares the persisted ownership manifests against plans built
    /// with the same options, so a custom-option build checks its own identity.
    builtin_build_conf: BuildConfiguration,
    member_initialization: MemberInitialization,
    strip_deprecation: bool,
};

pub const BenchmarkGeneratorOptions = struct {
    api: ApiOptions,
    generator: *std.Build.Step.Compile,
    interface_json: []const u8,
    /// Import names the real generation runs use; the harness must forward them
    /// or it would measure a different output shape.
    interface_import: []const u8 = "godot_interface",
    bindings_module: []const u8 = "bindings",
    /// Generator state root; the harness keeps its work roots and baseline under
    /// `<cache-root>/generator/benchmark/`.
    cache_root: std.Build.LazyPath,
    iterations: usize = 3,
};

/// Name of the output-ownership check test. `build.zig` runs it after codegen so
/// `zig build gen` fails when a persisted manifest drifts from its plan or tree.
pub const manifest_check_test = "output ownership manifests match the generated trees";

pub fn runBindgen(b: *std.Build, opt: RunBindgenOptions) *std.Build.Step.Run {
    const run = b.addRunArtifact(opt.generator);
    // stderr is diagnostic output from the generator.
    // Inheriting stdio lets Zig check the exit code without treating stderr as
    // the failure reason.
    run.stdio = .inherit;
    run.addArg("bindgen");
    run.addDirectoryArg2(b.graph.path(.global_cache, ""), .{
        .prefix = "--cache-root=",
        .make_absolute = true,
    });
    run.addArg(b.fmt("--interface-json={s}", .{opt.interface_json}));
    run.addArg(b.fmt("--extension-api-json={s}", .{opt.api.extension_api_json}));
    run.addArg(b.fmt("--output-dir={s}", .{opt.output_dir}));
    run.addArg(b.fmt("--interface-import={s}", .{opt.interface_import}));
    run.addArg(b.fmt("--member-initialization={s}", .{@tagName(opt.api.member_initialization)}));
    run.addArg(b.fmt("--builtin-build-conf={s}", .{@tagName(opt.api.builtin_build_conf)}));
    run.addArg(b.fmt("--strip-deprecation={}", .{opt.api.strip_deprecation}));
    run.setCwd(b.path("."));
    run.addPassthruArgs();

    return run;
}

pub fn runCodegen(b: *std.Build, opt: RunCodegenOptions) *std.Build.Step.Run {
    const run = b.addRunArtifact(opt.generator);
    // See runBindgen: generator diagnostics go to stderr on success.
    run.stdio = .inherit;
    run.addArg("codegen");
    run.addDirectoryArg2(b.graph.path(.global_cache, ""), .{
        .prefix = "--cache-root=",
        .make_absolute = true,
    });
    run.addArg(b.fmt("--extension-api-json={s}", .{opt.api.extension_api_json}));
    run.addArg(b.fmt("--out-dir={s}", .{opt.output_dir}));
    run.addArg(b.fmt("--bindings-module={s}", .{opt.bindings_module}));
    run.addArg(b.fmt("--interface-json={s}", .{opt.interface_json}));
    run.addArg(b.fmt("--member-initialization={s}", .{@tagName(opt.api.member_initialization)}));
    run.addArg(b.fmt("--builtin-build-conf={s}", .{@tagName(opt.api.builtin_build_conf)}));
    run.addArg(b.fmt("--strip-deprecation={}", .{opt.api.strip_deprecation}));
    run.setCwd(b.path("."));
    run.addPassthruArgs();

    return run;
}

pub fn buildAndRunTests(
    b: *std.Build,
    opt: BuildTestOptions,
) *std.Build.Step.Run {
    const run = b.addRunArtifact(buildTests(b, opt));
    return run;
}

/// Post-generation check step: runs only the manifest-vs-plan-and-tree check.
/// The caller orders it after the generation steps; its cwd is the project root,
/// so the checked relative input/output paths resolve exactly like generation.
/// The same generator state root the run steps received is injected through
/// `generated_tree_options`, so the check reads the lock/manifest state the runs
/// wrote.
pub fn buildAndRunGeneratedTreeCheck(
    b: *std.Build,
    opt: GeneratedTreeCheckOptions,
) *std.Build.Step.Run {
    const generated = b.addOptions();
    generated.addOption([]const u8, "builtin_build_conf", @tagName(opt.builtin_build_conf));
    generated.addOption([]const u8, "member_initialization", @tagName(opt.member_initialization));
    generated.addOption(bool, "strip_deprecation", opt.strip_deprecation);
    // The same global cache root the generation runs received, so the check
    // reads the manifests the run wrote whatever local `--cache-dir` this
    // build used.
    generated.addOptionPathUntracked("cache_root", b.graph.path(.global_cache, ""));

    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            // A production gate, not a debugging session: `.safe` keeps every
            // check and rebuilds both plans much faster than `.debug`.
            .optimize = .safe,
            .target = b.graph.host,
            .root_source_file = b.path("generator/checks.zig"),
            .imports = &.{
                .{ .name = "naming", .module = opt.naming },
                .{ .name = "generated_tree_options", .module = generated.createModule() },
            },
        }),
        .filters = &.{manifest_check_test},
    });

    const run = b.addRunArtifact(tests);
    run.stdio = .inherit;
    run.setCwd(b.path("."));
    return run;
}

fn buildTests(b: *std.Build, opt: BuildTestOptions) *std.Build.Step.Compile {
    return b.addTest(.{
        .root_module = b.createModule(.{
            .optimize = .debug,
            .target = b.graph.host,
            .root_source_file = b.path("generator/tests.zig"),
            .imports = &.{
                .{ .name = "naming", .module = opt.naming },
            },
        }),
    });
}

/// Host-side generator executable. `.safe` keeps every runtime check while
/// running about 2.6x faster than `.debug`; the generated output is identical.
pub fn buildGenerator(b: *std.Build, naming: *std.Build.Module) *std.Build.Step.Compile {
    return b.addExecutable(.{
        .name = "generator",
        .root_module = b.createModule(.{
            .optimize = .safe,
            .target = b.graph.host,
            .root_source_file = b.path("generator/main.zig"),
            .imports = &.{
                .{ .name = "naming", .module = naming },
            },
        }),
    });
}

/// Builds and runs the generation benchmark harness. The harness owns the
/// multi-run loop, the output scan, and cleanup: it removes its generated work
/// tree after the run and keeps only the baseline file under the cache. The
/// build only supplies the generator binary, the inputs, the state root, and
/// the step name. Nothing here feeds `zig build gen` or the normal test steps,
/// so the harness adds no cost unless the step is requested.
pub fn buildBenchmarkAndRun(b: *std.Build, opt: BenchmarkGeneratorOptions) *std.Build.Step.Run {
    const tool = b.addExecutable(.{
        .name = "generator-benchmark",
        .root_module = b.createModule(.{
            .optimize = .debug,
            .target = b.graph.host,
            .root_source_file = b.path("build/tools/generator_benchmark.zig"),
        }),
    });

    const run = b.addRunArtifact(tool);
    run.stdio = .inherit;
    run.addArg(b.fmt("--iterations={d}", .{opt.iterations}));
    run.addArg("--generator");
    run.addFileArg(opt.generator.getEmittedBin());
    run.addArg(b.fmt("--interface-json={s}", .{opt.interface_json}));
    run.addArg(b.fmt("--interface-import={s}", .{opt.interface_import}));
    run.addArg(b.fmt("--bindings-module={s}", .{opt.bindings_module}));
    run.addArg(b.fmt("--extension-api-json={s}", .{opt.api.extension_api_json}));
    run.addArg(b.fmt("--builtin-build-conf={s}", .{@tagName(opt.api.builtin_build_conf)}));
    run.addArg(b.fmt("--member-initialization={s}", .{@tagName(opt.api.member_initialization)}));
    run.addArg(b.fmt("--strip-deprecation={}", .{opt.api.strip_deprecation}));
    // One fingerprint per option identity: deterministic budgets and wall
    // times are only comparable across runs with the same generated-output
    // shape and the same generator optimization mode.
    run.addArg(b.fmt("--fingerprint={s}/{s}/strip={}/opt={s}", .{
        @tagName(opt.api.builtin_build_conf),
        @tagName(opt.api.member_initialization),
        opt.api.strip_deprecation,
        @tagName(opt.generator.root_module.optimize orelse .debug),
    }));
    run.addDirectoryArg2(opt.cache_root, .{ .prefix = "--cache-root=", .make_absolute = true });
    run.setCwd(b.path("."));
    run.addPassthruArgs();
    return run;
}

const std = @import("std");
const api_options = @import("../generator/cli/api_options.zig");
const build_configuration = @import("../generator/model/build_configuration.zig");
