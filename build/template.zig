pub const Options = struct {
    name: ?[]const u8 = null,
    level: Level = .default,
    template_manifest: []const u8 = "./build.zig.zon",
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
    const dependency = options.dependency;
    if (dependency == null and (!b.package.isRoot() or !hasDependency(b, "zlob"))) @panic(
        "pass .dependency = <zigodot dependency> to template.gen when calling from another package",
    );
    const zlob = if (dependency) |dep| dep.module("zlob") else b.dependency("zlob", .{
        .target = b.graph.host,
        .optimize = .fast, // zlob needs to be as fast as possible
        .@"static-only" = true,
    }).module("zlob");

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
            .root_source_file = if (dependency) |dep|
                dep.path("build/tools/template_gen.zig")
            else
                b.path("build/tools/template_gen.zig"),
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
    // repo_root
    run.addDirectoryArg2(b.path("."), .{ .make_absolute = true });
    // template_manifest
    run.addFileArg2(b.path(options.template_manifest), .{ .make_absolute = true });
    run.addArg(name);
    run.addArg(@tagName(options.level));
    run.addArg(outdir);
    run.addArgs(options.extra_ignores);
    // user provided extra_ignores
    run.addPassthruArgs();

    return &run.step;
}

const std = @import("std");

fn hasDependency(b: *std.Build, name: []const u8) bool {
    for (b.package.available_deps) |dep| {
        if (std.mem.eql(u8, dep[0], name)) return true;
    }
    return false;
}

const template_gen_mod = @import("tools/template_gen.zig");
pub const Level = template_gen_mod.Level;
const Template = template_gen_mod.Template;
