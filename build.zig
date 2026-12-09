pub const InitializationLevel = enum(u32) {
    core = 0,
    servers = 1,
    scene = 2,
    editor = 3,
};

pub fn build(b: *std.Build) !void {
    const optimize = b.standardOptimizeOption(.{});
    const target = b.standardTargetOptions(.{});

    const minimum_initialization_level: InitializationLevel = b.option(
        InitializationLevel,
        "minimum_initialization_level",
        "Minimum initialization level for the library",
    ) orelse .scene;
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
    const gdext_builtin_build_conf = b.option(
        generator.BuildConfiguration,
        "gdext_builtin_build_conf",
        "Builtin class layout build configuration; defaults from the target pointer width.",
    ) orelse default_builtin_build_conf;
    const gdext_bindgen_output_dir = b.option(
        []const u8,
        "gdext_bindgen_output_dir",
        "Bindgen output directory; must contain the hand-written bindings.zig module root.",
    ) orelse "src/godot/bindings";
    const gdext_codegen_output_dir = b.option(
        []const u8,
        "gdext_codegen_output_dir",
        "Root directory of the generated codegen layer; must contain dispatcher.zig, godot.zig, naming.zig and variant_args.zig.",
    ) orelse "src/godot";
    const gdext_interface_import = b.option(
        []const u8,
        "gdext_interface_import",
        "Module name generated bindings import for the GDExtension interface.",
    ) orelse "godot_interface";
    const gdext_member_init = b.option(
        generator.MemberInitialization,
        "gdext_member_init",
        "Member initialization for generated interface and builtin extern structs.",
    ) orelse .zero;
    const gdext_strip_deprecation = b.option(
        bool,
        "gdext_strip_deprecation",
        "Strip deprecated interface and API members from generated output.",
    ) orelse false;
    const godot_bin = b.option(
        []const u8,
        "godot_bin",
        "Godot executable used by the test-godot-live* steps; searches PATH when omitted.",
    );
    const template_name = b.option([]const u8, "name", "Template out project name");
    const template_level = b.option(template.Level, "level", "Template out project level") orelse .default;
    const template_outdir = b.option([]const u8, "outdir", "Template out dir, required when running template!");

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

    const test_gen_run = generator.buildAndRunTests(b, .{ .naming = naming });
    const test_gen_step = b.step("test-gen", "Run all generator unit tests");
    test_gen_step.dependOn(&test_gen_run.step);

    // The generated trees are gitignored build output, so drift from the plan
    // is checked right after generation: the filtered test is skipped on a tree
    // that was never generated, but fails as soon as generated files exist.
    const generated_tree_check = generator.buildAndRunGeneratedTreeCheck(b, .{
        .naming = naming,
        .builtin_build_conf = gdext_builtin_build_conf,
        .member_initialization = gdext_member_init,
        .strip_deprecation = gdext_strip_deprecation,
    });
    generated_tree_check.step.dependOn(&run_bindgen.step);
    generated_tree_check.step.dependOn(&run_codegen.step);

    const gen_step = b.step("gen", "Generate bindings, codegen, and the scanned class namespace");
    gen_step.dependOn(&run_bindgen.step);
    gen_step.dependOn(&run_codegen.step);
    gen_step.dependOn(&generated_tree_check.step);

    // Benchmark harness: runs generation into cache-owned output roots,
    // reports medians and deterministic output budgets, then deletes the
    // generated trees (only the baseline file survives; `-- --keep` retains
    // them for inspection). Deliberately not reachable from `gen` or `test`.
    const gen_bench = generator.buildBenchmarkAndRun(b, .{
        .api = api_opts,
        .generator = generator_executable,
        .interface_json = gdext_interface_json,
        .interface_import = gdext_interface_import,
        .cache_root = b.graph.path(.local_cache, ""),
    });
    const gen_bench_step = b.step("gen-bench", "Run the generation benchmark harness");
    gen_bench_step.dependOn(&gen_bench.step);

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

    const test_options: tests.Options = .{
        .layer_root = layer_root,
        .bindings = bindings,
        .build_options = build_options_module,
        .godot = godot,
        .naming = naming,
        .target = target,
        .optimize = optimize,
        .generated_steps = &.{ &run_bindgen.step, &run_codegen.step },
        .godot_bin = godot_bin,
    };

    // Step names, descriptions, and dependencies are owned here; build/tests.zig
    // only builds the test/run actions.
    const test_godot_step = b.step("test-godot", "Run runtime/godot layer tests and analyze generated code");
    test_godot_step.dependOn(tests.godotTests(b, test_options));

    const test_bindings_step = b.step("test-bindings", "Run hand-written bindings-layer tests");
    test_bindings_step.dependOn(tests.bindingsTests(b, test_options));

    const test_compile_errors_step = b.step(
        "test-compile-errors",
        "Check that pinned compile-time diagnostics are still emitted",
    );
    for (tests.compileErrorProbes(b, test_options)) |probe| {
        test_compile_errors_step.dependOn(&probe.step);
    }

    const live_tests = tests.liveTests(b, test_options);

    const test_godot_live_runtime_step = b.step(
        "test-godot-live-runtime",
        "Build the live GDExtension and run the game-process GDScript suites",
    );
    test_godot_live_runtime_step.dependOn(live_tests.runtime);

    const test_godot_live_editor_step = b.step(
        "test-godot-live-editor",
        "Build the live GDExtension and run the headless-editor plugin smoke test",
    );
    test_godot_live_editor_step.dependOn(live_tests.editor);

    const test_godot_live_step = b.step(
        "test-godot-live",
        "Build the live GDExtension and run the game and editor live tests",
    );
    // Runtime and editor are separate projects: each run writes only its own
    // `.godot/`, so the aggregate step can run them concurrently.
    test_godot_live_step.dependOn(live_tests.runtime);
    test_godot_live_step.dependOn(live_tests.editor);

    // Project test step: the project owns its dependencies. Template self-tests
    // are separate steps and are never forced into `test`.
    const test_step = b.step("test", "Run project tests");
    test_step.dependOn(test_godot_step);
    test_step.dependOn(test_bindings_step);

    const lib = b.addLibrary(.{
        .name = @tagName(build_zon.name) ++ "_example",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/entrypoint.zig"),
            .imports = &.{
                .{ .name = "godot", .module = godot },
                // Opt-in raw ABI layer for bindings-only entry points.
                // .{ .name = "bindings", .module = bindings },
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

    const scan = b.step("scan", "Generate the extension class namespace modules.");
    const runtime_classes_scan = class_files.scanAndGenerate(b, "src", .{
        .generated_module_path = "src/example.runtime.gen.zig",
        .ignores = &.{ "godot/**", "**/*.gen.zig", "*Editor*.zig", "*Plugin.zig" },
    });
    const editor_classes_scan = class_files.scanAndGenerate(b, "src", .{
        .generated_module_path = "src/example.editor.gen.zig",
        .patterns = &.{ "example/*Editor*.zig", "example/*Plugin.zig" },
        .ignores = &.{ "godot/**", "**/*.gen.zig" },
    });
    scan.dependOn(&runtime_classes_scan.step);
    scan.dependOn(&editor_classes_scan.step);
    // Example scaffold: remove this wiring with src/example/ and both generated
    // class namespace modules.
    // `zig build gen` writes generated sources; `test-godot` regenerates first.
    gen_step.dependOn(scan);

    const template_step = b.step("template", "Generate template based on the current structure.");
    const template_gen_options: template.Options = .{
        .name = template_name,
        .level = template_level,
        .outdir = template_outdir,
        // Minimal template omits this repository's example scaffold and
        // template self-tests. The generic template helper does not know
        // those project-specific paths.
        .extra_ignores = if (template_level == .minimal) &.{
            "src/example/",
            "src/godot/tests/",
            "src/godot/tests.zig",
        } else &.{},
        .optimize = optimize,
    };
    template_step.dependOn(template.gen(b, template_gen_options));
}

const std = @import("std");

const build_zon = @import("build.zig.zon");
const Translator = @import("translate_c").Translator;

const class_files = @import("build/class_files.zig");
const generator = @import("build/generator.zig");
const godot_build = @import("build/godot.zig");
const tests = @import("build/tests.zig");
const template = @import("build/template.zig");
