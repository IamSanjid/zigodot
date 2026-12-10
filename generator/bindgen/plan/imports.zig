pub fn accountImports(imports: *Imports, pool: *const TypePool, type_use: TypeUse) void {
    const resolved = pool.resolved(type_use.type_id);
    imports.classes = imports.classes or resolved.use_classes;
    imports.enums = imports.enums or resolved.import_enums;
    imports.native = imports.native or resolved.import_native;
    imports.interface = imports.interface or resolved.import_interface;
}

pub const ClassFlagInputs = struct {
    sections: custom_code.Sections = .{},

    templates: *const template_mod.Set,
};

pub fn builtinUsesLazy(
    has_destructor: bool,
    constructors_len: usize,
    operators_len: usize,
    methods: []const Method,
) bool {
    if (has_destructor or constructors_len != 0 or operators_len != 0) return true;
    for (methods) |method| {
        if (!method.is_vararg) return true;
    }
    return false;
}

pub fn accountClassImports(
    builder: *ClassImportBuilder,
    classes: []const Class,
    class: Class,
    inputs: ClassFlagInputs,
) !void {
    if (class.inherits) |base| try builder.accountName(base);

    for (class.signals) |signal| {
        for (signal.arguments) |argument| try builder.accountTypeUse(argument.type_use);
    }
    for (class.signal_exposures) |exposure| {
        const signal = exposedSignal(classes, exposure);
        for (signal.arguments) |argument| try builder.accountTypeUse(argument.type_use);
    }
    for (class.properties) |property| {
        if (property.type_use) |type_use| try builder.accountTypeUse(type_use);
    }
    for ([_]bool{ true, false }) |required| {
        for (class.virtuals) |virtual| {
            if (virtual.required != required) continue;
            for (virtual.arguments) |argument| try builder.accountTypeUse(argument.type_use);
            try builder.accountTypeUse(virtual.returns.*);
        }
        for (class.virtual_exposures) |exposure| {
            const virtual = exposedVirtual(classes, exposure);
            if (virtual.required != required) continue;
            for (virtual.arguments) |argument| try builder.accountTypeUse(argument.type_use);
            try builder.accountTypeUse(virtual.returns.*);
        }
    }

    var imported_ancestors: usize = 0;
    for (class.methods) |*method| {
        try accountClassMethodImports(builder, class, method, &imported_ancestors);
    }
    for (class.method_exposures) |exposure| {
        const method = exposedMethod(classes, exposure);
        try accountClassMethodImports(builder, class, &method, &imported_ancestors);
    }
    while (imported_ancestors < class.ancestors.len) : (imported_ancestors += 1) {
        try builder.accountName(class.ancestors[imported_ancestors]);
    }

    if (customUsesInterface(inputs.sections)) builder.interface = true;
    try accountTemplateInterface(builder, inputs.templates, class);
    for (class.methods) |*method| accountMethodFlags(builder, method, inputs.sections);
    for (class.method_exposures) |exposure| {
        const method = exposedMethod(classes, exposure);
        accountMethodFlags(builder, &method, inputs.sections);
    }
}

fn accountMethodFlags(
    builder: *ClassImportBuilder,
    method: *const ClassMethod,
    sections: custom_code.Sections,
) void {
    if (method.origin != .own) return;
    if (sections.replacementIndex(method.zig_name) != null) return;
    builder.lazy = true;
    if (!method.is_vararg or method.is_virtual) {
        builder.interface = true;
    } else if (!builder.pool.resolved(method.returns.type_use.type_id).ref.isVoid()) {
        builder.interface = true;
    }
}

fn customUsesInterface(sections: custom_code.Sections) bool {
    if (std.mem.indexOf(u8, sections.imports, "interface") != null) return true;
    for (sections.methods) |section| {
        if (std.mem.indexOf(u8, section.code, "interface") != null) return true;
    }
    for (sections.replacements) |section| {
        if (std.mem.indexOf(u8, section.code, "interface") != null) return true;
    }
    for (sections.extensions) |section| {
        if (std.mem.indexOf(u8, section.code, "interface") != null) return true;
    }
    return false;
}

fn accountTemplateInterface(
    builder: *ClassImportBuilder,
    templates: *const template_mod.Set,
    class: Class,
) !void {
    for (templates.list(.class)) |tmpl| {
        if (tmpl.kind != .artifact) continue;
        const rendered = try template_mod.render(builder.arena, tmpl, .{
            .artifact = .class,
            .method = tmpl.method,
            .class_name = class.name,
            .api_type = class.api_type,
            .dispatcher = "dispatcher",
        });
        if (std.mem.indexOf(u8, rendered, "interface") != null) {
            builder.interface = true;
            return;
        }
    }
}

fn accountClassMethodImports(
    builder: *ClassImportBuilder,
    class: Class,
    method: *const ClassMethod,
    imported_ancestors: *usize,
) !void {
    if (method.origin == .inherited) {
        const ancestor_index = method.origin.inherited.ancestor_index;
        while (imported_ancestors.* <= ancestor_index) : (imported_ancestors.* += 1) {
            if (imported_ancestors.* >= class.ancestors.len) break;
            try builder.accountName(class.ancestors[imported_ancestors.*]);
        }
    }
    if (method.is_vararg) {
        for (method.arguments) |argument| try builder.accountTypeUse(argument.type_use);
        try builder.accountTypeUse(method.returns.type_use);
        return;
    }
    if (method.origin == .own) {
        if (method.options_name != null) {
            for (method.arguments) |argument| {
                if (argument.default == null) continue;
                try builder.accountTypeUse(argument.type_use);
            }
        }
    }
    for (method.arguments) |argument| {
        if (argument.default != null) continue;
        try builder.accountTypeUse(argument.type_use);
    }
    if (method.origin == .inherited and method.options_name != null) {
        const ancestor_index = method.origin.inherited.ancestor_index;
        if (ancestor_index < class.ancestors.len) {
            try builder.accountName(class.ancestors[ancestor_index]);
        }
    }
    try builder.accountTypeUse(method.returns.type_use);
}

test "virtual vararg void methods import interface" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var pool: TypePool = .init(arena);

    const void_id = try pool.intern(.{ .ref = .void, .zig = "void" });
    const returns: ClassReturn = .{ .type_use = .{ .type_id = void_id } };
    const templates: template_mod.Set = .{};

    const cases = [_]struct { is_virtual: bool, expected_interface: bool }{
        .{ .is_virtual = true, .expected_interface = true },
        .{ .is_virtual = false, .expected_interface = false },
    };
    for (cases) |case| {
        const method: ClassMethod = .{
            .name = "virtual_vararg_void",
            .zig_name = "virtualVarargVoid",
            .is_vararg = true,
            .is_virtual = case.is_virtual,
            .arguments = &.{},
            .returns = &returns,
            .has_options = false,
            .origin = .own,
        };
        var class: Class = std.mem.zeroes(Class);
        class.name = "Node";
        class.methods = &.{method};

        var builder: ClassImportBuilder = .{ .arena = arena, .pool = &pool };
        try accountClassImports(&builder, &.{}, class, .{ .templates = &templates });
        try std.testing.expectEqual(case.expected_interface, builder.interface);
        try std.testing.expect(builder.lazy);
    }
}

const std = @import("std");
const Allocator = std.mem.Allocator;

const type_pool = @import("../../model/types/pool.zig");
const TypePool = type_pool.TypePool;
const custom_code = @import("../custom.zig");
const template_mod = @import("../templates.zig");

const plan_mod = @import("../plan.zig");
pub const ClassImportBuilder = plan_mod.ClassImportBuilder;
pub const containsName = plan_mod.containsName;
const Imports = plan_mod.Imports;
const Method = plan_mod.Method;
const TypeUse = plan_mod.TypeUse;
const Class = plan_mod.Class;
const exposedMethod = plan_mod.exposedMethod;
const exposedSignal = plan_mod.exposedSignal;
const exposedVirtual = plan_mod.exposedVirtual;
const ClassMethod = plan_mod.ClassMethod;
const ClassReturn = plan_mod.ClassReturn;
