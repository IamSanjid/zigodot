test "generator layer boundaries follow input/overlay/emit/cli/model/backends" {
    const leaf = [_][]const u8{
        @embedFile("../diagnostics.zig"),
        @embedFile("../artifact_set.zig"),
        @embedFile("../cache.zig"),
        @embedFile("../manifest.zig"),
        @embedFile("../staging.zig"),
        @embedFile("../faults.zig"),
    };
    const leaf_forbidden = [_][]const u8{
        "../input/", "../model/", "../overlay/", "../emit/", "../cli/", "../bindgen/", "../codegen/",
    };
    for (leaf) |source| {
        for (leaf_forbidden) |forbidden| {
            try std.testing.expect(std.mem.indexOf(u8, source, forbidden) == null);
        }
    }

    const input = [_][]const u8{
        @embedFile("../input/ExtensionApiJson.zig"),
        @embedFile("../input/InterfaceJson.zig"),
        @embedFile("../input/load.zig"),
    };
    const input_forbidden = [_][]const u8{
        "../model/", "../overlay/", "../emit/", "../cli/", "../bindgen/", "../codegen/",
    };
    for (input) |source| {
        for (input_forbidden) |forbidden| {
            try std.testing.expect(std.mem.indexOf(u8, source, forbidden) == null);
        }
    }

    const overlay = [_][]const u8{
        @embedFile("../overlay/custom.zig"),
        @embedFile("../overlay/templates.zig"),
    };
    const overlay_forbidden = [_][]const u8{
        "../emit/", "../cli/", "../bindgen/", "../codegen/",
    };
    for (overlay) |source| {
        for (overlay_forbidden) |forbidden| {
            try std.testing.expect(std.mem.indexOf(u8, source, forbidden) == null);
        }
    }

    const emit = [_][]const u8{
        @embedFile("../emit/aggregator.zig"),
        @embedFile("../emit/defaults.zig"),
        @embedFile("../emit/docs.zig"),
        @embedFile("../emit/guards.zig"),
        @embedFile("../emit/imports.zig"),
        @embedFile("../emit/name_cache.zig"),
        @embedFile("../emit/stream.zig"),
        @embedFile("../emit/text.zig"),
        @embedFile("../emit/class_module.zig"),
        @embedFile("../emit/virtual.zig"),
        @embedFile("../emit/property.zig"),
        @embedFile("../emit/dispatch.zig"),
        @embedFile("../emit/output.zig"),
        @embedFile("../emit/utility.zig"),
    };
    const emit_forbidden = [_][]const u8{
        "../input/", "../cli/", "../bindgen/", "../codegen/",
    };
    for (emit) |source| {
        for (emit_forbidden) |forbidden| {
            try std.testing.expect(std.mem.indexOf(u8, source, forbidden) == null);
        }
    }

    const model = [_][]const u8{
        @embedFile("../model/Api.zig"),
        @embedFile("../model/build_configuration.zig"),
        @embedFile("../model/api_version.zig"),
        @embedFile("../model/decl.zig"),
        @embedFile("../model/lowered.zig"),
        @embedFile("../model/builtin_catalog.zig"),
        @embedFile("../model/builtin_member.zig"),
        @embedFile("../model/names.zig"),
        @embedFile("../model/types/resolver.zig"),
        @embedFile("../model/types/pool.zig"),
        @embedFile("../model/defaults.zig"),
        @embedFile("../model/types/coverage.zig"),
        @embedFile("../model/verify/plan.zig"),
        @embedFile("../model/verify/exposure.zig"),
        @embedFile("../model/verify/schema.zig"),
        @embedFile("../model/plan.zig"),
        @embedFile("../model/verify/lowered.zig"),
        @embedFile("../model/builtin_names.zig"),
        @embedFile("../model/types/rules.zig"),
        @embedFile("../model/types/ref.zig"),
        @embedFile("../model/abi.zig"),
    };
    const model_forbidden = [_][]const u8{
        "../overlay/", "../emit/", "../cli/", "../bindgen/", "../codegen/",
    };
    for (model) |source| {
        for (model_forbidden) |forbidden| {
            try std.testing.expect(std.mem.indexOf(u8, source, forbidden) == null);
        }
    }
}

test "backends consume the semantic API facade, never the raw schema input" {
    const codegen = [_][]const u8{
        @embedFile("../codegen/artifacts.zig"),
        @embedFile("../codegen/builtin.zig"),
        @embedFile("../codegen/class.zig"),
        @embedFile("../codegen/custom.zig"),
        @embedFile("../codegen/dispatch.zig"),
        @embedFile("../codegen/function_metadata.zig"),
        @embedFile("../codegen/Options.zig"),
        @embedFile("../codegen/plan.zig"),
        @embedFile("../codegen/plan/imports.zig"),
        @embedFile("../codegen/plan/build.zig"),
        @embedFile("../codegen/plan/build/class.zig"),
        @embedFile("../codegen/plan/build/members.zig"),
        @embedFile("../codegen/plan/build/defaults.zig"),
        @embedFile("codegen_plan_build.zig"),
        @embedFile("../codegen/plan/verify.zig"),
        @embedFile("../codegen/plan/verify/facts.zig"),
        @embedFile("../codegen/plan/verify/schema.zig"),
        @embedFile("../codegen/plan/verify/class.zig"),
        @embedFile("../codegen/plan/verify/exposure.zig"),
        @embedFile("codegen_plan_verify.zig"),
        @embedFile("../codegen/overrides.zig"),
        @embedFile("../codegen/run.zig"),
        @embedFile("../codegen/templates.zig"),
        @embedFile("../codegen/type_mapping.zig"),
        @embedFile("../codegen/utility.zig"),
        @embedFile("../codegen/custom/builtins/array.zig"),
        @embedFile("../codegen/custom/builtins/callable.zig"),
        @embedFile("../codegen/custom/builtins/dictionary.zig"),
        @embedFile("../codegen/custom/builtins/node_path.zig"),
        @embedFile("../codegen/custom/builtins/string.zig"),
        @embedFile("../codegen/custom/builtins/string_name.zig"),
        @embedFile("../codegen/custom/classes/core/object.zig"),
    };
    for (codegen) |source| {
        try std.testing.expect(std.mem.indexOf(u8, source, "input/") == null);
    }

    const bindgen = [_][]const u8{
        @embedFile("../bindgen/abi_emit.zig"),
        @embedFile("../bindgen/alias.zig"),
        @embedFile("../bindgen/builtin.zig"),
        @embedFile("../bindgen/builtin_catalog.zig"),
        @embedFile("../bindgen/class.zig"),
        @embedFile("../bindgen/class_templates.zig"),
        @embedFile("../bindgen/common.zig"),
        @embedFile("../bindgen/custom.zig"),
        @embedFile("../bindgen/dispatch.zig"),
        @embedFile("../bindgen/emit.zig"),
        @embedFile("../bindgen/enum.zig"),
        @embedFile("../bindgen/enum_emit.zig"),
        @embedFile("../bindgen/enum_utils.zig"),
        @embedFile("../bindgen/function.zig"),
        @embedFile("../bindgen/global.zig"),
        @embedFile("../bindgen/handle.zig"),
        @embedFile("../bindgen/interface.zig"),
        @embedFile("../bindgen/interface_plan.zig"),
        @embedFile("../bindgen/native.zig"),
        @embedFile("../bindgen/Options.zig"),
        @embedFile("../bindgen/plan.zig"),
        @embedFile("../bindgen/plan/imports.zig"),
        @embedFile("../bindgen/plan/build.zig"),
        @embedFile("../bindgen/plan/build/class.zig"),
        @embedFile("../bindgen/plan/build/members.zig"),
        @embedFile("../bindgen/plan/build/defaults.zig"),
        @embedFile("bindgen_plan_build.zig"),
        @embedFile("../bindgen/plan/verify.zig"),
        @embedFile("../bindgen/plan/verify/facts.zig"),
        @embedFile("../bindgen/plan/verify/schema.zig"),
        @embedFile("../bindgen/plan/verify/class.zig"),
        @embedFile("../bindgen/plan/verify/exposure.zig"),
        @embedFile("bindgen_plan_verify.zig"),
        @embedFile("../bindgen/result_init.zig"),
        @embedFile("../bindgen/run.zig"),
        @embedFile("../bindgen/singleton.zig"),
        @embedFile("../bindgen/structure.zig"),
        @embedFile("../bindgen/templates.zig"),
        @embedFile("../bindgen/traits.zig"),
        @embedFile("../bindgen/type_spelling.zig"),
        @embedFile("../bindgen/utility.zig"),
        @embedFile("../bindgen/variant_support.zig"),
        @embedFile("../bindgen/custom/enums.zig"),
        @embedFile("../bindgen/custom/builtins/node_path.zig"),
        @embedFile("../bindgen/custom/builtins/string.zig"),
        @embedFile("../bindgen/custom/builtins/string_name.zig"),
        @embedFile("../bindgen/custom/builtins/variant.zig"),
        @embedFile("../bindgen/custom/classes/core/object.zig"),
    };
    for (bindgen) |source| {
        try std.testing.expect(std.mem.indexOf(u8, source, "input/ExtensionApiJson.zig") == null);
        try std.testing.expect(std.mem.indexOf(u8, source, "input/load.zig") == null);
    }
}

test "model layering keeps CLI options out of the schema and type helpers" {
    const schema = @embedFile("../input/ExtensionApiJson.zig");
    try std.testing.expect(std.mem.indexOf(u8, schema, "api_options.zig") == null);
    try std.testing.expect(std.mem.indexOf(u8, schema, "../cli/") == null);

    const helpers = [_][]const u8{
        @embedFile("../model/types/rules.zig"),
        @embedFile("../model/builtin_catalog.zig"),
    };
    for (helpers) |source| {
        try std.testing.expect(std.mem.indexOf(u8, source, "api_options.zig") == null);
        try std.testing.expect(std.mem.indexOf(u8, source, "build_configuration.zig") != null);
    }
}

test "structural verifiers are schema-free where claimed" {
    const lowered_allowed = [_][]const u8{
        "std",
        "../lowered.zig",
        "../types/semantic.zig",
        "../types/ref.zig",
        "plan.zig",
    };
    try expectOnlyImports(@embedFile("../model/verify/lowered.zig"), &lowered_allowed);

    const shared_allowed = [_][]const u8{
        "std",
        "builtin",
        "../../diagnostics.zig",
        "../abi.zig",
        "../names.zig",
        "../plan.zig",
        "../types/semantic.zig",
        "../types/pool.zig",
        "../types/ref.zig",
    };
    try expectOnlyImports(@embedFile("../model/verify/plan.zig"), &shared_allowed);
}

test "interface renderers read planned facts, never raw interface declarations" {
    const renderers = [_][]const u8{
        @embedFile("../bindgen/alias.zig"),
        @embedFile("../bindgen/function.zig"),
        @embedFile("../bindgen/handle.zig"),
        @embedFile("../bindgen/structure.zig"),
        @embedFile("../bindgen/interface.zig"),
        @embedFile("../bindgen/enum.zig"),
        @embedFile("../bindgen/common.zig"),
    };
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
    const renderers = [_][]const u8{
        @embedFile("../bindgen/class.zig"),
        @embedFile("../bindgen/builtin.zig"),
        @embedFile("../bindgen/global.zig"),
        @embedFile("../bindgen/native.zig"),
        @embedFile("../bindgen/singleton.zig"),
        @embedFile("../bindgen/utility.zig"),
        @embedFile("../bindgen/enum_emit.zig"),
        @embedFile("../bindgen/abi_emit.zig"),
        @embedFile("../bindgen/traits.zig"),
        @embedFile("../codegen/class.zig"),
        @embedFile("../codegen/builtin.zig"),
        @embedFile("../codegen/artifacts.zig"),
        @embedFile("../codegen/utility.zig"),
    };
    const forbidden = [_][]const u8{
        "ExtensionApiJson",
        "InterfaceJson",
        "TypeResolver",
        "type_resolver.zig",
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
    const renderers = [_][]const u8{
        @embedFile("../bindgen/alias.zig"),
        @embedFile("../bindgen/function.zig"),
        @embedFile("../bindgen/handle.zig"),
        @embedFile("../bindgen/structure.zig"),
        @embedFile("../bindgen/interface.zig"),
        @embedFile("../bindgen/enum.zig"),
        @embedFile("../bindgen/common.zig"),
    };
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
    const renderers = [_][]const u8{
        @embedFile("../bindgen/class.zig"),
        @embedFile("../bindgen/builtin.zig"),
        @embedFile("../bindgen/global.zig"),
        @embedFile("../bindgen/native.zig"),
        @embedFile("../bindgen/singleton.zig"),
        @embedFile("../bindgen/utility.zig"),
        @embedFile("../bindgen/enum_emit.zig"),
        @embedFile("../bindgen/abi_emit.zig"),
        @embedFile("../bindgen/traits.zig"),
        @embedFile("../codegen/class.zig"),
        @embedFile("../codegen/builtin.zig"),
        @embedFile("../codegen/artifacts.zig"),
        @embedFile("../codegen/utility.zig"),
        @embedFile("../codegen/overrides.zig"),
    };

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
    const sources = [_][]const u8{
        @embedFile("../bindgen/builtin.zig"),
        @embedFile("../bindgen/class.zig"),
        @embedFile("../bindgen/emit.zig"),
        @embedFile("../bindgen/global.zig"),
        @embedFile("../bindgen/native.zig"),
        @embedFile("../bindgen/output.zig"),
        @embedFile("../bindgen/singleton.zig"),
        @embedFile("../bindgen/traits.zig"),
        @embedFile("../bindgen/utility.zig"),
        @embedFile("../bindgen/plan.zig"),
        @embedFile("../bindgen/plan/imports.zig"),
        @embedFile("../bindgen/plan/build.zig"),
        @embedFile("../bindgen/plan/build/class.zig"),
        @embedFile("../bindgen/plan/build/members.zig"),
        @embedFile("../bindgen/plan/build/defaults.zig"),
        @embedFile("../bindgen/plan/verify.zig"),
        @embedFile("../bindgen/plan/verify/facts.zig"),
        @embedFile("../bindgen/plan/verify/schema.zig"),
        @embedFile("../bindgen/plan/verify/class.zig"),
        @embedFile("../bindgen/plan/verify/exposure.zig"),
        @embedFile("../codegen/artifacts.zig"),
        @embedFile("../codegen/builtin.zig"),
        @embedFile("../codegen/class.zig"),
        @embedFile("../codegen/output.zig"),
        @embedFile("../codegen/utility.zig"),
        @embedFile("../codegen/plan.zig"),
        @embedFile("../codegen/plan/imports.zig"),
        @embedFile("../codegen/plan/build.zig"),
        @embedFile("../codegen/plan/build/class.zig"),
        @embedFile("../codegen/plan/build/members.zig"),
        @embedFile("../codegen/plan/build/defaults.zig"),
        @embedFile("../codegen/plan/verify.zig"),
        @embedFile("../codegen/plan/verify/facts.zig"),
        @embedFile("../codegen/plan/verify/schema.zig"),
        @embedFile("../codegen/plan/verify/class.zig"),
        @embedFile("../codegen/plan/verify/exposure.zig"),
        @embedFile("../model/types/resolver.zig"),
    };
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
    const class_renderers = [_][]const u8{
        @embedFile("../bindgen/class.zig"),
        @embedFile("../codegen/class.zig"),
    };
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

fn expectOnlyImports(source: []const u8, allowed: []const []const u8) !void {
    var rest = source;
    var found: usize = 0;
    while (std.mem.indexOf(u8, rest, "@import(\"")) |start| {
        const after = rest[start + "@import(\"".len ..];
        const end = std.mem.indexOfScalar(u8, after, '"') orelse return error.MalformedImport;
        const module = after[0..end];
        var accepted = false;
        for (allowed) |candidate| {
            if (std.mem.eql(u8, module, candidate)) {
                accepted = true;
                break;
            }
        }
        if (!accepted) {
            std.debug.print("structural verifier imports a non-structural module: {s}\n", .{module});
            return error.UnexpectedImport;
        }
        found += 1;
        rest = after[end..];
    }
    try std.testing.expect(found != 0);
}

const std = @import("std");
