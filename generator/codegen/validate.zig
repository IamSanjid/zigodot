pub fn validate(
    arena: Allocator,
    io: Io,
    planned: *const plan.Plan,
    templates: *const template_mod.Set,
    custom_root: []const u8,
    cache: ?*custom_code.Cache,
) !void {
    try validatePackedArrayBuiltins(planned.builtins);
    for (planned.builtins) |*builtin| try validateBuiltin(arena, io, builtin, templates, custom_root, cache);
    for (planned.classes) |*class| try validateClass(arena, io, class, templates, custom_root, cache);
    try validateUtility(arena, io, planned, custom_root, cache);
}

fn readCustomSections(
    arena: Allocator,
    io: Io,
    custom_root: []const u8,
    relative_path: []const u8,
    cache: ?*custom_code.Cache,
) !custom_code.Sections {
    const sections = (try custom_code.read(arena, io, custom_root, relative_path, cache)) orelse return .{};
    if (sections.extensions.len != 0) return error.UnsupportedCustomPlacement;
    return sections;
}

fn validateBuiltin(
    arena: Allocator,
    io: Io,
    builtin: *const plan.Builtin,
    templates: *const template_mod.Set,
    custom_root: []const u8,
    cache: ?*custom_code.Cache,
) !void {
    const custom_relative = try class_path.customBuiltinPath(arena, builtin.file_name);
    const sections = readCustomSections(arena, io, custom_root, custom_relative, cache) catch |err| return err;

    var emitted: std.ArrayList([]const u8) = .empty;
    for (builtin.methods) |method| try emitted.append(arena, try names.camel(arena, method.name));

    const method_count = emitted.items.len;

    const active = try templates.*.filtered(arena, .builtin, builtin.name, &.{});
    for (active.list(.builtin)) |template| {
        if (template.kind != .artifact) continue;
        if (imports_mod.contains(emitted.items, template.method)) {
            diagnostics.reportWith(
                .duplicate_template_method,
                .{ .input = .extension_api_json, .declaration = .{ .kind = .builtin, .name = builtin.name }, .spelling = template.method },
                .err,
                "Duplicate template builtin method `{s}` in {s}",
                .{ template.method, builtin.name },
            );
            return error.DuplicateTemplateMethod;
        }
        try emitted.append(arena, template.method);
    }
    if (plan.packedArraySpec(builtin.name) != null) {
        for (plan.packed_array_accessors) |accessor| {
            if (imports_mod.contains(emitted.items, accessor)) {
                diagnostics.reportWith(
                    .duplicate_packed_accessor,
                    .{ .input = .extension_api_json, .declaration = .{ .kind = .builtin, .name = builtin.name }, .spelling = accessor },
                    .err,
                    "Duplicate packed array accessor `{s}` in {s}",
                    .{ accessor, builtin.name },
                );
                return error.DuplicatePackedArrayAccessor;
            }
        }
        for (plan.packed_array_accessors) |accessor| try emitted.append(arena, accessor);
    }

    for (sections.methods) |section| {
        if (imports_mod.contains(emitted.items, section.name)) {
            diagnostics.reportWith(
                .duplicate_custom_method,
                .{ .input = .extension_api_json, .declaration = .{ .kind = .builtin, .name = builtin.name }, .spelling = section.name },
                .err,
                "Duplicate custom builtin method `{s}` in {s}",
                .{ section.name, builtin.name },
            );
            return error.DuplicateCustomMethod;
        }
    }
    for (sections.replacements) |section| {
        if (imports_mod.contains(emitted.items[0..method_count], section.name)) continue;
        diagnostics.reportWith(
            .unknown_custom_replacement,
            .{ .input = .extension_api_json, .declaration = .{ .kind = .builtin, .name = builtin.name }, .spelling = section.name },
            .err,
            "Unknown custom builtin replacement `{s}` in {s}",
            .{ section.name, builtin.name },
        );
        return error.UnknownCustomReplace;
    }
}

fn validateClass(
    arena: Allocator,
    io: Io,
    class: *const plan.Class,
    templates: *const template_mod.Set,
    custom_root: []const u8,
    cache: ?*custom_code.Cache,
) !void {
    const sections = readCustomSections(arena, io, custom_root, class.custom_path, cache) catch |err| return err;

    for (sections.replacements) |section| {
        if (classReplacementUsed(class, section.name)) continue;
        diagnostics.reportWith(
            .unknown_custom_replacement,
            .{ .input = .extension_api_json, .declaration = .{ .kind = .class, .name = class.name }, .spelling = section.name },
            .err,
            "Unknown custom class replacement `{s}` in {s}",
            .{ section.name, class.name },
        );
        return error.UnknownCustomReplace;
    }

    var emitted: std.ArrayList([]const u8) = .empty;
    for (class.methods) |method| try emitted.append(arena, method.zig_name);

    const active = try templates.*.filtered(arena, .class, class.name, class.template_ancestry);
    for (active.list(.class)) |template| {
        if (template.kind != .artifact) continue;
        if (imports_mod.contains(emitted.items, template.method)) {
            diagnostics.reportWith(
                .duplicate_template_method,
                .{ .input = .extension_api_json, .declaration = .{ .kind = .class, .name = class.name }, .spelling = template.method },
                .err,
                "Duplicate template class method `{s}` in {s}",
                .{ template.method, class.name },
            );
            return error.DuplicateTemplateMethod;
        }
        try emitted.append(arena, template.method);
    }

    for (sections.methods) |section| {
        if (imports_mod.contains(emitted.items, section.name)) {
            diagnostics.reportWith(
                .duplicate_custom_method,
                .{ .input = .extension_api_json, .declaration = .{ .kind = .class, .name = class.name }, .spelling = section.name },
                .err,
                "Duplicate custom class method `{s}` in {s}",
                .{ section.name, class.name },
            );
            return error.DuplicateCustomMethod;
        }
    }
}

fn classReplacementUsed(class: *const plan.Class, name: []const u8) bool {
    for (class.methods) |method| {
        if (std.mem.eql(u8, method.zig_name, name)) return true;
    }
    return false;
}

fn validateUtility(
    arena: Allocator,
    io: Io,
    planned: *const plan.Plan,
    custom_root: []const u8,
    cache: ?*custom_code.Cache,
) !void {
    var categories: std.ArrayList(plan.UtilityCategory) = .empty;
    for (planned.utility_functions) |function| {
        var seen = false;
        for (categories.items) |category| {
            if (std.mem.eql(u8, category.name, function.category)) {
                seen = true;
                break;
            }
        }
        if (seen) continue;
        try categories.append(arena, .{ .name = function.category, .file_name = function.category_file });
    }

    for (categories.items) |category| {
        const relative_path = try class_path.utilityFile(arena, category.file_name);
        const sections = readCustomSections(arena, io, custom_root, relative_path, cache) catch |err| return err;

        var emitted: std.ArrayList([]const u8) = .empty;
        for (planned.utility_functions) |function| {
            if (!std.mem.eql(u8, function.category, category.name)) continue;
            try emitted.append(arena, try names.camel(arena, function.name));
        }

        for (sections.methods) |section| {
            if (imports_mod.contains(emitted.items, section.name)) {
                diagnostics.reportWith(
                    .duplicate_custom_method,
                    .{ .input = .extension_api_json, .declaration = .{ .kind = .utility_function, .name = relative_path }, .spelling = section.name },
                    .err,
                    "Duplicate custom utility method `{s}` in {s}",
                    .{ section.name, relative_path },
                );
                return error.DuplicateCustomMethod;
            }
        }
        for (sections.replacements) |section| {
            if (imports_mod.contains(emitted.items, section.name)) continue;
            diagnostics.reportWith(
                .unknown_custom_replacement,
                .{ .input = .extension_api_json, .declaration = .{ .kind = .utility_function, .name = relative_path }, .spelling = section.name },
                .err,
                "Unknown custom utility replacement `{s}` in {s}",
                .{ section.name, relative_path },
            );
            return error.UnknownCustomReplace;
        }
    }
}

fn validatePackedArrayBuiltins(builtins: []const plan.Builtin) !void {
    if (unknownPackedArrayBuiltin(builtins)) |name| {
        diagnostics.reportWith(
            .unsupported_packed_array,
            .of(.builtin, name),
            .err,
            "Builtin `{s}` is a packed array with no entry in the codegen table; add its element type to `packed_array_specs`.",
            .{name},
        );
        return error.UnknownPackedArrayBuiltin;
    }
    for (plan.packed_array_specs) |spec| {
        if (findBuiltin(builtins, spec.name) == null) {
            diagnostics.warn(
                .api_builtin_missing,
                .of(.builtin, spec.name),
                "Packed array builtin `{s}` from the codegen table is absent from the API; its accessors are not generated.",
                .{spec.name},
            );
        }
    }
}

fn unknownPackedArrayBuiltin(builtins: []const plan.Builtin) ?[]const u8 {
    for (builtins) |builtin| {
        const name = builtin.name;
        if (!isPackedArrayName(name)) continue;
        if (plan.packedArraySpec(name) == null) return name;
    }
    return null;
}

fn isPackedArrayName(name: []const u8) bool {
    return std.mem.startsWith(u8, name, "Packed") and std.mem.endsWith(u8, name, "Array");
}

fn findBuiltin(builtins: []const plan.Builtin, name: []const u8) ?plan.Builtin {
    for (builtins) |builtin| {
        if (std.mem.eql(u8, builtin.name, name)) return builtin;
    }
    return null;
}

test "packed array table covers the known builtins exactly once" {
    try std.testing.expectEqual(@as(usize, 10), plan.packed_array_specs.len);
    for (plan.packed_array_specs, 0..) |spec, index| {
        try std.testing.expect(isPackedArrayName(spec.name));
        try std.testing.expect(spec.element.len != 0);
        for (plan.packed_array_specs[0..index]) |other| {
            try std.testing.expect(!std.mem.eql(u8, spec.name, other.name));
        }
    }
}

test "packed array validation detects unknown builtins" {
    const known_builtins = [_]plan.Builtin{
        testBuiltin("PackedByteArray"),
        testBuiltin("PackedInt32Array"),
        testBuiltin("PackedInt64Array"),
        testBuiltin("PackedFloat32Array"),
        testBuiltin("PackedFloat64Array"),
        testBuiltin("PackedStringArray"),
        testBuiltin("PackedVector2Array"),
        testBuiltin("PackedVector3Array"),
        testBuiltin("PackedVector4Array"),
        testBuiltin("PackedColorArray"),
        testBuiltin("Vector2"),
    };
    try validatePackedArrayBuiltins(&known_builtins);

    const unknown = [_]plan.Builtin{
        testBuiltin("PackedByteArray"),
        testBuiltin("PackedWidgetArray"),
    };
    try std.testing.expectEqualStrings("PackedWidgetArray", unknownPackedArrayBuiltin(&unknown).?);
}

fn testBuiltin(name: []const u8) plan.Builtin {
    return .{
        .name = name,
        .size = null,
        .top_level = false,
        .self_type = name,
    };
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const diagnostics = @import("../diagnostics.zig");
const imports_mod = @import("../emit/imports.zig");
const class_path = @import("../model/class_path.zig");
const names = @import("../model/names.zig");
const custom_code = @import("custom.zig");
const plan = @import("plan.zig");
const template_mod = @import("templates.zig");
