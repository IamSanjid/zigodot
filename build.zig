pub const InitializationLevel = enum(u32) {
    core = 0,
    servers = 1,
    scene = 2,
    editor = 3,
};

const source_root = "src";
const bindgen_layer_root = "src/bindings";
const codegen_layer_root = source_root;

pub fn build(b: *std.Build) !void {
    // Every package build registers the godot, godot-bindings, naming and
    // build_options modules plus the generator/staging steps they depend on.
    // Repository builds additionally own the source-tree bindgen/codegen/gen
    // runs with their generated-tree check, scan, template, the example
    // library/install, and the test-* steps.
    const optimize = b.standardOptimizeOption(.{});
    const target = b.standardTargetOptions(.{});

    const minimum_initialization_level: InitializationLevel = b.option(
        InitializationLevel,
        "minimum_initialization_level",
        "Minimum initialization level for the library",
    ) orelse .scene;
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
    const build_configuration = b.option(
        generator.BuildConfiguration,
        "build_configuration",
        "Builtin class layout build configuration; defaults from the target pointer width.",
    ) orelse default_build_configuration;
    const interface_import = b.option(
        []const u8,
        "interface_import",
        "Module name generated bindings import for the GDExtension interface.",
    ) orelse "godot_interface";
    const member_init = b.option(
        generator.MemberInitialization,
        "member_init",
        "Member initialization for generated interface and builtin extern structs.",
    ) orelse .zero;
    const strip_deprecation = b.option(
        bool,
        "strip_deprecation",
        "Strip deprecated interface and API members from generated output.",
    ) orelse false;

    // translate-c runs on the build host; the generated module is still
    // configured for the requested target by Translator.init.
    const translate_c = b.dependencyCanonical("translate_c", .{ .target = b.graph.host });
    const godot_interface: Translator = .init(b, translate_c, .{
        .c_source_file = interface_header,
        .target = target,
        .optimize = optimize,
        .default_init = member_init != .none,
    });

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
        .root_source_file = b.path("src/naming.zig"),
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

    const bindgen_run_opts: generator.RunBindgenOptions = .{
        .api = api_opts,
        .generator = generator_executable,
        .interface_json = interface_json,
        .interface_import = interface_import,
    };
    const bindgen_run = generator.runBindgen(b, bindgen_run_opts, .{
        .output = .declared_dir,
        .stdio = .silent,
        .cwd = b.path("."),
    });
    const bindgen_dir = generator.stageBindgenLayer(
        b,
        bindgen_layer_root,
        codegen_layer_root,
        bindgen_run.output_dir.?,
    );
    const codegen_run_opts: generator.RunCodegenOptions = .{
        .api = api_opts,
        .generator = generator_executable,
        .interface_json = interface_json,
    };
    const codegen_run = generator.runCodegen(b, codegen_run_opts, .{
        .output = .declared_dir,
        .stdio = .silent,
        .cwd = b.path("."),
    });
    const codegen_dir = generator.stageCodegenLayer(
        b,
        codegen_layer_root,
        bindgen_layer_root,
        codegen_run.output_dir.?,
    );

    const build_options_step = b.addOptions();
    build_options_step.addOption(
        InitializationLevel,
        "minimum_initialization_level",
        minimum_initialization_level,
    );
    const build_options = build_options_step.createModule();

    const bindings = b.addModule("godot-bindings", .{
        .root_source_file = bindgen_dir.path(b, "bindings.zig"),
        .imports = &.{
            .{ .name = interface_import, .module = godot_interface.mod },
        },
        .target = target,
        .optimize = optimize,
    });

    const godot = b.addModule("godot", .{
        .root_source_file = codegen_dir.path(b, "godot.zig"),
        .imports = &.{
            .{ .name = "build_options", .module = build_options },
            .{ .name = "bindings", .module = bindings },
            .{ .name = "naming", .module = naming },
        },
        .target = target,
        .optimize = optimize,
    });

    if (!b.package.isRoot()) return;

    const bindgen_output_dir = b.option(
        []const u8,
        "bindgen_output_dir",
        "Source-tree output directory for zig build bindgen/gen; module builds stage the fixed bindgen layer.",
    ) orelse bindgen_layer_root;
    const codegen_output_dir = b.option(
        []const u8,
        "codegen_output_dir",
        "Source-tree output directory for zig build codegen/gen; module builds stage the fixed codegen layer.",
    ) orelse codegen_layer_root;
    const godot_bin = b.option(
        []const u8,
        "godot_bin",
        "Godot executable used by the test-godot-live* steps; searches PATH when omitted.",
    );

    const source_bindgen = generator.runBindgen(b, bindgen_run_opts, .{
        .output = .{ .source_tree = bindgen_output_dir },
        .stdio = .inherit,
        .cwd = b.path("."),
    });
    const source_codegen = generator.runCodegen(b, codegen_run_opts, .{
        .output = .{ .source_tree = codegen_output_dir },
        .stdio = .inherit,
        .cwd = b.path("."),
    });

    // The generated trees are gitignored build output, so drift from the plan
    // is checked right after generation: the filtered test is skipped on a tree
    // that was never generated, but fails as soon as generated files exist.
    const generated_tree_check = generator.buildAndRunGeneratedTreeCheck(b, .{
        .naming = naming,
        .root_source_file = b.path("generator/checks.zig"),
        .build_configuration = build_configuration,
        .member_initialization = member_init,
        .strip_deprecation = strip_deprecation,
        .extension_api_json = extension_api_json,
        .interface_json = interface_json,
        .bindgen_output_dir = bindgen_output_dir,
        .codegen_output_dir = codegen_output_dir,
        .cwd = b.path("."),
    });
    generated_tree_check.step.dependOn(&source_bindgen.run.step);
    generated_tree_check.step.dependOn(&source_codegen.run.step);

    const bindgen_step = b.step(
        "bindgen",
        "Generate godot bindings into the source tree (manual/maintainer route; " ++
            "module builds generate into the cache automatically)",
    );
    bindgen_step.dependOn(&source_bindgen.run.step);

    const codegen_step = b.step(
        "codegen",
        "Generate the automatic-dispatch codegen layer into the source tree " ++
            "(manual/maintainer route; module builds generate into the cache automatically)",
    );
    codegen_step.dependOn(&source_codegen.run.step);

    const gen_step = b.step(
        "gen",
        "Generate bindings, codegen, and the scanned class namespace into the source tree " ++
            "(manual/maintainer route; module builds generate into the cache automatically)",
    );
    gen_step.dependOn(&source_bindgen.run.step);
    gen_step.dependOn(&source_codegen.run.step);
    gen_step.dependOn(&generated_tree_check.step);

    // tools realm, separate from normal build/install.
    const tools_build = b.createNamespace();
    const template_name = tools_build.option([]const u8, "name", "Template out project name");
    const template_level = tools_build.option(template.Level, "level", "Template out project level") orelse .default;
    const template_outdir = tools_build.option([]const u8, "outdir", "Template out dir, required when running template!");

    // Generates two *.gen.zig files based on the patterns and ignores.
    const scan = tools_build.step("scan", "Generate the extension class namespace modules.");
    const runtime_classes_scan = class_files.scanAndGenerate(tools_build, "example", .{
        .generated_module_path = "example/runtime.gen.zig",
        .ignores = &.{ "**/*.gen.zig", "*Editor*.zig", "*Plugin.zig" },
        .cwd = b.path("."),
    });
    const editor_classes_scan = class_files.scanAndGenerate(tools_build, "example", .{
        .generated_module_path = "example/editor.gen.zig",
        .patterns = &.{ "*Editor*.zig", "*Plugin*.zig" },
        .ignores = &.{"**/*.gen.zig"},
        .cwd = b.path("."),
    });
    scan.dependOn(&runtime_classes_scan.step);
    scan.dependOn(&editor_classes_scan.step);
    gen_step.dependOn(scan);

    const template_step = tools_build.step("template", "Generate template based on the current structure.");
    const template_gen_options: template.Options = .{
        .name = template_name,
        .level = template_level,
        .outdir = template_outdir,
        .extra_ignores = if (template_level == .minimal) &.{
            "src/tests/",
            "src/tests.zig",
        } else &.{},
        .optimize = optimize,
    };
    template_step.dependOn(template.gen(tools_build, template_gen_options));

    const lib = b.addLibrary(.{
        .name = @tagName(build_zon.name) ++ "_example",
        .root_module = b.createModule(.{
            .root_source_file = b.path("example/entrypoint.zig"),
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

    // tests realm
    const test_build = b.createNamespace();
    const test_filter = test_build.option(
        []const u8,
        "test-filter",
        "Only run generator tests matching this filter with test-gen.",
    );

    // This will print some texts on the stderr, normal test runner marks it as "failed",
    // set ZIG_BUILD_ERROR_STYLE=minimal and retry with `zig build test-gen --summary all`.
    const test_gen = generator.buildTestsAndRun(test_build, .{
        .naming = naming,
        .root_source_file = b.path("generator/tests.zig"),
        .test_filter = test_filter,
        .cwd = b.path("."),
    });
    const test_gen_step = test_build.step("test-gen", "Run all generator unit tests");
    test_gen_step.dependOn(&test_gen.run.step);

    const test_options: tests.Options = .{
        .godot_dir = codegen_dir,
        .source_root = source_root,
        .bindings = bindings,
        .build_options = build_options,
        .godot = godot,
        .naming = naming,
        .target = target,
        .optimize = optimize,
        .godot_bin = godot_bin,
    };

    // Step names, descriptions, and dependencies are owned here; build/tests.zig
    // only builds the test/run actions.
    const test_godot_step = test_build.step("test-godot", "Run runtime/godot layer tests and analyze generated code");
    test_godot_step.dependOn(tests.godotTests(test_build, test_options));

    const test_bindings_step = test_build.step("test-bindings", "Run hand-written bindings-layer tests");
    test_bindings_step.dependOn(tests.bindingsTests(test_build, test_options));

    const test_compile_errors_step = test_build.step(
        "test-compile-errors",
        "Check that pinned compile-time diagnostics are still emitted",
    );
    for (tests.compileErrorProbes(test_build, test_options)) |probe| {
        test_compile_errors_step.dependOn(&probe.step);
    }

    const live_tests = tests.liveTests(test_build, test_options);

    const test_godot_live_runtime_step = test_build.step(
        "test-godot-live-runtime",
        "Build the live GDExtension and run the game-process GDScript suites",
    );
    test_godot_live_runtime_step.dependOn(live_tests.runtime);

    const test_godot_live_editor_step = test_build.step(
        "test-godot-live-editor",
        "Build the live GDExtension and run the headless-editor plugin smoke test",
    );
    test_godot_live_editor_step.dependOn(live_tests.editor);

    const test_godot_live_step = test_build.step(
        "test-godot-live",
        "Build the live GDExtension and run the game and editor live tests",
    );
    // Runtime and editor are separate projects: each run writes only its own
    // `.godot/`, so the aggregate step can run them concurrently.
    test_godot_live_step.dependOn(live_tests.runtime);
    test_godot_live_step.dependOn(live_tests.editor);

    // Project test step: the project owns its dependencies. Template self-tests
    // are separate steps and are never forced into `test`.
    const test_step = test_build.step("test", "Run project tests");
    test_step.dependOn(test_godot_step);
    test_step.dependOn(test_bindings_step);
}

const std = @import("std");

const build_zon = @import("build.zig.zon");
const Translator = @import("translate_c").Translator;

pub const class_files = @import("build/class_files.zig");
pub const generator = @import("build/generator.zig");
pub const godot_build = @import("build/godot.zig");
const tests = @import("build/tests.zig");
pub const template = @import("build/template.zig");
