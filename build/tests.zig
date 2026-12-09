//! Build actions for the hand-written layer tests and the template self-tests.
//! Step names, descriptions, and step attachment stay in `build.zig`; this
//! module builds actions and wires each action's internal dependencies.

/// Inputs resolved by `build.zig`.
pub const Options = struct {
    /// Hand-written/codegen layer root, for example `src/godot`.
    layer_root: []const u8,
    bindings: *std.Build.Module,
    build_options: *std.Build.Module,
    godot: *std.Build.Module,
    naming: *std.Build.Module,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    /// Generation steps the probes and the layer test binary depend on: a test
    /// compiles both generated trees, so it needs bindgen and codegen even
    /// though the `codegen` step alone does not run bindgen.
    generated_steps: []const *std.Build.Step,
    /// Godot executable for the live step; PATH is searched when null.
    godot_bin: ?[]const u8,
};

/// One compile-error probe's filename stem and expected first-line diagnostic.
const Probe = struct {
    name: []const u8,
    expected: []const u8,
};

/// Builds the expected-error compile steps and returns them. The caller registers
/// the named step and decides what depends on it.
///
/// A probe is any `.zig` file under `<layer>/tests/compile_errors/` whose first
/// line is `// @expect <diagnostic text>`; files without that first line are
/// ignored. The expected text lives in the probe.
pub fn compileErrorProbes(b: *std.Build, options: Options) []const *std.Build.Step.Compile {
    const probes = discoverCompileErrorProbes(b, options.layer_root);

    // Every probe compiles the whole layer module graph, and expected-error
    // compiles are never cached. Cap the open compilations so a large host does
    // not memory-starve them (and its own compiler) with one process per probe.
    const probe_parallelism = 8;
    const probe_steps = b.allocator.alloc(*std.Build.Step.Compile, probes.len) catch @panic("OOM");
    for (probes, 0..) |probe, index| {
        const probe_test = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path(b.fmt(
                    "{s}/tests/compile_errors/{s}.zig",
                    .{ options.layer_root, probe.name },
                )),
                .imports = &.{
                    .{ .name = "build_options", .module = options.build_options },
                    .{ .name = "bindings", .module = options.bindings },
                    .{ .name = "naming", .module = options.naming },
                    .{ .name = "godot", .module = options.godot },
                },
                .target = options.target,
                .optimize = options.optimize,
            }),
        });
        probe_test.expect_errors = .{ .contains = probe.expected };
        dependOnGenerated(&probe_test.step, options);
        if (index >= probe_parallelism) {
            probe_test.step.dependOn(&probe_steps[index - probe_parallelism].step);
        }
        probe_steps[index] = probe_test;
    }
    return probe_steps;
}

fn dependOnGenerated(step: *std.Build.Step, options: Options) void {
    for (options.generated_steps) |generated| step.dependOn(generated);
}

fn discoverCompileErrorProbes(b: *std.Build, layer_root: []const u8) []const Probe {
    const relative_dir = b.fmt("{s}/tests/compile_errors", .{layer_root});
    b.dependOnDirectoryContents(b.path(relative_dir));

    var dir = b.root().openDir(b.graph.io, relative_dir, .{ .iterate = true }) catch |err| @panic(
        b.fmt("cannot open compile-error probe directory '{s}': {t}", .{ relative_dir, err }),
    );
    defer dir.close(b.graph.io);

    var probes: std.ArrayList(Probe) = .empty;
    var it = dir.iterate();
    while (it.next(b.graph.io) catch |err| @panic(
        b.fmt("cannot read compile-error probe directory '{s}': {t}", .{ relative_dir, err }),
    )) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".zig")) continue;

        const source = dir.readFileAlloc(
            b.graph.io,
            entry.name,
            b.allocator,
            .limited(64 * 1024),
        ) catch |err| @panic(
            b.fmt("cannot read compile-error probe '{s}/{s}': {t}", .{ relative_dir, entry.name, err }),
        );
        defer b.allocator.free(source);

        const first_newline = std.mem.indexOfScalar(u8, source, '\n') orelse source.len;
        var first_line = std.mem.trimEnd(u8, source[0..first_newline], "\r");
        if (std.mem.startsWith(u8, first_line, "\xEF\xBB\xBF")) first_line = first_line[3..];

        const prefix = "// @expect ";
        if (!std.mem.startsWith(u8, first_line, prefix)) continue;
        const expected = std.mem.trim(u8, first_line[prefix.len..], " \t");
        if (expected.len == 0) @panic(
            b.fmt("compile-error probe '{s}/{s}' has an empty @expect message", .{ relative_dir, entry.name }),
        );

        const name = entry.name[0 .. entry.name.len - ".zig".len];
        probes.append(b.allocator, .{
            .name = b.dupe(name),
            .expected = b.dupe(expected),
        }) catch @panic("OOM");
    }

    std.sort.heap(Probe, probes.items, {}, struct {
        fn lessThan(_: void, a: Probe, rhs: Probe) bool {
            return std.mem.lessThan(u8, a.name, rhs.name);
        }
    }.lessThan);

    if (probes.items.len == 0) {
        @panic(b.fmt("no compile-error probes found under '{s}' (first line must be '// @expect ...')", .{relative_dir}));
    }
    return probes.toOwnedSlice(b.allocator) catch @panic("OOM");
}

/// Builds the hand-written layer test run step.
pub fn godotTests(b: *std.Build, options: Options) *std.Build.Step {
    const godot_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path(b.fmt("{s}/tests.zig", .{options.layer_root})),
            .imports = &.{
                .{ .name = "build_options", .module = options.build_options },
                .{ .name = "bindings", .module = options.bindings },
                .{ .name = "naming", .module = options.naming },
            },
            .target = options.target,
            .optimize = options.optimize,
        }),
    });
    const run = b.addRunArtifact(godot_tests);
    // Cross-target test binaries cannot always run on the host; still compile
    // and semantically analyze them for the requested target.
    run.skip_foreign_checks = true;
    dependOnGenerated(&godot_tests.step, options);
    dependOnGenerated(&run.step, options);
    return &run.step;
}

/// Builds the hand-written bindings-layer tests.
pub fn bindingsTests(b: *std.Build, options: Options) *std.Build.Step {
    const bindings_test = b.addTest(.{
        .root_module = options.bindings,
    });
    const run = b.addRunArtifact(bindings_test);
    run.skip_foreign_checks = true;
    dependOnGenerated(&bindings_test.step, options);
    dependOnGenerated(&run.step, options);
    return &run.step;
}

/// Live Godot run steps, each against its own project directory.
pub const LiveTests = struct {
    /// Game-process GDScript suites under `godot-test/runtime/`.
    runtime: *std.Build.Step,
    /// Headless-editor plugin test under `godot-test/editor/`.
    editor: *std.Build.Step,
};

/// Builds the live GDExtension fixture once and returns the Godot run steps.
pub fn liveTests(b: *std.Build, options: Options) LiveTests {
    const install = installLiveFixture(b, options) orelse {
        const fail = unsupportedLiveTarget(b, options);
        return .{ .runtime = fail, .editor = fail };
    };
    return .{
        .runtime = liveTestRuntime(b, options, install.runtime),
        .editor = liveTestEditor(b, options, install.editor),
    };
}

/// One live project's generated build inputs: the installed extension library
/// and the seeded Godot extension cache. The runtime and editor projects are
/// separate roots, so each run depends only on its own project's steps.
const LiveProject = struct {
    lib: *std.Build.Step,
    extension_list: *std.Build.Step,
};

/// The two live Godot projects, sharing one built extension library.
const LiveInstall = struct {
    runtime: LiveProject,
    editor: LiveProject,
};

fn installLiveFixture(b: *std.Build, options: Options) ?LiveInstall {
    const host_target = b.graph.host.result;
    const target = options.target;
    if (target.result.os.tag != host_target.os.tag or
        target.result.cpu.arch != host_target.cpu.arch) return null;

    const live_lib = b.addLibrary(.{
        .name = "test_extension",
        .root_module = b.createModule(.{
            .root_source_file = b.path(b.fmt("{s}/tests/live/entrypoint.zig", .{options.layer_root})),
            .imports = &.{.{ .name = "godot", .module = options.godot }},
            .target = target,
            .optimize = options.optimize,
        }),
        .linkage = .dynamic,
    });

    // Non-editor Godot discovers GDExtensions only through this ignored cache
    // file; seed it for each project so a fresh checkout runs without opening
    // the editor once.
    const extension_list = b.addWriteFiles();
    const extension_list_file = extension_list.add(
        "extension_list.cfg",
        "res://test_extension.gdextension\n",
    );

    return .{
        .runtime = installLiveProject(b, live_lib, extension_list_file, "godot-test/runtime"),
        .editor = installLiveProject(b, live_lib, extension_list_file, "godot-test/editor"),
    };
}

/// Installs the shared extension library and seeds the extension cache of one
/// live project. The `custom` destinations are relative to the install prefix,
/// so the default `zig-out` prefix lands back in the project tree; both paths
/// are gitignored.
fn installLiveProject(
    b: *std.Build,
    live_lib: *std.Build.Step.Compile,
    extension_list_file: std.Build.LazyPath,
    project_path: []const u8,
) LiveProject {
    const lib_dir = b.fmt("../{s}/lib", .{project_path});
    const install_live_lib = b.addInstallArtifact(live_lib, .{
        .dest_dir = .{ .override = .{ .custom = lib_dir } },
        .pdb_dir = if (live_lib.producesPdbFile())
            .{ .override = .{ .custom = lib_dir } }
        else
            .disabled,
    });

    const install_extension_list = b.addInstallFileWithDir(
        extension_list_file,
        .{ .custom = b.fmt("../{s}/.godot", .{project_path}) },
        "extension_list.cfg",
    );

    return .{
        .lib = &install_live_lib.step,
        .extension_list = &install_extension_list.step,
    };
}

fn unsupportedLiveTarget(b: *std.Build, options: Options) *std.Build.Step {
    const host_target = b.graph.host.result;
    const target = options.target;
    return &b.addFail(b.fmt(
        "the Godot live tests require the host target: the built library is run locally " ++
            "(build host {s}-{s}, requested {s}-{s})",
        .{
            @tagName(host_target.cpu.arch),
            @tagName(host_target.os.tag),
            @tagName(target.result.cpu.arch),
            @tagName(target.result.os.tag),
        },
    )).step;
}

/// Game-process run: the GDScript suites under `godot-test/runtime/`.
fn liveTestRuntime(b: *std.Build, options: Options, install: LiveProject) *std.Build.Step {
    const result = godot_build.addRun(b, .{
        .godot_bin = options.godot_bin,
        .project_path = "godot-test/runtime",
        .headless = true,
        .script = "res://run_tests.gd",
    });
    if (result.runStep()) |run| {
        run.expectStdErrMatch("LIVE TESTS PASSED");
        run.expectExitCode(0);
    }
    attachLiveInstall(result.step(), install);
    return result.step();
}

/// Headless-editor run: the `LiveEditorPlugin` fixture prints
/// `EDITOR TESTS PASSED` from `_enter_tree`, and `--quit-after` keeps the run
/// finite. A plugin that never enters the tree fails the marker check.
fn liveTestEditor(b: *std.Build, options: Options, install: LiveProject) *std.Build.Step {
    const result = godot_build.addRun(b, .{
        .godot_bin = options.godot_bin,
        .project_path = "godot-test/editor",
        .headless = true,
        .editor = true,
        .extra_args = &.{ "--quit-after", "60" },
    });
    if (result.runStep()) |run| {
        run.expectStdErrMatch("EDITOR TESTS PASSED");
        run.expectExitCode(0);
    }
    attachLiveInstall(result.step(), install);
    return result.step();
}

fn attachLiveInstall(run: *std.Build.Step, install: LiveProject) void {
    run.dependOn(install.lib);
    run.dependOn(install.extension_list);
}

const std = @import("std");

const godot_build = @import("godot.zig");
