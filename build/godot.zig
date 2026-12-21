//! Build helpers for GDExtension bundles and Godot processes.

/// Options for one Godot process run step.
pub const RunOptions = struct {
    /// Godot executable path; when null, search PATH.
    godot_bin: ?[]const u8 = null,
    /// Project directory, relative to `cwd`.
    project_path: []const u8 = ".",
    /// Pass `--headless`.
    headless: bool = false,
    /// Run an editor process.
    editor: bool = false,
    /// Optional `--script` resource path.
    script: ?[]const u8 = null,
    /// Arguments appended after the typed flags; escape hatch for options the
    /// helper does not model.
    extra_args: []const []const u8 = &.{},
    /// Working directory for the process; defaults to the build root.
    cwd: ?std.Build.LazyPath = null,
};

/// Resolves the Godot executable from an explicit path or PATH.
pub fn findGodot(b: *std.Build, explicit: ?[]const u8) ?[]const u8 {
    if (explicit) |exe| return exe;
    return b.findProgram(.{ .names = &.{ "godot", "godot4", "godot-4", "godot.exe", "godot4.exe" } });
}

/// One `addRun` outcome: the process step, or a fail step when no executable
/// was resolved. Callers that need `Run`-only methods such as
/// `expectStdErrMatch` use `runStep`.
pub const RunOrFail = union(enum) {
    run: *std.Build.Step.Run,
    fail: *std.Build.Step.Fail,

    /// The step to depend on; both variants are valid dependency targets.
    pub fn step(self: RunOrFail) *std.Build.Step {
        return switch (self) {
            .run => |run| &run.step,
            .fail => |fail| &fail.step,
        };
    }

    /// The run step, or null when no Godot executable was found.
    pub fn runStep(self: RunOrFail) ?*std.Build.Step.Run {
        return switch (self) {
            .run => |run| run,
            .fail => null,
        };
    }
};

/// Adds a Godot process run step. The process writes the project directory, so
/// the step always runs; it is never restored from cache. If no executable is
/// given and none is found on PATH, the result's step fails instead of panicking
/// during configuration.
pub fn addRun(b: *std.Build, options: RunOptions) RunOrFail {
    const godot_exe = findGodot(b, options.godot_bin) orelse {
        return .{ .fail = b.addFail(
            "Godot executable not found; pass -Dgodot_bin=/path/to/godot or add godot to PATH",
        ) };
    };

    const run = b.addSystemCommand(&.{godot_exe});
    run.has_side_effects = true;
    if (options.headless) run.addArg("--headless");
    if (options.editor) run.addArg("--editor");
    run.addArg("--path");
    run.addArg(options.project_path);
    if (options.script) |script| {
        run.addArg("--script");
        run.addArg(script);
    }
    run.addArgs(options.extra_args);
    run.setCwd(options.cwd orelse b.path("."));
    return .{ .run = run };
}

/// Options for one GDExtension bundle: the library plus its descriptor.
pub const BundleOptions = struct {
    /// Exported initialization symbol, written as `entry_symbol`.
    entry_symbol: []const u8,
    /// Minimum Godot version accepted by the descriptor.
    compatibility_minimum: []const u8 = "4.7.2",
    /// Allow the editor to hot-reload the library.
    reloadable: bool = true,
    /// Descriptor file stem; null uses the library name. The `[libraries]`
    /// entries always reference the library.
    descriptor_name: ?[]const u8 = null,
    /// Library install destination, with `InstallArtifact` semantics.
    /// `.default` keeps Zig's standard rules: `bin/` for the Windows DLL and
    /// `lib/` otherwise. `.disabled` installs no library and no descriptor.
    dest_dir: std.Build.Step.InstallArtifact.Options.Dir = .default,
    /// Descriptor install destination; null installs no descriptor, for
    /// projects that commit their own. The `[libraries]` entries are rendered
    /// relative to it.
    descriptor_dir: ?std.Build.InstallDir = .prefix,
};

/// Installs `library` and its descriptor as one bundle: the descriptor is
/// written as `<library>.gdextension` and its `[libraries]` entries resolve the
/// library from wherever both install. The returned step depends on the
/// installs it performs; the caller attaches it explicitly with
/// `b.getInstallStep().dependOn(bundle)`.
pub fn addBundle(
    b: *std.Build,
    library: *std.Build.Step.Compile,
    options: BundleOptions,
) *std.Build.Step {
    if (!library.isDynamicLibrary()) {
        std.debug.panic("addBundle requires a dynamic library, got '{s}'", .{library.name});
    }

    const install_library = b.addInstallArtifact(library, .{ .dest_dir = options.dest_dir });

    const descriptor_dir = switch (options.dest_dir) {
        .disabled => return &install_library.step,
        else => options.descriptor_dir orelse return &install_library.step,
    };

    const descriptor_name = b.fmt(
        "{s}.gdextension",
        .{options.descriptor_name orelse library.name},
    );
    const files = b.addWriteFiles();
    const descriptor = files.add(
        descriptor_name,
        renderDescriptor(b, library.name, options, descriptor_dir),
    );
    const install_descriptor = b.addInstallFileWithDir(
        descriptor,
        descriptor_dir,
        descriptor_name,
    );

    install_descriptor.step.dependOn(&install_library.step);
    return &install_descriptor.step;
}

const descriptor_template = @embedFile("templates/.gdextension");

fn renderDescriptor(
    b: *std.Build,
    library_name: []const u8,
    options: BundleOptions,
    descriptor_dir: std.Build.InstallDir,
) []const u8 {
    var rendered: []const u8 = b.allocator.dupe(u8, descriptor_template) catch @panic("OOM");
    const bin_prefix = libraryPrefix(b, descriptor_dir, options.dest_dir, .bin);
    const lib_prefix = libraryPrefix(b, descriptor_dir, options.dest_dir, .lib);
    const replacements = [_][2][]const u8{
        .{ "${EntrySymbol}", options.entry_symbol },
        .{ "${CompatibilityMinimum}", options.compatibility_minimum },
        .{ "${Reloadable}", if (options.reloadable) "true" else "false" },
        .{ "${LibraryName}", library_name },
        .{ "${BinDir}", bin_prefix },
        .{ "${LibDir}", lib_prefix },
    };
    for (replacements) |replacement| {
        const next = std.mem.replaceOwned(
            u8,
            b.allocator,
            rendered,
            replacement[0],
            replacement[1],
        ) catch @panic("OOM");
        b.allocator.free(rendered);
        rendered = next;
    }
    return rendered;
}

/// The library directory relative to the descriptor, forward-slashed and with
/// a trailing separator; empty when they share a directory.
fn libraryPrefix(
    b: *std.Build,
    descriptor_dir: std.Build.InstallDir,
    dest_dir: std.Build.Step.InstallArtifact.Options.Dir,
    default_dir: std.Build.InstallDir,
) []const u8 {
    const library_dir: std.Build.InstallDir = switch (dest_dir) {
        .override => |dir| dir,
        else => default_dir,
    };
    return relativeInstallPrefix(b, descriptor_dir, library_dir);
}

fn installDirSubPath(dir: std.Build.InstallDir) []const u8 {
    return switch (dir) {
        .prefix => "",
        .bin => "bin",
        .lib => "lib",
        .header => "include",
        .custom => |path| path,
    };
}

fn installDirComponents(arena: std.mem.Allocator, path: []const u8) []const []const u8 {
    var components: std.ArrayList([]const u8) = .empty;
    var it = std.mem.tokenizeAny(u8, path, "/\\");
    while (it.next()) |component| components.append(arena, component) catch @panic("OOM");
    return components.toOwnedSlice(arena) catch @panic("OOM");
}

/// Relative path from `from` to `to` below the install prefix; empty when they
/// are the same, otherwise forward-slashed with a trailing separator.
///
/// Computed from components because `std.fs.path.relativeAllocPosix` overruns
/// its buffer for short component names in this Zig version. Leading `..`
/// components are only exact while `from` does not escape the prefix further
/// than `to`: past that point the result depends on the prefix's own name.
fn relativeInstallPrefix(
    b: *std.Build,
    from: std.Build.InstallDir,
    to: std.Build.InstallDir,
) []const u8 {
    const arena = b.allocator;
    const from_components = installDirComponents(arena, installDirSubPath(from));
    const to_components = installDirComponents(arena, installDirSubPath(to));

    var common: usize = 0;
    while (common < from_components.len and common < to_components.len and
        std.mem.eql(u8, from_components[common], to_components[common])) : (common += 1)
    {}

    var prefix: std.ArrayList(u8) = .empty;
    for (from_components[common..]) |_| prefix.appendSlice(arena, "../") catch @panic("OOM");
    for (to_components[common..], 0..) |component, index| {
        if (index != 0) prefix.append(arena, '/') catch @panic("OOM");
        prefix.appendSlice(arena, component) catch @panic("OOM");
    }
    if (prefix.items.len != 0 and prefix.items[prefix.items.len - 1] != '/') {
        prefix.append(arena, '/') catch @panic("OOM");
    }
    const result = prefix.toOwnedSlice(arena) catch @panic("OOM");
    std.mem.replaceScalar(u8, result, '\\', '/');
    return result;
}

const std = @import("std");
