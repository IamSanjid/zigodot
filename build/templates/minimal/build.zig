pub const InitializationLevel = enum(u32) {
    core = 0,
    servers = 1,
    scene = 2,
    editor = 3,
};

pub fn build(b: *std.Build) !void {
    const optimize = b.standardOptimizeOption(.{});
    const target = b.standardTargetOptions(.{});

    const minimum_initialization_level: InitializationLevel = .scene;
    const interface_header = b.option(
        std.Build.LazyPath,
        "interface_header",
        "Path to the GDExtension interface header file.",
    ) orelse b.path("gd_interface/gdextension_interface.h");
    const interface_json = b.option(
        std.Build.LazyPath,
        "interface_json",
        "Path to the GDExtension interface json file.",
    ) orelse b.path("gd_interface/gdextension_interface.json");
    const extension_api_json = b.option(
        std.Build.LazyPath,
        "extension_api_json",
        "Path to the Godot extension_api.json file.",
    ) orelse b.path("gd_interface/extension_api.json");
    const default_build_configuration: generator.BuildConfiguration = if (target.result.ptrBitWidth() == 32)
        .float_32
    else
        .float_64;
    const build_configuration = default_build_configuration;
    const bindgen_output_dir = "src/godot/bindings";
    const codegen_output_dir = "src/godot";
    const interface_import = "godot_interface";
    const member_init: generator.MemberInitialization = .zero;
    const strip_deprecation = false;

    // translate-c runs on the build host; the generated module is still
    // configured for the requested target by Translator.init.
    const translate_c = b.dependencyCanonical("translate_c", .{ .target = b.graph.host });
    const godot_interface: Translator = .init(b, translate_c, .{
        .c_source_file = interface_header,
        .target = target,
        .optimize = optimize,
        .default_init = member_init != .none,
    });

    const codegen_root = codegen_output_dir;
    const bindings_root = b.fmt("{s}/bindings.zig", .{bindgen_output_dir});
    const naming_root = b.fmt("{s}/naming.zig", .{codegen_root});

    const casez = b.dependency("casez", .{}).module("casez");
    // Resolved once and registered on the package so consumers of the build
    // helpers can inject it instead of declaring zlob in their own manifest.
    const zlob = b.dependency("zlob", .{
        .target = b.graph.host,
        .optimize = .fast,
        .@"static-only" = true,
    }).module("zlob");
    try b.package.modules.put(b.graph.arena, "zlob", zlob);
    const naming = b.createModule(.{
        .root_source_file = b.path(naming_root),
        .imports = &.{
            .{ .name = "casez", .module = casez },
        },
    });

    const generator_executable = generator.buildGenerator(b, .{
        .naming = naming,
        .root_source_file = b.path("generator/main.zig"),
    });

    const api_opts: generator.ApiOptions = .{
        .extension_api_json = extension_api_json,
        .build_configuration = build_configuration,
        .member_initialization = member_init,
        .strip_deprecation = strip_deprecation,
    };

    const bindgen_opt: generator.RunBindgenOptions = .{
        .api = api_opts,
        .generator = generator_executable,
        .interface_json = interface_json,
        .interface_import = interface_import,
    };
    const run_bindgen = generator.runBindgen(b, bindgen_opt, .{
        .output = .{ .source_tree = bindgen_output_dir },
        .stdio = .inherit,
        .cwd = b.path("."),
    });
    const bindgen_step = b.step(
        "bindgen",
        "Generate godot bindings into the source tree",
    );
    bindgen_step.dependOn(&run_bindgen.run.step);

    const codegen_opt: generator.RunCodegenOptions = .{
        .api = api_opts,
        .generator = generator_executable,
        .interface_json = interface_json,
    };
    const run_codegen = generator.runCodegen(b, codegen_opt, .{
        .output = .{ .source_tree = codegen_output_dir },
        .stdio = .inherit,
        .cwd = b.path("."),
    });
    // A standalone `codegen` request runs codegen only (no bindgen).
    // `gen` below depends on both runs directly, so the two backends (disjoint
    // output subtrees, separate run locks) execute concurrently there.
    const codegen_step = b.step(
        "codegen",
        "Generate the automatic-dispatch codegen layer into the source tree",
    );
    codegen_step.dependOn(&run_codegen.run.step);

    const gen_step = b.step(
        "gen",
        "Generate bindings and codegen into the source tree",
    );
    gen_step.dependOn(&run_bindgen.run.step);
    gen_step.dependOn(&run_codegen.run.step);

    const build_options = b.addOptions();
    build_options.addOption(InitializationLevel, "minimum_initialization_level", minimum_initialization_level);
    const build_options_module = build_options.createModule();

    const bindings = b.createModule(.{
        .root_source_file = b.path(bindings_root),
        .imports = &.{
            .{ .name = interface_import, .module = godot_interface.mod },
        },
        .target = target,
        .optimize = optimize,
    });

    const godot = b.createModule(.{
        .root_source_file = b.path(b.fmt("{s}/godot.zig", .{codegen_root})),
        .imports = &.{
            .{ .name = "build_options", .module = build_options_module },
            .{ .name = "bindings", .module = bindings },
            .{ .name = "naming", .module = naming },
        },
        .target = target,
        .optimize = optimize,
    });

    const lib = b.addLibrary(.{
        .name = @tagName(build_zon.name),
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/entrypoint.zig"),
            .imports = &.{
                .{ .name = "godot", .module = godot },
            },
            .target = target,
            .optimize = optimize,
        }),
        .linkage = .dynamic,
    });

    const bundle = godot_build.addBundle(b, lib, .{
        .entry_symbol = b.fmt("{s}_init", .{@tagName(build_zon.name)}),
    });
    b.getInstallStep().dependOn(bundle);

    // tools realm, should be a seperated from normal build/install.
    const tools_build = b.createNamespace();
    const template_name = tools_build.option([]const u8, "name", "Template out project name");
    const template_level = tools_build.option(template.Level, "level", "Template out project level") orelse .default;
    const template_outdir = tools_build.option([]const u8, "outdir", "Template out dir, required when running template!");

    const template_step = tools_build.step("template", "Generate template based on the current structure.");
    const template_gen_options: template.Options = .{
        .name = template_name,
        .level = template_level,
        .outdir = template_outdir,
        .extra_ignores = if (template_level == .minimal) &.{
            "src/godot/tests/",
            "src/godot/tests.zig",
        } else &.{},
        .optimize = optimize,
    };
    template_step.dependOn(template.gen(tools_build, template_gen_options));
}

const std = @import("std");

const build_zon = @import("build.zig.zon");
const Translator = @import("translate_c").Translator;

const generator = @import("build/generator.zig");
const godot_build = @import("build/godot.zig");
const template = @import("build/template.zig");
