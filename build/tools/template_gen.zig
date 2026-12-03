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
    build_zon: []const u8,
    entrypoint: []const u8,
    gitignore: []const u8,
    gitattributes: []const u8,

    fn fileSubPath(comptime field_name: [:0]const u8) [:0]const u8 {
        comptime {
            if (std.mem.eql(u8, field_name, "readme")) {
                return "README.md";
            } else if (std.mem.eql(u8, field_name, "build_zig")) {
                return "build.zig";
            } else if (std.mem.eql(u8, field_name, "build_zon")) {
                return "build.zig.zon";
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
    pub const Fingerprint = "fingerprint";
    pub const CurrentZigVersion = "current_zig_version";

    name: []const u8,
    name_ident: []const u8,
    fingerprint: []const u8,
    current_zig_version: []const u8,
};

// Copy pasted from: https://codeberg.org/ziglang/zig/src/commit/cc0d77bdf3f98c11960f2e054cfc6be2343883bb/lib/compiler/Maker/Package.zig#L7-L32
pub const Fingerprint = bitpack struct(u64) {
    id: u32,
    checksum: u32,

    pub fn init(id: u32, name: []const u8) Fingerprint {
        return .{
            .id = id,
            .checksum = std.hash.Crc32.hash(name),
        };
    }

    pub fn generate(rng: std.Random, name: []const u8) Fingerprint {
        return .init(rng.intRangeLessThan(u32, 1, 0xffffffff), name);
    }

    pub fn validate(n: Fingerprint, name: []const u8) bool {
        switch (n.id) {
            0x00000000, 0xffffffff => return false,
            else => return std.hash.Crc32.hash(name) == n.checksum,
        }
    }

    pub fn int(n: Fingerprint) u64 {
        return @bitCast(n);
    }
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const gpa = init.gpa;
    const io = init.io;
    const rng = std.Random.IoSource{ .io = io };

    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 5) {
        std.log.err(
            "usage: template_gen <repo_root> <name> <level> <outdir> [extra ignore...]",
            .{},
        );
        return error.InsufficientArgs;
    }

    const repo_root = args[1];
    const name = args[2];
    const level: Level = .fromSlice(args[3]);
    const outdir = args[4];

    const ignore: []const u8 = blk: {
        if (args.len > 5) {
            const extra = try std.mem.join(arena, "\n", args[5..]);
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

    {
        var copy_group: std.Io.Group = .init;
        errdefer copy_group.cancel(io);

        try copy_group.concurrent(io, copyFromRepoDirToTask, .{ arena, io, repo_root, "build", outdir, ignore });
        try copy_group.concurrent(io, copyFromRepoDirToTask, .{ arena, io, repo_root, "gd_interface", outdir, ignore });
        try copy_group.concurrent(io, copyFromRepoDirToTask, .{ arena, io, repo_root, "generator", outdir, ignore });
        try copy_group.concurrent(io, copyFromRepoDirToTask, .{ arena, io, repo_root, "src", outdir, ignore });

        try copy_group.await(io);
    }

    const name_ident = try casez.allocConvert(arena, .snake, name);
    const fingerprint: []const u8 = try std.fmt.allocPrint(
        arena,
        "0x{x}",
        .{Fingerprint.generate(rng.interface(), name_ident).int()},
    );
    std.log.debug("Generated fingerprint: {s}", .{fingerprint});
    var template = try resolveTemplate(gpa, level, .{
        .name = name,
        .name_ident = name_ident,
        .fingerprint = fingerprint,
        .current_zig_version = builtin.zig_version_string,
    });
    defer freeTemplate(&template, gpa);
    try writeTemplate(io, template, outdir);
}

/// null  -> directory doesn't exist
/// true  -> exists and is empty
/// false -> exists and has entries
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
    sub_dir: []const u8,
    out_dir: []const u8,
    ignore: []const u8,
) std.Io.Cancelable!void {
    copyFromRepoDirTo(arena, io, repo_root, sub_dir, out_dir, ignore) catch |e| {
        std.log.err("Failed to copy: {}", .{e});
        return error.Canceled;
    };
}

/// Copies the `sub_dir` subtree of `repo_root` into the existing `out_dir`,
/// keeping the repository-relative destination path (so template output keeps
/// `build/`, `gd_interface/`, `generator/`, and `src/`). Paths matched by the
/// repository-root-relative `ignore` document are skipped.
fn copyFromRepoDirTo(
    arena: std.mem.Allocator,
    io: std.Io,
    repo_root: []const u8,
    sub_dir: []const u8,
    out_dir: []const u8,
    ignore: []const u8,
) !void {
    const pattern = try std.fmt.allocPrint(arena, "{s}/**", .{sub_dir});

    // Both walks share the repository root so entries' relative paths are
    // repository-relative; the source handle copies from the same root.
    const source_dir = try std.Io.Dir.cwd().openDir(io, repo_root, .{});
    defer source_dir.close(io);
    const dest_dir = try std.Io.Dir.cwd().openDir(io, out_dir, .{});
    defer dest_dir.close(io);

    var ctx: CopyContext = .{
        .arena = arena,
        .io = io,
        .source_dir = source_dir,
        .dest_dir = dest_dir,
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
            repo_root, sub_dir, out_dir, ctx.failure_path orelse "?", err,
        });
        return err;
    }
    std.log.debug("copied '{s}/{s}' into '{s}': {d} files, {d} directories, {d} other", .{
        repo_root, sub_dir, out_dir, ctx.files, ctx.dirs, ctx.skipped,
    });
}

const CopyContext = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    /// Repository root; files are copied from here by repository-relative path.
    source_dir: std.Io.Dir,
    /// Template output root; repository-relative paths land unchanged here.
    dest_dir: std.Io.Dir,
    files: usize = 0,
    dirs: usize = 0,
    skipped: usize = 0,
    failure: ?anyerror = null,
    failure_path: ?[]const u8 = null,

    fn recordFailure(self: *CopyContext, entry: *const zlob.walk.Entry, err: anyerror) void {
        if (self.failure != null) return;
        self.failure = err;
        self.failure_path = self.arena.dupe(u8, entry.path) catch null;
    }
};

fn copyEntry(context: ?*anyopaque, entry: *const zlob.walk.Entry) zlob.walk.VisitAction {
    const ctx: *CopyContext = @ptrCast(@alignCast(context.?));
    if (ctx.failure != null) return .stop;

    // Repository-relative: the same path the template output keeps.
    const rel = entry.relativePath();
    switch (entry.kind) {
        .directory => {
            ctx.dest_dir.createDirPath(ctx.io, rel) catch |err| {
                ctx.recordFailure(entry, err);
                return .stop;
            };
            ctx.dirs += 1;
        },
        .file => {
            ctx.source_dir.copyFile(rel, ctx.dest_dir, rel, ctx.io, .{
                .make_path = true,
                .replace = true,
            }) catch |err| {
                ctx.recordFailure(entry, err);
                return .stop;
            };
            ctx.files += 1;
        },
        else => {
            ctx.skipped += 1;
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

const std = @import("std");
const builtin = @import("builtin");

const casez = @import("casez");
const zlob = @import("zlob");

const options = @import("options");
const templates = @import("templates");
