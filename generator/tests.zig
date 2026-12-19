test {
    _ = @import("diagnostics.zig");
    _ = @import("artifact_set.zig");
    _ = @import("benchmark.zig");
    _ = @import("cache.zig");
    _ = @import("manifest.zig");
    _ = @import("staging.zig");
    _ = @import("faults.zig");

    _ = @import("input.zig");
    _ = @import("input/ExtensionApiJson.zig");
    _ = @import("input/InterfaceJson.zig");
    _ = @import("input/load.zig");

    _ = @import("emit.zig");
    _ = @import("emit/aggregator.zig");
    _ = @import("emit/defaults.zig");
    _ = @import("emit/docs.zig");
    _ = @import("emit/imports.zig");
    _ = @import("emit/stream.zig");
    _ = @import("emit/text.zig");
    _ = @import("emit/dispatch.zig");
    _ = @import("emit/output.zig");
    _ = @import("emit/utility.zig");
    _ = @import("emit/vararg.zig");

    _ = @import("overlay.zig");
    _ = @import("overlay/custom.zig");
    _ = @import("overlay/templates.zig");

    _ = @import("cli.zig");
    _ = @import("cli/api_options.zig");
    _ = @import("cli/cli.zig");
    _ = @import("cli/load.zig");

    _ = @import("model.zig");
    _ = @import("model/types.zig");
    _ = @import("model/verify.zig");

    _ = @import("model/Api.zig");
    _ = @import("model/build_configuration.zig");
    _ = @import("model/api_version.zig");
    _ = @import("model/abi.zig");
    _ = @import("model/class_path.zig");
    _ = @import("model/c_type.zig");
    _ = @import("model/decl.zig");
    _ = @import("model/defaults.zig");
    _ = @import("model/interface_types.zig");
    _ = @import("model/lowered.zig");
    _ = @import("model/lowering.zig");
    _ = @import("model/names.zig");
    _ = @import("model/primitive.zig");
    _ = @import("model/types/rules.zig");
    _ = @import("model/types/ref.zig");
    _ = @import("model/types/semantic.zig");
    _ = @import("model/builtin_catalog.zig");
    _ = @import("model/types/resolver.zig");
    _ = @import("model/types/pool.zig");
    _ = @import("model/types/project.zig");
    _ = @import("model/types/coverage.zig");
    _ = @import("model/verify/common.zig");
    _ = @import("model/verify/plan.zig");
    _ = @import("model/verify/exposure.zig");
    _ = @import("model/verify/lowered.zig");
    _ = @import("model/verify/class.zig");

    _ = @import("bindgen.zig");
    _ = @import("bindgen/enum_utils.zig");
    _ = @import("bindgen/abi_emit.zig");
    _ = @import("bindgen/Options.zig");
    _ = @import("bindgen/common.zig");
    _ = @import("bindgen/type_spelling.zig");
    _ = @import("bindgen/custom.zig");
    _ = @import("bindgen/enum_emit.zig");
    _ = @import("bindgen/class_templates.zig");
    _ = @import("bindgen/handle.zig");
    _ = @import("bindgen/alias.zig");
    _ = @import("bindgen/structure.zig");
    _ = @import("bindgen/function.zig");
    _ = @import("bindgen/interface.zig");
    _ = @import("bindgen/interface_plan.zig");
    _ = @import("bindgen/builtin.zig");
    _ = @import("bindgen/global.zig");
    _ = @import("bindgen/class.zig");
    _ = @import("bindgen/singleton.zig");
    _ = @import("bindgen/native.zig");
    _ = @import("bindgen/plan.zig");
    _ = @import("bindgen/plan/result_init.zig");
    _ = @import("bindgen/plan/imports.zig");
    _ = @import("bindgen/plan/build.zig");
    _ = @import("bindgen/plan/build/class.zig");
    _ = @import("bindgen/plan/build/members.zig");
    _ = @import("bindgen/plan/build/defaults.zig");
    _ = @import("bindgen/plan/verify.zig");
    _ = @import("bindgen/plan/verify/facts.zig");
    _ = @import("bindgen/dispatch.zig");
    _ = @import("bindgen/output.zig");
    _ = @import("bindgen/result_init_emit.zig");
    _ = @import("bindgen/utility.zig");
    _ = @import("bindgen/variant_support.zig");
    _ = @import("bindgen/builtin_catalog.zig");
    _ = @import("bindgen/traits.zig");
    _ = @import("bindgen/validate.zig");

    _ = @import("codegen.zig");
    _ = @import("codegen/Options.zig");
    _ = @import("codegen/type_mapping.zig");
    _ = @import("codegen/custom.zig");
    _ = @import("codegen/templates.zig");
    _ = @import("codegen/overrides.zig");
    _ = @import("codegen/class.zig");
    _ = @import("codegen/plan.zig");
    _ = @import("codegen/plan/imports.zig");
    _ = @import("codegen/plan/build.zig");
    _ = @import("codegen/plan/build/class.zig");
    _ = @import("codegen/plan/build/members.zig");
    _ = @import("codegen/plan/build/defaults.zig");
    _ = @import("codegen/plan/verify.zig");
    _ = @import("codegen/plan/verify/facts.zig");
    _ = @import("codegen/dispatch.zig");
    _ = @import("codegen/builtin.zig");
    _ = @import("codegen/artifacts.zig");
    _ = @import("codegen/utility.zig");
    _ = @import("codegen/output.zig");
    _ = @import("codegen/validate.zig");

    _ = @import("tests/artifacts.zig");
    _ = @import("tests/bindgen_plan_build.zig");
    _ = @import("tests/bindgen_plan_verify.zig");
    _ = @import("tests/bindgen_validate.zig");
    _ = @import("tests/codegen_plan_build.zig");
    _ = @import("tests/codegen_plan_verify.zig");
    _ = @import("tests/layers.zig");
    _ = @import("tests/api_facade.zig");
    _ = @import("tests/version_policy.zig");
    _ = @import("tests/shared_naming.zig");
    _ = @import("tests/lowered_cross_backend.zig");
    _ = @import("tests/inherited_reference_lines.zig");
    _ = @import("tests/inherited_property_payload.zig");
}

test "test root registers every test file and inline-test module" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    const root_source = try Io.Dir.cwd().readFileAlloc(
        io,
        "generator/tests.zig",
        arena,
        .unlimited,
    );
    var registered: std.ArrayList([]const u8) = .empty;
    var root_lines = std.mem.splitScalar(u8, root_source, '\n');
    while (root_lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, " \t\r");
        if (!std.mem.startsWith(u8, trimmed, import_prefix)) continue;
        const rest = trimmed[import_prefix.len..];
        const end = std.mem.indexOfScalar(u8, rest, '"') orelse continue;
        const path = rest[0..end];
        if (std.mem.endsWith(u8, path, ".zig")) try registered.append(arena, path);
    }

    var dir = try Io.Dir.cwd().openDir(io, "generator", .{ .iterate = true });
    defer dir.close(io);
    var walker = try dir.walk(arena);
    defer walker.deinit(io);
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.path, ".zig")) continue;
        const relative = try arena.dupe(u8, entry.path);
        for (relative) |*byte| {
            if (byte.* == std.fs.path.sep) byte.* = '/';
        }
        if (std.mem.eql(u8, relative, "tests.zig")) continue;
        // Built as its own filtered test root by `build/generator.zig`.
        if (std.mem.eql(u8, relative, "checks.zig")) continue;
        if (isCommittedData(relative)) continue;

        const required = if (std.mem.startsWith(u8, relative, "tests/"))
            isDirectTestFile(relative)
        else
            sourceHasTest(try Io.Dir.cwd().readFileAlloc(
                io,
                try std.fmt.allocPrint(arena, "generator/{s}", .{relative}),
                arena,
                .unlimited,
            ));
        if (!required) continue;
        if (!containsPath(registered.items, relative)) {
            std.debug.print("generator/tests.zig does not register generator/{s}\n", .{relative});
            return error.UnregisteredGeneratorTestSource;
        }
    }
}

fn sourceHasTest(source: []const u8) bool {
    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |line| {
        const trimmed = std.mem.trimStart(u8, line, " \t\r");
        if (std.mem.startsWith(u8, trimmed, "test ") or
            std.mem.startsWith(u8, trimmed, "test{")) return true;
    }
    return false;
}

fn isCommittedData(relative: []const u8) bool {
    return std.mem.startsWith(u8, relative, "bindgen/custom/") or
        std.mem.startsWith(u8, relative, "codegen/custom/");
}

fn isDirectTestFile(relative: []const u8) bool {
    return std.mem.indexOfScalarPos(u8, relative, "tests/".len, '/') == null;
}

fn containsPath(paths: []const []const u8, path: []const u8) bool {
    for (paths) |candidate| {
        if (std.mem.eql(u8, candidate, path)) return true;
    }
    return false;
}

const import_prefix = "_ = @import(\"";

const std = @import("std");
const Io = std.Io;
