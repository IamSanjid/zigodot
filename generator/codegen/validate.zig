pub fn validate(
    arena: Allocator,
    io: Io,
    planned: *const plan.Plan,
    templates: *const template_mod.Set,
    custom_root: []const u8,
    cache: ?*custom_code.Cache,
) !void {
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
        if (names.containsName(emitted.items, template.method)) {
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
    for (sections.methods) |section| {
        if (names.containsName(emitted.items, section.name)) {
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
        if (names.containsName(emitted.items[0..method_count], section.name)) continue;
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
        if (names.containsName(emitted.items, template.method)) {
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
        if (names.containsName(emitted.items, section.name)) {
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
            if (names.containsName(emitted.items, section.name)) {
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
            if (names.containsName(emitted.items, section.name)) continue;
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

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const diagnostics = @import("../diagnostics.zig");
const class_path = @import("../model/class_path.zig");
const names = @import("../model/names.zig");
const custom_code = @import("custom.zig");
const plan = @import("../model/plan.zig");
const template_mod = @import("templates.zig");
