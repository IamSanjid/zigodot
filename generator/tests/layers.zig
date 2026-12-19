test "interface renderers read planned facts, never raw interface declarations" {
    const renderers = comptime embeddedSources(&interface_renderer_paths);
    const forbidden = [_][]const u8{ "InterfaceJson", "input/", "interface_types" };
    for (renderers) |source| {
        for (forbidden) |needle| {
            if (std.mem.indexOf(u8, source, needle) != null) {
                std.debug.print("interface renderer names raw interface input: {s}\n", .{needle});
                return error.RawInterfaceInputInRenderer;
            }
        }
        if (hasRawDeclField(source)) return error.RawInterfaceInputInRenderer;
    }
}

test "extension renderers are pure over verified plans" {
    const renderers = comptime embeddedSources(&extension_renderer_paths);
    const forbidden = [_][]const u8{
        "ExtensionApiJson",
        "InterfaceJson",
        "TypeResolver",
        "model/types/resolver.zig",
        "model/decl.zig",
    };
    for (renderers) |source| {
        const production = beforeFirstTest(source);
        for (forbidden) |needle| {
            if (std.mem.indexOf(u8, production, needle) != null) {
                std.debug.print("extension renderer names plan input: {s}\n", .{needle});
                return error.PlanInputInRenderer;
            }
        }
        if (hasRawDeclField(production)) return error.PlanInputInRenderer;
    }
}

test "renderers cannot fail on content after output starts" {
    const renderers = comptime embeddedSources(&interface_renderer_paths);
    const moved_errors = [_][]const u8{
        "EmptyTypeName",
        "InvalidTypeName",
        "NegativeEnumValue",
        "NegativeBitfieldValue",
    };
    for (renderers) |source| {
        for (moved_errors) |name| {
            if (std.mem.indexOf(u8, source, name) != null) {
                std.debug.print("renderer still returns planned-content error: {s}\n", .{name});
                return error.ContentFailureInRenderer;
            }
        }
    }
}

test "renderer production code returns no content errors" {
    const renderers = comptime embeddedSources(&extension_renderer_paths);

    const allowed = [_][]const u8{ "OutOfMemory", "NameTooLong", "NoSpaceLeft", "IdentifierTooLong" };
    for (renderers) |source| {
        const production = beforeFirstTest(source);
        var rest = production;
        while (std.mem.indexOf(u8, rest, "return error.")) |start| {
            const after = rest[start + "return error.".len ..];
            var end: usize = 0;
            while (end < after.len and isIdentChar(after[end])) end += 1;
            const name = after[0..end];
            var accepted = false;
            for (allowed) |candidate| {
                if (std.mem.eql(u8, name, candidate)) {
                    accepted = true;
                    break;
                }
            }
            if (!accepted) {
                std.debug.print("renderer production code returns content error: {s}\n", .{name});
                return error.ContentFailureInRenderer;
            }
            rest = after[end..];
        }
    }
}

test "production planners and renderers carry no unchecked capacity arrays" {
    const sources = comptime embeddedSources(&capacity_source_paths);
    const banned = [_][]const u8{
        "[4096]AggregatorEntry",
        "[256]AggregatorEntry",
        "[16][]const u8",
        "[32][]const u8",
        "[512][]const u8",
        "[2048][]const u8",
        "[4096][]const u8",
        "[512]bool",
        "[4096]bool",
        "[2048]VirtualName",
        "[512]VirtualName",
        "[4096]u8",
        "writerStreaming",
    };
    for (sources) |source| {
        const production = beforeFirstTest(source);
        for (banned) |pattern| {
            if (std.mem.indexOf(u8, production, pattern) != null) {
                std.debug.print("production capacity array remains in a planner/renderer: {s}\n", .{pattern});
                return error.UncheckedCapacityArray;
            }
        }
    }
}

test "class aggregators and optional-string writing are shared, not duplicated" {
    const class_renderers = comptime embeddedSources(&class_renderer_paths);
    const forbidden = [_][]const u8{
        "AggregatorEntry",
        "fn writeOptionalString",
        "fn lessThan",
        "std.mem.sort",
    };
    for (class_renderers) |source| {
        const production = beforeFirstTest(source);
        for (forbidden) |needle| {
            if (std.mem.indexOf(u8, production, needle) != null) {
                std.debug.print("class renderer still duplicates shared emitter helper: {s}\n", .{needle});
                return error.DuplicatedEmitterHelper;
            }
        }
    }
}

test "layer source scans cover every backend production module" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    for ([_][]const u8{ "bindgen", "codegen" }) |sub_dir| {
        const dir_path = try std.fmt.allocPrint(arena, "generator/{s}", .{sub_dir});
        var dir = try Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true });
        defer dir.close(io);
        var walker = try dir.walk(arena);
        defer walker.deinit(io);
        while (try walker.next(io)) |entry| {
            if (entry.kind != .file or !std.mem.endsWith(u8, entry.path, ".zig")) continue;
            const relative = try arena.dupe(u8, entry.path);
            for (relative) |*byte| {
                if (byte.* == std.fs.path.sep) byte.* = '/';
            }
            if (std.mem.startsWith(u8, relative, "custom/") or
                std.mem.indexOf(u8, relative, "/custom/") != null) continue;
            const path = try std.fmt.allocPrint(arena, "{s}/{s}", .{ sub_dir, relative });
            if (isScannedSource(path)) continue;
            std.debug.print("layer source scans omit generator/{s}\n", .{path});
            return error.UncoveredBackendSource;
        }
    }
}

const interface_renderer_paths = [_][]const u8{
    "../bindgen/alias.zig",
    "../bindgen/function.zig",
    "../bindgen/handle.zig",
    "../bindgen/structure.zig",
    "../bindgen/interface.zig",
    "../bindgen/enum_emit.zig",
    "../bindgen/common.zig",
};

const extension_renderer_paths = [_][]const u8{
    "../bindgen/class.zig",
    "../bindgen/builtin.zig",
    "../bindgen/global.zig",
    "../bindgen/native.zig",
    "../bindgen/singleton.zig",
    "../bindgen/utility.zig",
    "../bindgen/enum_emit.zig",
    "../bindgen/abi_emit.zig",
    "../bindgen/traits.zig",
    "../codegen/class.zig",
    "../codegen/builtin.zig",
    "../codegen/artifacts.zig",
    "../codegen/utility.zig",
    "../codegen/overrides.zig",
};

const class_renderer_paths = [_][]const u8{
    "../bindgen/class.zig",
    "../codegen/class.zig",
};

const capacity_source_paths = [_][]const u8{
    "../bindgen/Options.zig",
    "../bindgen/abi_emit.zig",
    "../bindgen/alias.zig",
    "../bindgen/builtin.zig",
    "../bindgen/builtin_catalog.zig",
    "../bindgen/class.zig",
    "../bindgen/class_templates.zig",
    "../bindgen/common.zig",
    "../bindgen/custom.zig",
    "../bindgen/default_emit.zig",
    "../bindgen/dispatch.zig",
    "../bindgen/emit.zig",
    "../bindgen/enum_emit.zig",
    "../bindgen/enum_utils.zig",
    "../bindgen/function.zig",
    "../bindgen/global.zig",
    "../bindgen/handle.zig",
    "../bindgen/interface.zig",
    "../bindgen/interface_plan.zig",
    "../bindgen/native.zig",
    "../bindgen/output.zig",
    "../bindgen/plan.zig",
    "../bindgen/plan/build.zig",
    "../bindgen/plan/build/class.zig",
    "../bindgen/plan/build/defaults.zig",
    "../bindgen/plan/build/members.zig",
    "../bindgen/plan/imports.zig",
    "../bindgen/plan/result_init.zig",
    "../bindgen/plan/verify.zig",
    "../bindgen/plan/verify/facts.zig",
    "../bindgen/result_init_emit.zig",
    "../bindgen/run.zig",
    "../bindgen/singleton.zig",
    "../bindgen/structure.zig",
    "../bindgen/templates.zig",
    "../bindgen/traits.zig",
    "../bindgen/type_spelling.zig",
    "../bindgen/utility.zig",
    "../bindgen/validate.zig",
    "../bindgen/variant_support.zig",
    "../codegen/Options.zig",
    "../codegen/artifacts.zig",
    "../codegen/builtin.zig",
    "../codegen/class.zig",
    "../codegen/custom.zig",
    "../codegen/dispatch.zig",
    "../codegen/emit.zig",
    "../codegen/function_metadata.zig",
    "../codegen/output.zig",
    "../codegen/overrides.zig",
    "../codegen/plan.zig",
    "../codegen/plan/build.zig",
    "../codegen/plan/build/class.zig",
    "../codegen/plan/build/defaults.zig",
    "../codegen/plan/build/members.zig",
    "../codegen/plan/imports.zig",
    "../codegen/plan/verify.zig",
    "../codegen/plan/verify/facts.zig",
    "../codegen/run.zig",
    "../codegen/templates.zig",
    "../codegen/type_mapping.zig",
    "../codegen/utility.zig",
    "../codegen/validate.zig",
    "../model/types/resolver.zig",
};

fn embeddedSources(comptime paths: []const []const u8) [paths.len][]const u8 {
    var sources: [paths.len][]const u8 = undefined;
    inline for (paths, 0..) |path, index| {
        sources[index] = @embedFile(path);
    }
    return sources;
}

fn isScannedSource(path: []const u8) bool {
    inline for (.{
        &interface_renderer_paths,
        &extension_renderer_paths,
        &class_renderer_paths,
        &capacity_source_paths,
    }) |paths| {
        for (paths) |listed| {
            if (std.mem.eql(u8, listed[embed_prefix.len..], path)) return true;
        }
    }
    return false;
}

fn beforeFirstTest(source: []const u8) []const u8 {
    var index: usize = 0;
    while (index < source.len) {
        const end = std.mem.indexOfScalarPos(u8, source, index, '\n') orelse source.len;
        if (std.mem.startsWith(u8, source[index..end], "test ")) return source[0..index];
        index = if (end < source.len) end + 1 else source.len;
    }
    return source;
}

fn hasRawDeclField(source: []const u8) bool {
    var rest = source;
    while (std.mem.indexOf(u8, rest, ".decl")) |start| {
        const after = rest[start + ".decl".len ..];
        if (after.len == 0 or !isIdentChar(after[0])) return true;
        rest = after;
    }
    return false;
}

fn isIdentChar(char: u8) bool {
    return switch (char) {
        'a'...'z', 'A'...'Z', '0'...'9', '_' => true,
        else => false,
    };
}

const embed_prefix = "../";

const std = @import("std");
const Io = std.Io;
