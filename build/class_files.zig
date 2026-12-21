//! Build helpers for generated class-file namespaces.

/// Options for one class-file scan step. The generated module contains
/// file-stem aliases for matching files; keep the output out of hand edits.
pub const ScanOptions = struct {
    /// Generated module path, relative to the build root.
    generated_module_path: []const u8,
    /// Optimization mode for the scanner executable.
    optimize: std.lang.OptimizeMode = .fast,
    /// Root-relative glob patterns; matches are ORed.
    patterns: []const []const u8 = &.{"**/*.zig"},
    /// Gitignore-style rules, relative to `sub_path`; replaces the default.
    /// Generated codegen classes also declare `Extends`, so exclude the
    /// hand-written layer when scanning the whole `src` tree.
    ignores: []const []const u8 = &.{"**/*.gen.zig"},
    /// Working directory for the scan; null leaves the build default.
    cwd: ?std.Build.LazyPath = null,
    /// Dependency providing the shared scanner assets (`zlob` and the scanner
    /// tool source); null resolves them in the calling build, which only works
    /// inside the zigodot checkout.
    dependency: ?*std.Build.Dependency = null,
};

/// Adds a build step that scans `sub_path` and writes `generated_module_path`.
pub fn scanAndGenerate(b: *Build, sub_path: []const u8, options: ScanOptions) *Build.Step.Run {
    const dependency = options.dependency;
    if (dependency == null and (!b.package.isRoot() or !hasDependency(b, "zlob"))) @panic(
        "pass .dependency = <zigodot dependency> to scanAndGenerate when calling from another package",
    );
    const zlob = if (dependency) |dep| dep.module("zlob") else b.dependency("zlob", .{
        .target = b.graph.host,
        .optimize = .fast,
        .@"static-only" = true,
    }).module("zlob");
    const tool_root = if (dependency) |dep|
        dep.path("build/tools/class_files_scan_and_gen.zig")
    else
        b.path("build/tools/class_files_scan_and_gen.zig");
    const class_files_scan_and_gen = b.addExecutable(.{
        .name = "class_files_scan_and_gen",
        .root_module = b.createModule(.{
            .root_source_file = tool_root,
            .target = b.graph.host,
            .optimize = options.optimize,
            .imports = &.{
                .{ .name = "zlob", .module = zlob },
            },
        }),
    });

    const run = b.addRunArtifact(class_files_scan_and_gen);
    run.has_side_effects = true;
    run.stdio = .inherit;
    if (options.cwd) |cwd| run.setCwd(cwd);
    run.addDirectoryArg2(std.Build.LazyPath.cache_root, .{ .make_absolute = true });
    run.addDirectoryArg2(b.path(sub_path), .{ .make_absolute = true });
    // The scanner writes this path; the absolute file arg keeps path
    // construction out of the tool.
    run.addFileArg2(b.path(options.generated_module_path), .{ .make_absolute = true });
    if (options.patterns.len > 0) {
        run.addArg("-p");
        run.addArgs(options.patterns);
    }
    if (options.ignores.len > 0) {
        run.addArg("-i");
        run.addArgs(options.ignores);
    }

    return run;
}

const std = @import("std");
const Build = std.Build;

fn hasDependency(b: *Build, name: []const u8) bool {
    for (b.package.available_deps) |dep| {
        if (std.mem.eql(u8, dep[0], name)) return true;
    }
    return false;
}
