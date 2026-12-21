//! Build helpers for the unified generator executable.

pub const ApiOptions = struct {
    extension_api_json: std.Build.LazyPath,
    build_configuration: BuildConfiguration = .float_64,
    member_initialization: MemberInitialization = .none,
    strip_deprecation: bool = false,
};
comptime {
    const orig_t_info = @typeInfo(api_options.ApiOptions).@"struct";
    for (orig_t_info.field_names, orig_t_info.field_types) |o_name, O| {
        if (std.mem.eql(u8, o_name, "extension_api_json")) continue;
        if (!@hasField(ApiOptions, o_name)) @compileError(std.fmt.comptimePrint("ApiOptions is missing field '{s}'", .{o_name}));
        const D = @FieldType(ApiOptions, o_name);
        if (D != O and D != ?O) @compileError(std.fmt.comptimePrint(
            "ApiOptions field '{s}' type mismatch: expected {s}, found {s}",
            .{ o_name, @typeName(O), @typeName(D) },
        ));
    }
}

pub const Output = union(enum) {
    /// Writes under this source-tree output directory.
    source_tree: []const u8,
    /// Writes into a build-declared cache directory returned in `RunResult`.
    declared_dir,
};

pub const StdIo = enum {
    /// Inherits stdio and passes extra CLI arguments; the step always runs.
    inherit,
    /// Passes `--silent` so the step is cacheable.
    silent,
};

pub const RunOptions = struct {
    output: Output,
    stdio: StdIo,
    /// Working directory for the run; null leaves the build default.
    cwd: ?std.Build.LazyPath = null,
};

pub const RunResult = struct {
    run: *std.Build.Step.Run,
    output_dir: ?std.Build.LazyPath = null,
};

pub const RunBindgenOptions = struct {
    api: ApiOptions,
    generator: *std.Build.Step.Compile,
    interface_json: std.Build.LazyPath,
    interface_import: []const u8 = "godot_interface",
};

pub const RunCodegenOptions = struct {
    api: ApiOptions,
    generator: *std.Build.Step.Compile,
    /// Interface declarations let codegen spell C types that leak into the
    /// extension API; the generated code reaches them through `bindings`.
    interface_json: std.Build.LazyPath,
    bindings_module: []const u8 = "bindings",
};

pub const BuildTestOptions = struct {
    naming: *std.Build.Module,
    /// Generator test root; package-owned tree path.
    root_source_file: std.Build.LazyPath,
    test_filter: ?[]const u8 = null,
    /// Working directory; generator fixtures resolve relative to it.
    cwd: ?std.Build.LazyPath = null,
};

pub const BuildGeneratorOptions = struct {
    naming: *std.Build.Module,
    /// Generator entry source; package-owned tree path.
    root_source_file: std.Build.LazyPath,
};

pub const BuiltTests = struct {
    compile: *std.Build.Step.Compile,
    run: *std.Build.Step.Run,
};

pub const GeneratedTreeCheckOptions = struct {
    naming: *std.Build.Module,
    /// Check test root; package-owned tree path.
    root_source_file: std.Build.LazyPath,
    /// Output options and paths of the generation run that `zig build gen`
    /// just performed. The check compares the persisted ownership manifests
    /// against plans built with the same options, so a custom-option build
    /// checks its own identity and trees.
    build_configuration: BuildConfiguration,
    member_initialization: MemberInitialization,
    strip_deprecation: bool,
    extension_api_json: std.Build.LazyPath,
    interface_json: std.Build.LazyPath,
    bindgen_output_dir: []const u8,
    codegen_output_dir: []const u8,
    /// Working directory; source-tree output paths resolve relative to it.
    cwd: ?std.Build.LazyPath = null,
};

/// The post-generation check test. `build.zig` runs it after codegen so
/// `zig build gen` fails when a persisted manifest drifts from its plan or tree.
pub const manifest_check_test = "output ownership manifests match the generated trees";
pub const option_check_test = "check option plumbing carries non-default paths and roots";

pub fn runBindgen(b: *std.Build, opt: RunBindgenOptions, run_options: RunOptions) RunResult {
    return runGenerator(b, .{
        .backend = .bindgen,
        .api = opt.api,
        .generator = opt.generator,
        .interface_json = opt.interface_json,
        .output = run_options.output,
        .stdio = run_options.stdio,
        .cwd = run_options.cwd,
        .interface_import = opt.interface_import,
    });
}

pub fn runCodegen(b: *std.Build, opt: RunCodegenOptions, run_options: RunOptions) RunResult {
    return runGenerator(b, .{
        .backend = .codegen,
        .api = opt.api,
        .generator = opt.generator,
        .interface_json = opt.interface_json,
        .output = run_options.output,
        .stdio = run_options.stdio,
        .cwd = run_options.cwd,
        .bindings_module = opt.bindings_module,
    });
}

const Backend = enum {
    bindgen,
    codegen,
};

const GeneratorRunOptions = struct {
    backend: Backend,
    api: ApiOptions,
    generator: *std.Build.Step.Compile,
    interface_json: std.Build.LazyPath,
    output: Output,
    stdio: StdIo,
    cwd: ?std.Build.LazyPath = null,
    interface_import: []const u8 = "godot_interface",
    bindings_module: []const u8 = "bindings",
};

fn runGenerator(b: *std.Build, opt: GeneratorRunOptions) RunResult {
    const run = b.addRunArtifact(opt.generator);
    const backend = @tagName(opt.backend);
    run.addArg(backend);
    addCacheRootArg(b, run);
    run.addFileArg2(opt.api.extension_api_json, .{
        .prefix = "--extension-api-json=",
        .make_absolute = true,
    });
    run.addFileArg2(opt.interface_json, .{
        .prefix = "--interface-json=",
        .make_absolute = true,
    });
    const custom_root = switch (opt.backend) {
        .bindgen => "generator/bindgen/custom",
        .codegen => "generator/codegen/custom",
    };
    addDirectoryInputs(b, run, packagePath(b, custom_root));
    run.addDirectoryArg2(b.path(custom_root), .{
        .prefix = "--custom-root=",
        .make_absolute = true,
    });
    var result: RunResult = .{ .run = run };
    switch (opt.output) {
        .source_tree => |output_dir| run.addArg(b.fmt("--output-dir={s}", .{output_dir})),
        .declared_dir => {
            result.output_dir = run.addOutputDirectoryArg2(backend, .{
                .make_absolute = true,
                .prefix = "--output-dir=",
            });
        },
    }
    switch (opt.backend) {
        .bindgen => run.addArg(b.fmt("--interface-import={s}", .{opt.interface_import})),
        .codegen => run.addArg(b.fmt("--bindings-module={s}", .{opt.bindings_module})),
    }
    addApiOptionsArgs(b, run, opt.api);
    switch (opt.stdio) {
        .inherit => {
            // Inheriting stderr lets Zig check the exit code without treating
            // generator diagnostics as the failure reason.
            run.stdio = .inherit;
            run.addPassthruArgs();
        },
        .silent => run.addArg("--silent"),
    }
    if (opt.cwd) |cwd| run.setCwd(cwd);

    return result;
}

fn addCacheRootArg(b: *std.Build, run: *std.Build.Step.Run) void {
    run.addDirectoryArg2(b.graph.path(.global_cache, ""), .{
        .prefix = "--cache-root=",
        .make_absolute = true,
    });
}

fn addApiOptionsArgs(b: *std.Build, run: *std.Build.Step.Run, api: ApiOptions) void {
    run.addArg(b.fmt("--member-initialization={s}", .{@tagName(api.member_initialization)}));
    run.addArg(b.fmt("--build-configuration={s}", .{@tagName(api.build_configuration)}));
    run.addArg(b.fmt("--strip-deprecation={}", .{api.strip_deprecation}));
}

const WalkEntry = struct {
    path: []const u8,
    is_dir: bool,

    fn lessThan(_: void, a: WalkEntry, rhs: WalkEntry) bool {
        return std.mem.lessThan(u8, a.path, rhs.path);
    }
};

/// Declares every file under a generator custom/template tree as a
/// content-tracked input; the cache needs regeneration on custom code updates.
fn addDirectoryInputs(b: *std.Build, run: *std.Build.Step.Run, directory: std.Build.Cache.Path) void {
    const io = b.graph.io;
    var dir = directory.openDir(io, "", .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return,
        else => @panic(b.fmt(
            "cannot open generator input directory '{f}': {t}",
            .{ directory, err },
        )),
    };
    defer dir.close(io);
    const directory_path = b.path(directory.sub_path);
    b.dependOnDirectoryContents(directory_path);

    var entries: std.ArrayList(WalkEntry) = .empty;
    var it = dir.iterate();
    while (it.next(io) catch |err| @panic(b.fmt(
        "cannot read generator input directory '{f}': {t}",
        .{ directory, err },
    ))) |entry| {
        const is_dir = switch (entry.kind) {
            .file => false,
            .directory => true,
            else => continue,
        };
        entries.append(b.allocator, .{
            .path = b.dupe(entry.name),
            .is_dir = is_dir,
        }) catch @panic("OOM");
    }
    std.sort.heap(WalkEntry, entries.items, {}, WalkEntry.lessThan);

    for (entries.items) |entry| {
        if (entry.is_dir) {
            const child_directory = directory.join(b.allocator, entry.path) catch @panic("OOM");
            addDirectoryInputs(b, run, child_directory);
        } else {
            run.addFileInput(directory_path.path(b, entry.path));
        }
    }
}

pub fn stageBindgenLayer(
    b: *std.Build,
    layer_root: []const u8,
    codegen_root: []const u8,
    generated: std.Build.LazyPath,
) std.Build.LazyPath {
    return stageLayer(b, .{
        .layer_root = packagePath(b, layer_root),
        .owned_subtrees = &bindgen_output.owned_subtrees,
        .owned_files = &bindgen_output.owned_files,
        .other_root = packagePath(b, codegen_root),
        .other_owned_subtrees = &codegen_output.owned_subtrees,
        .other_owned_files = &codegen_output.owned_files,
        .generated = generated,
    });
}

pub fn stageCodegenLayer(
    b: *std.Build,
    layer_root: []const u8,
    bindgen_root: []const u8,
    generated: std.Build.LazyPath,
) std.Build.LazyPath {
    return stageLayer(b, .{
        .layer_root = packagePath(b, layer_root),
        .owned_subtrees = &codegen_output.owned_subtrees,
        .owned_files = &codegen_output.owned_files,
        .other_root = packagePath(b, bindgen_root),
        .other_owned_subtrees = &bindgen_output.owned_subtrees,
        .other_owned_files = &bindgen_output.owned_files,
        .generated = generated,
    });
}

const StageOptions = struct {
    layer_root: std.Build.Cache.Path,
    owned_subtrees: []const []const u8,
    owned_files: []const []const u8,
    other_root: std.Build.Cache.Path,
    other_owned_subtrees: []const []const u8,
    other_owned_files: []const []const u8,
    generated: std.Build.LazyPath,
};

fn stageLayer(b: *std.Build, options: StageOptions) std.Build.LazyPath {
    var excluded_subtrees: std.ArrayList([]const u8) = .empty;
    var excluded_files: std.ArrayList([]const u8) = .empty;
    for (options.owned_subtrees) |subtree| {
        excluded_subtrees.append(b.allocator, normalizePath(b, subtree)) catch @panic("OOM");
    }
    for (options.owned_files) |file| {
        excluded_files.append(b.allocator, normalizePath(b, file)) catch @panic("OOM");
    }

    const root = options.layer_root.resolvePosix(b.allocator, ".") catch @panic("OOM");
    const other_root = options.other_root.resolvePosix(b.allocator, ".") catch @panic("OOM");
    if (root.eql(other_root)) {
        for (options.other_owned_subtrees) |subtree| {
            excluded_subtrees.append(b.allocator, normalizePath(b, subtree)) catch @panic("OOM");
        }
        for (options.other_owned_files) |file| {
            excluded_files.append(b.allocator, normalizePath(b, file)) catch @panic("OOM");
        }
    } else if (cacheDirectoryEql(b, root.root_dir, other_root.root_dir)) {
        if (nestedRelativePath(root.sub_path, other_root.sub_path)) |nested| {
            excluded_subtrees.append(b.allocator, nested) catch @panic("OOM");
        }
    }

    const files = b.addWriteFiles();
    addDurableFiles(b, files, root, "", excluded_subtrees.items, excluded_files.items);
    _ = files.addCopyDirectory(options.generated, "", .{});
    return files.getDirectory();
}

/// Resolves `sub_path` against this package's build root, not the process
/// cwd, so a dependency's layers resolve inside the dependency.
fn packagePath(b: *std.Build, sub_path: []const u8) std.Build.Cache.Path {
    return b.root().join(b.allocator, sub_path) catch @panic("OOM");
}

/// Joins a `Cache.Path`'s `sub_path` with `sub_path` for `b.path`: the path's
/// root may be cwd-relative, but its `sub_path` is relative to that root.
fn joinSubPath(b: *std.Build, root: std.Build.Cache.Path, sub_path: []const u8) []const u8 {
    const joined = root.join(b.allocator, sub_path) catch @panic("OOM");
    return joined.sub_path;
}

/// Normalizes a path for equality checks: forward slashes, no leading `./`, no
/// trailing `/`.
fn normalizePath(b: *std.Build, path: []const u8) []const u8 {
    const copy = b.allocator.dupe(u8, path) catch @panic("OOM");
    std.mem.replaceScalar(u8, copy, '\\', '/');
    var normalized: []const u8 = copy;
    while (std.mem.cutPrefix(u8, normalized, "./")) |rest| normalized = rest;
    return std.mem.trimEnd(u8, normalized, "/");
}

/// Whether two cache directories are the same: by handle, or by normalized
/// path (case-insensitive on Windows).
fn cacheDirectoryEql(b: *std.Build, a: std.Build.Cache.Directory, other: std.Build.Cache.Directory) bool {
    if (a.eql(other)) return true;
    const a_path = normalizePath(b, a.path orelse return false);
    const other_path = normalizePath(b, other.path orelse return false);
    if (builtin.os.tag == .windows) return std.os.windows.eqlIgnoreCaseWtf8(a_path, other_path);
    return std.mem.eql(u8, a_path, other_path);
}

/// Returns `child` relative to `parent` when it is strictly below it; null
/// otherwise.
fn nestedRelativePath(parent: []const u8, child: []const u8) ?[]const u8 {
    if (parent.len == 0) return child;
    const nested = std.mem.cutPrefix(u8, child, parent) orelse return null;
    return std.mem.cutPrefix(u8, nested, "/");
}

fn addDurableFiles(
    b: *std.Build,
    files: *std.Build.Step.WriteFile,
    root: std.Build.Cache.Path,
    relative_dir: []const u8,
    excluded_subtrees: []const []const u8,
    excluded_files: []const []const u8,
) void {
    const io = b.graph.io;
    var dir = root.openDir(io, relative_dir, .{ .iterate = true }) catch |err| @panic(b.fmt(
        "cannot open generator layer directory '{f}/{s}': {t}",
        .{ root, relative_dir, err },
    ));
    defer dir.close(io);

    b.dependOnDirectoryContents(b.path(joinSubPath(b, root, relative_dir)));

    var entries: std.ArrayList(WalkEntry) = .empty;
    var it = dir.iterate();
    while (it.next(io) catch |err| @panic(b.fmt(
        "cannot read generator layer directory '{f}/{s}': {t}",
        .{ root, relative_dir, err },
    ))) |entry| {
        const is_dir = switch (entry.kind) {
            .file => false,
            .directory => true,
            else => continue,
        };
        const child = if (relative_dir.len == 0)
            b.dupe(entry.name)
        else
            b.fmt("{s}/{s}", .{ relative_dir, entry.name });
        if (isExcluded(child, is_dir, excluded_subtrees, excluded_files)) continue;
        entries.append(b.allocator, .{ .path = child, .is_dir = is_dir }) catch @panic("OOM");
    }
    std.sort.heap(WalkEntry, entries.items, {}, WalkEntry.lessThan);

    for (entries.items) |entry| {
        if (entry.is_dir) {
            addDurableFiles(b, files, root, entry.path, excluded_subtrees, excluded_files);
        } else {
            _ = files.addCopyFile(b.path(joinSubPath(b, root, entry.path)), entry.path);
        }
    }
}

fn isExcluded(
    path: []const u8,
    is_dir: bool,
    excluded_subtrees: []const []const u8,
    excluded_files: []const []const u8,
) bool {
    for (excluded_subtrees) |subtree| {
        if (std.mem.eql(u8, path, subtree)) return true;
    }
    if (is_dir) return false;
    for (excluded_files) |file| {
        if (std.mem.eql(u8, path, file)) return true;
    }
    return false;
}

fn generatorInputPath(b: *std.Build, path: []const u8) std.Build.LazyPath {
    return if (std.fs.path.isAbsolute(path)) b.graph.cwdRelativePath(path) else b.path(path);
}

/// Builds and runs the generator tests; `opt.cwd` makes cwd-relative fixtures
/// resolve against the configured root.
pub fn buildTestsAndRun(
    b: *std.Build,
    opt: BuildTestOptions,
) BuiltTests {
    const compile = buildTests(b, opt);
    const run = b.addRunArtifact(compile);
    if (opt.cwd) |cwd| run.setCwd(cwd);
    return .{ .compile = compile, .run = run };
}

/// Post-generation check step: runs the manifest-vs-plan-and-tree check and
/// its option-plumbing test.
/// The caller orders it after the generation steps; `opt.cwd` positions the
/// process so the checked input/output paths resolve exactly like generation.
/// The same generator state root the run steps received is injected through
/// `generated_tree_options`, so the check reads the lock/manifest state the runs
/// wrote.
pub fn buildAndRunGeneratedTreeCheck(
    b: *std.Build,
    opt: GeneratedTreeCheckOptions,
) *std.Build.Step.Run {
    const generated = b.addOptions();
    generated.addOption([]const u8, "build_configuration", @tagName(opt.build_configuration));
    generated.addOption([]const u8, "member_initialization", @tagName(opt.member_initialization));
    generated.addOption(bool, "strip_deprecation", opt.strip_deprecation);
    // The same global cache root the generation runs received, so the check
    // reads the manifests the run wrote whatever local `--cache-dir` this
    // build used.
    generated.addOptionPathUntracked("cache_root", b.graph.path(.global_cache, ""));
    generated.addOptionPathUntracked("extension_api_json", opt.extension_api_json);
    generated.addOptionPathUntracked("interface_json", opt.interface_json);
    generated.addOptionPathUntracked("bindgen_output_dir", generatorInputPath(b, opt.bindgen_output_dir));
    generated.addOptionPathUntracked("codegen_output_dir", generatorInputPath(b, opt.codegen_output_dir));

    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            // A production gate, not a debugging session: `.safe` keeps every
            // check and rebuilds both plans much faster than `.debug`.
            .optimize = .safe,
            .target = b.graph.host,
            .root_source_file = opt.root_source_file,
            .imports = &.{
                .{ .name = "naming", .module = opt.naming },
                .{ .name = "generated_tree_options", .module = generated.createModule() },
            },
        }),
        .filters = &.{ manifest_check_test, option_check_test },
    });

    const run = b.addRunArtifact(tests);
    run.stdio = .inherit;
    if (opt.cwd) |cwd| run.setCwd(cwd);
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
            .root_source_file = opt.root_source_file,
            .imports = &.{
                .{ .name = "naming", .module = opt.naming },
            },
        }),
        .filters = filters,
    });
}

/// Host-side generator executable. `.safe` keeps every runtime check while
/// running faster than `.debug`; the generated output is identical.
pub fn buildGenerator(b: *std.Build, opt: BuildGeneratorOptions) *std.Build.Step.Compile {
    return b.addExecutable(.{
        .name = "generator",
        .root_module = b.createModule(.{
            .optimize = .safe,
            .target = b.graph.host,
            .root_source_file = opt.root_source_file,
            .imports = &.{
                .{ .name = "naming", .module = opt.naming },
            },
        }),
    });
}

const std = @import("std");
const builtin = @import("builtin");

const bindgen_output = @import("../generator/bindgen/output.zig");
const api_options = @import("../generator/cli/api_options.zig");
pub const MemberInitialization = api_options.MemberInitialization;
const codegen_output = @import("../generator/codegen/output.zig");
const build_configuration = @import("../generator/model/build_configuration.zig");
pub const BuildConfiguration = build_configuration.BuildConfiguration;
