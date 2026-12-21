pub const Level = enum {
    minimal,
    default,

    pub fn fromSlice(slice: []const u8) Level {
        inline for (@typeInfo(Level).@"enum".field_names) |name| {
            if (std.mem.eql(u8, slice, name)) {
                return @field(Level, name);
            }
        }
        return .default;
    }
};

pub const Template = struct {
    readme: []const u8,
    build_zig: []const u8,
    entrypoint: []const u8,
    gitignore: []const u8,
    gitattributes: []const u8,

    fn fileSubPath(comptime field_name: [:0]const u8) [:0]const u8 {
        comptime {
            if (std.mem.eql(u8, field_name, "readme")) {
                return "README.md";
            } else if (std.mem.eql(u8, field_name, "build_zig")) {
                return "build.zig";
            } else if (std.mem.eql(u8, field_name, "entrypoint")) {
                return "src/entrypoint.zig";
            } else if (std.mem.eql(u8, field_name, "gitignore")) {
                return ".gitignore";
            } else if (std.mem.eql(u8, field_name, "gitattributes")) {
                return ".gitattributes";
            } else {
                @compileError("The field '" ++ field_name ++ "' doesn't exist, or not handled.");
            }
        }
    }
};

const ResolvedTemplate = blk: {
    const info = @typeInfo(Template).@"struct";
    var field_types: [info.field_types.len]type = undefined;
    for (0..info.field_types.len) |i| {
        field_types[i] = struct { []const u8, []const u8 };
    }
    break :blk @Struct(.auto, null, info.field_names, &field_types, &@splat(.{}));
};

const Placeholders = struct {
    pub const Name = "name";
    pub const NameIdent = "name_ident";
    pub const CurrentZigVersion = "current_zig_version";

    name: []const u8,
    name_ident: []const u8,
    current_zig_version: []const u8,
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const gpa = init.gpa;
    const io = init.io;
    const rng = std.Random.IoSource{ .io = io };

    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 5) {
        std.log.err(
            "usage: template_gen <repo_root> <template_manifest> <name> <level> <outdir> [extra ignore...]",
            .{},
        );
        return error.InsufficientArgs;
    }

    const repo_root = args[1];
    const template_manifest = args[2];
    const name = args[3];
    const level: Level = .fromSlice(args[4]);
    const outdir = args[5];

    const ignore: []const u8 = blk: {
        if (args.len > 6) {
            const extra = try std.mem.join(arena, "\n", args[6..]);
            break :blk try std.fmt.allocPrint(arena, "{s}\n{s}", .{ extra, options.default_ignore });
        }
        break :blk options.default_ignore;
    };

    if (try dirIsEmpty(io, outdir)) |empty| {
        if (!empty) {
            std.log.err("The outdir: {s} is not empty.", .{outdir});
            return error.OutDirNotEmpty;
        }
    } else {
        try std.Io.Dir.cwd().createDirPath(io, outdir);
    }

    const legacy_layout = try hasPath(
        io,
        try std.fs.path.join(arena, &.{ repo_root, "src", "godot", "godot.zig" }),
    );
    const core_tree: Tree = if (legacy_layout)
        .{ .source = "src/godot", .dest_prefix = "src/godot" }
    else
        .{ .source = "src", .dest_prefix = "src/godot" };

    {
        var copy_group: std.Io.Group = .init;
        errdefer copy_group.cancel(io);

        inline for (durable_trees) |tree| {
            try copy_group.concurrent(
                io,
                copyFromRepoDirToTask,
                .{ arena, io, repo_root, tree, outdir, ignore },
            );
        }
        try copy_group.concurrent(
            io,
            copyFromRepoDirToTask,
            .{ arena, io, repo_root, core_tree, outdir, ignore },
        );

        try copy_group.await(io);
    }

    const name_ident = try casez.allocConvert(arena, .snake, name);
    const fingerprint = std.Build.Package.Fingerprint.generate(rng.interface(), name_ident).int();
    std.log.debug("Generated fingerprint: 0x{x}", .{fingerprint});
    var template = try resolveTemplate(gpa, level, .{
        .name = name,
        .name_ident = name_ident,
        .current_zig_version = builtin.zig_version_string,
    });
    defer freeTemplate(&template, gpa);
    try writeTemplate(io, template, outdir);

    try writeManifest(arena, io, template_manifest, outdir, name_ident, fingerprint);
}

fn hasPath(io: std.Io, path: []const u8) !bool {
    std.Io.Dir.cwd().access(io, path, .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return err,
    };
    return true;
}

/// Returns null when the directory does not exist, otherwise whether it has no
/// entries.
fn dirIsEmpty(io: std.Io, path: []const u8) !?bool {
    var dir = std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    defer dir.close(io);

    var it = dir.iterate();
    return (try it.next(io)) == null;
}

fn copyFromRepoDirToTask(
    arena: std.mem.Allocator,
    io: std.Io,
    repo_root: []const u8,
    tree: Tree,
    out_dir: []const u8,
    ignore: []const u8,
) std.Io.Cancelable!void {
    copyFromRepoDirTo(arena, io, repo_root, tree, out_dir, ignore) catch |e| {
        std.log.err("Failed to copy: {}", .{e});
        return error.Canceled;
    };
}

/// Copies the `tree.source` subtree of `repo_root` into the existing `out_dir`
/// under `tree.dest_prefix`, preserving the paths below the source. Paths
/// matched by the repository-root-relative `ignore` document are skipped.
fn copyFromRepoDirTo(
    arena: std.mem.Allocator,
    io: std.Io,
    repo_root: []const u8,
    tree: Tree,
    out_dir: []const u8,
    ignore: []const u8,
) !void {
    const pattern = try std.fmt.allocPrint(arena, "{s}/**", .{tree.source});

    // Both walks share the repository root so entries' relative paths are
    // repository-relative; the source handle copies from the same root.
    const source_dir = try std.Io.Dir.cwd().openDir(io, repo_root, .{});
    defer source_dir.close(io);
    const dest_dir = try std.Io.Dir.cwd().openDir(io, out_dir, .{});
    defer dest_dir.close(io);

    var ctx: CopyWalk = .{
        .arena = arena,
        .io = io,
        .source_dir = source_dir,
        .dest_dir = dest_dir,
        .source = tree.source,
        .dest_prefix = tree.dest_prefix,
    };

    const rules = try zlob.walk.run(arena, repo_root, .{
        .threads = 1,
        .include_hidden = true,
        .report_dirs = true,
        // The walk and `ignore` are both rooted at the repository root, so the
        // document applies as-is; per-directory .gitignore discovery would
        // layer unrelated rules on top of it.
        .respect_git = false,
        .extra_ignore = ignore,
        .pattern = pattern,
        // `include_hidden` filters directory entries; the pattern must also
        // allow dot basenames so hidden template assets (`.gdextension`) are
        // copied.
        .pattern_flags = .{ .brace = true, .doublestar_recursive = true, .period = true },
        .io = io,
    }, .{ .context = &ctx, .visit = copyEntry });
    rules.deinit();
    arena.destroy(rules);

    if (ctx.failure) |err| {
        std.log.err("cannot copy '{s}/{s}' into '{s}' ('{s}'): {t}", .{
            repo_root, tree.source, out_dir, ctx.failure_path orelse "?", err,
        });
        return err;
    }
    std.log.debug("copied '{s}/{s}' into '{s}': {d} files, {d} directories, {d} other", .{
        repo_root, tree.source, out_dir, ctx.files, ctx.dirs, ctx.other,
    });
}

const CopyWalk = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    /// Repository root; files are copied from here by repository-relative path.
    source_dir: std.Io.Dir,
    /// Template output root; entries land under `dest_prefix` with the source prefix replaced.
    dest_dir: std.Io.Dir,
    source: []const u8,
    dest_prefix: []const u8,
    files: usize = 0,
    dirs: usize = 0,
    other: usize = 0,
    failure: ?anyerror = null,
    failure_path: ?[]const u8 = null,

    /// Maps `source_rel`, which must start with `source`, to its output path
    /// under `dest_prefix`.
    fn destPath(self: *CopyWalk, source_rel: []const u8) ![]const u8 {
        return std.mem.concat(self.arena, u8, &.{
            self.dest_prefix,
            source_rel[self.source.len..],
        });
    }

    fn recordFailure(self: *CopyWalk, path: []const u8, err: anyerror) void {
        if (self.failure != null) return;
        self.failure = err;
        self.failure_path = self.arena.dupe(u8, path) catch null;
    }
};

fn copyEntry(context: ?*anyopaque, entry: *const zlob.walk.Entry) zlob.walk.VisitAction {
    const ctx: *CopyWalk = @ptrCast(@alignCast(context.?));
    if (ctx.failure != null) return .stop;

    const rel = entry.relativePath();
    const dest_rel = ctx.destPath(rel) catch |err| {
        ctx.recordFailure(rel, err);
        return .stop;
    };
    switch (entry.kind) {
        .directory => {
            ctx.dest_dir.createDirPath(ctx.io, dest_rel) catch |err| {
                ctx.recordFailure(dest_rel, err);
                return .stop;
            };
            ctx.dirs += 1;
        },
        .file => {
            ctx.source_dir.copyFile(rel, ctx.dest_dir, dest_rel, ctx.io, .{
                .make_path = true,
                .replace = true,
            }) catch |err| {
                ctx.recordFailure(dest_rel, err);
                return .stop;
            };
            ctx.files += 1;
        },
        else => {
            ctx.other += 1;
            std.log.warn("template: skipping {s} entry '{s}'", .{
                @tagName(entry.kind), rel,
            });
        },
    }
    return .cont;
}

fn writeTemplate(
    io: std.Io,
    template: ResolvedTemplate,
    outdir: []const u8,
) !void {
    const dir = try std.Io.Dir.cwd().openDir(io, outdir, .{});
    defer dir.close(io);

    inline for (@typeInfo(Template).@"struct".field_names) |field_name| {
        const sub_path = @field(template, field_name)[1];
        if (std.fs.path.dirname(sub_path)) |dirname| {
            try dir.createDirPath(io, dirname);
        }
        try dir.writeFile(io, .{
            .data = @field(template, field_name)[0],
            .sub_path = sub_path,
        });
    }
}

fn resolveTemplate(gpa: std.mem.Allocator, level: Level, placeholders: Placeholders) !ResolvedTemplate {
    switch (level) {
        .default => {
            var instance: ResolvedTemplate = undefined;
            inline for (@typeInfo(ResolvedTemplate).@"struct".field_names) |field_name| {
                @field(instance, field_name) = .{
                    try replacePlaceholders(
                        gpa,
                        @field(templates.default, field_name),
                        placeholders,
                    ),
                    try replacePlaceholders(gpa, comptime Template.fileSubPath(field_name), placeholders),
                };
            }
            return instance;
        },
        .minimal => {
            var instance: ResolvedTemplate = undefined;
            inline for (@typeInfo(ResolvedTemplate).@"struct".field_names) |field_name| {
                @field(instance, field_name) = .{
                    try replacePlaceholders(
                        gpa,
                        @field(templates.minimal, field_name),
                        placeholders,
                    ),
                    try replacePlaceholders(gpa, comptime Template.fileSubPath(field_name), placeholders),
                };
            }
            return instance;
        },
    }
}

fn freeTemplate(template: *ResolvedTemplate, gpa: std.mem.Allocator) void {
    inline for (@typeInfo(ResolvedTemplate).@"struct".field_names) |field_name| {
        gpa.free(@field(template, field_name)[0]);
        gpa.free(@field(template, field_name)[1]);
    }
}

fn writeManifest(
    arena: std.mem.Allocator,
    io: std.Io,
    template_manifest: []const u8,
    outdir: []const u8,
    name_ident: []const u8,
    fingerprint: u64,
) !void {
    const base_manifest_name = "build.zig.zon";
    const dest_manifest = try std.fs.path.join(arena, &.{ outdir, base_manifest_name });

    const manifest_bytes = try std.Io.Dir.cwd().readFileAllocOptions(
        io,
        template_manifest,
        arena,
        .limited(10 * 1024 * 1024),
        .of(u8),
        0,
    );
    const fingerprint_str = try std.fmt.allocPrint(arena, "0x{x}", .{fingerprint});

    var ast = try std.zig.Ast.parse(arena, manifest_bytes, .{ .mode = .zon });
    if (ast.errors.len > 0) {
        try std.zig.printAstErrorsToStderr(arena, io, ast, template_manifest, .auto);
        return error.InvalidTemplateManifest;
    }

    var buf: [2]std.zig.Ast.Node.Index = undefined;
    const struct_init = ast.fullStructInit(&buf, ast.nodeData(.root).node) orelse
        return error.InvalidTemplateManifest;

    const Edit = struct {
        start: u32,
        end: u32,
        replacement: []const u8,

        fn init(
            oast: *const std.zig.Ast,
            field_init: std.zig.Ast.Node.Index,
            replacement: []const u8,
        ) @This() {
            const main_token = oast.nodeMainToken(field_init);
            const start = oast.tokenStart(main_token);
            const last_token = oast.lastToken(field_init) + 1;
            const end = oast.tokenStart(last_token);

            return .{ .start = start, .end = end, .replacement = replacement };
        }
    };
    var name_edit: ?Edit = null;
    var fingerprint_edit: ?Edit = null;

    for (struct_init.ast.fields) |field_init| {
        const name_token = ast.firstToken(field_init) - 2;
        if (ast.tokenTag(name_token) != .identifier) continue;
        const field_name = ast.tokenSlice(name_token);
        if (std.mem.eql(u8, field_name, "name") or std.mem.eql(u8, field_name, "@\"name\"")) {
            name_edit = .init(&ast, field_init, name_ident);
            if (fingerprint_edit != null) break;
        } else if (std.mem.eql(u8, field_name, "fingerprint") or std.mem.eql(u8, field_name, "@\"fingerprint\"")) {
            fingerprint_edit = .init(&ast, field_init, fingerprint_str);
            if (name_edit != null) break;
        }
    }

    const name = name_edit orelse return error.InvalidTemplateManifest;
    const fp = fingerprint_edit orelse return error.InvalidTemplateManifest;

    // detecting which "token" occurred first...
    const first, const second = if (name.start > fp.start) .{ fp, name } else .{ name, fp };

    const dest_file = try std.Io.Dir.cwd().createFile(io, dest_manifest, .{});
    defer dest_file.close(io);

    var s_buf: [1024]u8 = undefined;
    var s_writer = dest_file.writerStreaming(io, &s_buf);
    defer s_writer.flush() catch |e| {
        std.log.err("Couldn't flush the manifest file: {}", .{e});
        std.process.exit(2);
    };
    const writer = &s_writer.interface;

    try writer.writeAll(manifest_bytes[0..first.start]);
    try writer.writeAll(first.replacement);
    // in-between contents of first and second range...
    try writer.writeAll(manifest_bytes[first.end..second.start]);
    try writer.writeAll(second.replacement);
    try writer.writeAll(manifest_bytes[second.end..]);
}

/// Replaces every placeholder in `raw`, feeding each replacement's output into
/// the next pass. `final` is owned by `gpa`; it is freed as soon as the next
/// pass no longer needs it, including when an allocation fails.
fn replacePlaceholders(gpa: std.mem.Allocator, raw: []const u8, placeholders: Placeholders) ![]const u8 {
    var final: []const u8 = try gpa.dupe(u8, raw);
    errdefer gpa.free(final);
    inline for (comptime std.meta.declarations(Placeholders)) |decl| {
        const field_name = comptime @field(Placeholders, decl);
        const next = try std.mem.replaceOwned(u8, gpa, final, "${" ++ decl ++ "}", @field(placeholders, field_name));
        gpa.free(final);
        final = next;
    }
    return final;
}

const Tree = struct {
    source: []const u8,
    dest_prefix: []const u8,
};

const durable_trees = [_]Tree{
    .{ .source = "build", .dest_prefix = "build" },
    .{ .source = "gd_interface", .dest_prefix = "gd_interface" },
    .{ .source = "generator", .dest_prefix = "generator" },
};

const std = @import("std");
const builtin = @import("builtin");

const casez = @import("casez");
const zlob = @import("zlob");

const options = @import("options");
const templates = @import("templates");
