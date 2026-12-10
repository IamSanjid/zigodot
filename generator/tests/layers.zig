test "interface renderers read planned facts, never raw interface declarations" {
    const renderers = [_][]const u8{
        @embedFile("../bindgen/alias.zig"),
        @embedFile("../bindgen/function.zig"),
        @embedFile("../bindgen/handle.zig"),
        @embedFile("../bindgen/structure.zig"),
        @embedFile("../bindgen/interface.zig"),
        @embedFile("../bindgen/enum_emit.zig"),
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
        @embedFile("../bindgen/enum_emit.zig"),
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

const std = @import("std");
