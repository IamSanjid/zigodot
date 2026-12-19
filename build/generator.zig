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
    test_filter: ?[]const u8 = null,
};

pub const BuiltTests = struct {
    compile: *std.Build.Step.Compile,
    run: *std.Build.Step.Run,
};

pub const GeneratedTreeCheckOptions = struct {
    naming: *std.Build.Module,
    /// Output options and paths of the generation run that `zig build gen`
    /// just performed. The check compares the persisted ownership manifests
    /// against plans built with the same options, so a custom-option build
    /// checks its own identity and trees.
    builtin_build_conf: BuildConfiguration,
    member_initialization: MemberInitialization,
    strip_deprecation: bool,
    extension_api_json: []const u8,
    interface_json: []const u8,
    bindgen_output_dir: []const u8,
    codegen_output_dir: []const u8,
};

/// The post-generation check test. `build.zig` runs it after codegen so
/// `zig build gen` fails when a persisted manifest drifts from its plan or tree.
pub const manifest_check_test = "output ownership manifests match the generated trees";

const option_check_test = "check option plumbing carries non-default paths and roots";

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

/// The test cwd is the project root, like the generation runs, so
/// cwd-relative fixtures resolve regardless of where `zig build` was invoked.
pub fn buildTestsAndRun(
    b: *std.Build,
    opt: BuildTestOptions,
) BuiltTests {
    const compile = buildTests(b, opt);
    const run = b.addRunArtifact(compile);
    run.setCwd(b.path("."));
    return .{ .compile = compile, .run = run };
}

/// Post-generation check step: runs the manifest-vs-plan-and-tree check and
/// its option-plumbing test.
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
    generated.addOptionPathUntracked("extension_api_json", b.path(opt.extension_api_json));
    generated.addOptionPathUntracked("interface_json", b.path(opt.interface_json));
    generated.addOptionPathUntracked("bindgen_output_dir", b.path(opt.bindgen_output_dir));
    generated.addOptionPathUntracked("codegen_output_dir", b.path(opt.codegen_output_dir));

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
        .filters = &.{ manifest_check_test, option_check_test },
    });

    const run = b.addRunArtifact(tests);
    run.stdio = .inherit;
    run.setCwd(b.path("."));
    return run;
}

fn buildTests(b: *std.Build, opt: BuildTestOptions) *std.Build.Step.Compile {
    const filters: []const []const u8 = if (opt.test_filter) |filter| blk: {
        const allocated = b.allocator.alloc([]const u8, 1) catch @panic("OOM");
        allocated[0] = filter;
        break :blk allocated;
    } else &.{};
    return b.addTest(.{
        .root_module = b.createModule(.{
            .optimize = .debug,
            .target = b.graph.host,
            .root_source_file = b.path("generator/tests.zig"),
            .imports = &.{
                .{ .name = "naming", .module = opt.naming },
            },
        }),
        .filters = filters,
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

const std = @import("std");
const api_options = @import("../generator/cli/api_options.zig");
const build_configuration = @import("../generator/model/build_configuration.zig");
