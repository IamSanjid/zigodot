pub const Options = struct {
    /// Project name; defaults to the outdir basename.
    name: ?[]const u8 = null,
    level: Level = .default,
    template_manifest: []const u8 = "./build.zig.zon",
    /// Destination directory; required, and must be empty or nonexistent.
    outdir: ?[]const u8 = null,
    /// Project-specific paths to omit from the copy. Scaffold-specific paths
    /// belong to the caller's build.zig.
    extra_ignores: []const []const u8 = &.{},
    optimize: std.lang.Optimize = .debug,
    /// Dependency providing the shared template assets (`zlob` and the
    /// template generator source); null resolves them in the calling build,
    /// which only works inside the zigodot checkout.
    dependency: ?*std.Build.Dependency = null,
};

const gitignore = @embedFile("../.gitignore");
const template_gitignore = @embedFile("templates/.gitignore");

pub fn gen(b: *std.Build, options: Options) *std.Build.Step {
    const casez = b.dependency("casez", .{}).module("casez");
    const zlob = dependency_assets.zlob(b, options.dependency);

    const outdir = options.outdir orelse return &b.addFail("Template was not provided with outdir!").step;
    const name = if (options.name) |n| n else std.fs.path.basename(outdir);

    const template_options = b.addOptions();
    template_options.addOption([]const u8, "default_ignore", gitignore);

    const templates = b.addOptions();
    const readme = @embedFile("templates/README.md");
    const gitattributes = @embedFile("../.gitattributes");
    templates.addOption(Template, "default", .{
        .readme = readme,
        .build_zig = @embedFile("templates/default/build.zig"),
        .entrypoint = @embedFile("templates/default/entrypoint.zig"),
        .gitignore = template_gitignore,
        .gitattributes = gitattributes,
    });
    templates.addOption(Template, "minimal", .{
        .readme = readme,
        .build_zig = @embedFile("templates/minimal/build.zig"),
        .entrypoint = @embedFile("templates/minimal/entrypoint.zig"),
        .gitignore = template_gitignore,
        .gitattributes = gitattributes,
    });

    const template_gen = b.addExecutable(.{
        .name = "template_gen",
        .root_module = b.createModule(.{
            .root_source_file = dependency_assets.file(
                b,
                options.dependency,
                "build/tools/template_gen.zig",
            ),
            .target = b.graph.host,
            .optimize = options.optimize,
            .imports = &.{
                .{ .name = "casez", .module = casez },
                .{ .name = "zlob", .module = zlob },
                .{ .name = "options", .module = template_options.createModule() },
                .{ .name = "templates", .module = templates.createModule() },
            },
        }),
    });

    const run = b.addRunArtifact(template_gen);
    run.stdio = .inherit;
    run.setCwd(b.path("."));
    run.addDirectoryArg2(b.path("."), .{ .make_absolute = true });
    run.addFileArg2(b.path(options.template_manifest), .{ .make_absolute = true });
    run.addArg(name);
    run.addArg(@tagName(options.level));
    run.addArg(outdir);
    run.addArgs(options.extra_ignores);
    run.addPassthruArgs();

    return &run.step;
}

const std = @import("std");

const dependency_assets = @import("dependency.zig");
const template_gen_mod = @import("tools/template_gen.zig");
pub const Level = template_gen_mod.Level;
const Template = template_gen_mod.Template;
