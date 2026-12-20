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
    const gdext_interface_header = b.option(
        std.Build.LazyPath,
        "gdext_interface_header",
        "Path to the GDExtension interface header file.",
    ) orelse b.path("gd_interface/gdextension_interface.h");
    const gdext_interface_json = b.option(
        []const u8,
        "gdext_interface_json",
        "Path to the GDExtension interface json file.",
    ) orelse "gd_interface/gdextension_interface.json";
    const gdext_extension_api_json = b.option(
        []const u8,
        "gdext_extension_api_json",
        "Path to the Godot extension_api.json file.",
    ) orelse "gd_interface/extension_api.json";
    const default_builtin_build_conf: generator.BuildConfiguration = if (target.result.ptrBitWidth() == 32)
        .float_32
    else
        .float_64;
    const gdext_builtin_build_conf = default_builtin_build_conf;
    const gdext_bindgen_output_dir = "src/godot/bindings";
    const gdext_codegen_output_dir = "src/godot";
    const gdext_interface_import = "godot_interface";
    const gdext_member_init: generator.MemberInitialization = .zero;
    const gdext_strip_deprecation = false;

    // translate-c runs on the build host; the generated module is still
    // configured for the requested target by Translator.init.
    const translate_c = b.dependencyCanonical("translate_c", .{ .target = b.graph.host });
    const godot_interface: Translator = .init(b, translate_c, .{
        .c_source_file = gdext_interface_header,
        .target = target,
        .optimize = optimize,
        .default_init = gdext_member_init != .none,
    });

    const layer_root = gdext_codegen_output_dir;
    const bindings_root = b.fmt("{s}/bindings.zig", .{gdext_bindgen_output_dir});
    const naming_root = b.fmt("{s}/naming.zig", .{layer_root});

    const casez = b.dependency("casez", .{}).module("casez");
    const naming = b.createModule(.{
        .root_source_file = b.path(naming_root),
        .imports = &.{
            .{ .name = "casez", .module = casez },
        },
    });

    const generator_executable = generator.buildGenerator(b, naming);

    const api_opts: generator.ApiOptions = .{
        .extension_api_json = gdext_extension_api_json,
        .builtin_build_conf = gdext_builtin_build_conf,
        .member_initialization = gdext_member_init,
        .strip_deprecation = gdext_strip_deprecation,
    };

    const bindgen_opt: generator.RunBindgenOptions = .{
        .api = api_opts,
        .generator = generator_executable,
        .interface_json = gdext_interface_json,
        .output_dir = gdext_bindgen_output_dir,
        .interface_import = gdext_interface_import,
    };
    const run_bindgen = generator.runBindgen(b, bindgen_opt);
    const bindgen_step = b.step("bindgen", "Generate godot bindings");
    bindgen_step.dependOn(&run_bindgen.step);

    const codegen_opt: generator.RunCodegenOptions = .{
        .api = api_opts,
        .generator = generator_executable,
        .output_dir = gdext_codegen_output_dir,
        .interface_json = gdext_interface_json,
    };
    const run_codegen = generator.runCodegen(b, codegen_opt);
    // A standalone `codegen` request keeps its documented bindgen-first order.
    // `gen` below depends on both runs directly, so the two backends (disjoint
    // output subtrees, separate run locks) execute concurrently there.
    const codegen_step = b.step("codegen", "Generate the automatic-dispatch codegen layer");
    codegen_step.dependOn(&run_codegen.step);

    const gen_step = b.step("gen", "Generate bindings and codegen");
    gen_step.dependOn(&run_bindgen.step);
    gen_step.dependOn(&run_codegen.step);

    const build_options = b.addOptions();
    build_options.addOption(InitializationLevel, "minimum_initialization_level", minimum_initialization_level);
    const build_options_module = build_options.createModule();

    const bindings = b.createModule(.{
        .root_source_file = b.path(bindings_root),
        .imports = &.{
            .{ .name = gdext_interface_import, .module = godot_interface.mod },
        },
        .target = target,
        .optimize = optimize,
    });

    const godot = b.createModule(.{
        .root_source_file = b.path(b.fmt("{s}/godot.zig", .{layer_root})),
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
            "src/example/",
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
