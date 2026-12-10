pub fn validate(
    arena: Allocator,
    io: Io,
    planned: *const plan.Plan,
    templates: *const template_mod.Set,
    options: Options,
) !void {
    try validateBuiltinTraits(planned);
    for (planned.builtins) |*builtin| try validateBuiltin(arena, io, builtin, templates, options);
    for (planned.classes) |*class| try validateClass(arena, io, class, templates, options);
}

fn validateBuiltinTraits(planned: *const plan.Plan) !void {
    for (planned.builtins) |builtin| {
        if (!std.mem.eql(u8, builtin.name, "Variant")) continue;
        return;
    }
    diagnostics.reportWith(
        .missing_builtin_sizes,
        .of(.builtin, "Variant"),
        .err,
        "Builtin class sizes are missing Variant",
        .{},
    );
    return error.MissingVariantSize;
}

fn validateBuiltin(
    arena: Allocator,
    io: Io,
    builtin: *const plan.Builtin,
    templates: *const template_mod.Set,
    options: Options,
) !void {
    const relative_path = try class_path.customBuiltinPath(arena, builtin.file_name);
    const sections = (try custom_code.read(arena, io, options.custom_root, relative_path, options.custom_cache)) orelse custom_code.Sections{};

    const active = try templates.*.filtered(arena, .builtin, builtin.name, &.{});
    var template_names: std.ArrayList([]const u8) = .empty;
    for (active.list(.builtin)) |template| {
        if (try builtinMethodCollides(arena, builtin.methods, template.method)) {
            diagnostics.reportWith(
                .duplicate_template_method,
                .{ .input = .extension_api_json, .declaration = .{ .kind = .builtin, .name = builtin.name }, .spelling = template.method },
                .err,
                "Duplicate template builtin method `{s}` in {s}",
                .{ template.method, builtin.name },
            );
            return error.DuplicateTemplateMethod;
        }
        try template_names.append(arena, template.method);
    }

    for (sections.methods) |section| {
        if (try builtinMethodCollides(arena, builtin.methods, section.name) or
            imports_mod.contains(template_names.items, section.name))
        {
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
}

fn validateClass(
    arena: Allocator,
    io: Io,
    class: *const plan.Class,
    templates: *const template_mod.Set,
    options: Options,
) !void {
    const sections = (try custom_code.read(arena, io, options.custom_root, class.custom_path, options.custom_cache)) orelse custom_code.Sections{};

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

    const active = try templates.*.filtered(arena, .class, class.name, class.template_ancestry);
    var template_names: std.ArrayList([]const u8) = .empty;
    for (active.list(.class)) |template| {
        if (classMethodCollides(class, template.method)) {
            diagnostics.reportWith(
                .duplicate_template_method,
                .{ .input = .extension_api_json, .declaration = .{ .kind = .class, .name = class.name }, .spelling = template.method },
                .err,
                "Duplicate template class method `{s}` in {s}",
                .{ template.method, class.name },
            );
            return error.DuplicateTemplateMethod;
        }
        try template_names.append(arena, template.method);
    }

    for (sections.methods) |section| {
        if (classMethodCollides(class, section.name) or
            imports_mod.contains(template_names.items, section.name))
        {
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

fn classMethodCollides(class: *const plan.Class, name: []const u8) bool {
    return imports_mod.contains(class.reserved_method_names, name);
}

fn classReplacementUsed(class: *const plan.Class, name: []const u8) bool {
    for (class.methods) |method| {
        if (std.mem.eql(u8, method.zig_name, name)) return true;
    }
    return false;
}

fn builtinMethodCollides(arena: Allocator, methods: []const plan.Method, name: []const u8) !bool {
    for (methods) |method| {
        if (std.mem.eql(u8, try names.camel(arena, method.name), name)) return true;
    }
    return false;
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const diagnostics = @import("../diagnostics.zig");
const imports_mod = @import("../emit/imports.zig");
const class_path = @import("../model/class_path.zig");
const names = @import("../model/names.zig");
const Options = @import("Options.zig");
const custom_code = @import("custom.zig");
const plan = @import("plan.zig");
const template_mod = @import("templates.zig");
