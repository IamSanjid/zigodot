pub fn accountImports(imports: *Imports, pool: *const TypePool, type_use: TypeUse) void {
    accountResolvedImports(imports, pool.resolved(type_use.type_id));
}

pub fn accountResolvedImports(imports: *Imports, resolved: type_resolver.ResolvedType) void {
    imports.classes = imports.classes or resolved.use_classes;
    imports.enums = imports.enums or resolved.import_enums;
    imports.native = imports.native or resolved.import_native;
}

const handwritten_builtins = [_][]const u8{
    "AABB",
    "Basis",
    "Color",
    "Plane",
    "Projection",
    "Quaternion",
    "Rect2",
    "Rect2i",
    "RID",
    "Transform2D",
    "Transform3D",
    "Vector2",
    "Vector2i",
    "Vector3",
    "Vector3i",
    "Vector4",
    "Vector4i",
};

pub fn isHandwritten(name: []const u8) bool {
    for (handwritten_builtins) |candidate| {
        if (std.mem.eql(u8, candidate, name)) return true;
    }
    return false;
}

pub const ClassFlagInputs = struct {
    sections: custom_code.Sections = .{},

    templates: *const template_mod.Set,

    strip_deprecation: bool = false,
};

pub fn accountBuiltinFlags(
    arena: Allocator,
    imports: *Imports,
    builtin: *const Builtin,
    sections: custom_code.Sections,
    templates: *const template_mod.Set,
) !void {
    imports.std = imports.std or (!builtin.top_level and builtin.size != null) or customUsesStd(sections, templates);
    for (builtin.methods) |method| {
        if (!method.is_vararg) continue;
        const generated_name = try names.camel(arena, method.name);
        if (isOverridden(sections, templates, .builtin, generated_name)) continue;
        imports.variant_args = true;
        return;
    }
}

fn customUsesStd(sections: custom_code.Sections, templates: *const template_mod.Set) bool {
    for (sections.methods) |section| {
        if (usesStd(section.code)) return true;
    }
    for (sections.replacements) |section| {
        if (usesStd(section.code)) return true;
    }
    for (templates.list(.builtin)) |template| {
        if (usesStd(template.code)) return true;
    }
    return false;
}

fn usesStd(code: []const u8) bool {
    return std.mem.indexOf(u8, code, "std.") != null;
}

fn isOverridden(
    sections: custom_code.Sections,
    templates: *const template_mod.Set,
    artifact: template_mod.Artifact,
    generated_name: []const u8,
) bool {
    if (sections.replacementIndex(generated_name) != null) return true;
    return templates.find(.{ .artifact = artifact, .method = generated_name }) != null;
}

pub const ClassImportBuilder = struct {
    arena: Allocator,
    types: *const TypePool,
    names: std.ArrayList([]const u8) = .empty,
    /// Insertion order is the emitted order; the set only answers membership.
    seen: std.hash_map.String(void) = .empty,
    native: bool = false,
    enums: bool = false,
    signal: bool = false,
    construct: bool = false,
    ownership: bool = false,
    variant_args: bool = false,

    fn accountTypeUse(self: *ClassImportBuilder, type_use: TypeUse) !void {
        const resolved = self.types.resolved(type_use.type_id);
        self.native = self.native or resolved.import_native;
        self.enums = self.enums or resolved.import_enums;
        if (resolved.import_class) |name| try self.accountName(name);
    }

    fn accountName(self: *ClassImportBuilder, name: []const u8) !void {
        const entry = try self.seen.getOrPut(self.arena, name);
        if (entry.found_existing) return;
        try self.names.append(self.arena, name);
    }

    pub fn finish(
        self: *ClassImportBuilder,
        resolver: *const TypeResolver,
        api_type: ?[]const u8,
        owner: []const u8,
    ) !ClassImports {
        const entries = try self.arena.alloc(ClassImport, self.names.items.len);
        for (self.names.items, 0..) |name, index| {
            const path = try resolver.classImportPath(self.arena, api_type, name) orelse {
                plan_verify.report("class {s}: import `{s}` is not a declared class", .{ owner, name });
                return error.MissingImportClass;
            };
            entries[index] = .{
                .name = name,
                .zig_name = resolver.zigClassName(name),
                .path = path,
            };
        }
        return .{
            .entries = entries,
            .native = self.native,
            .enums = self.enums,
            .signal = self.signal,
            .construct = self.construct,
            .ownership = self.ownership,
            .variant_args = self.variant_args,
        };
    }
};

pub fn accountClassImports(
    builder: *ClassImportBuilder,
    classes: []const Class,
    class: Class,
    inputs: ClassFlagInputs,
) !void {
    builder.signal = class.signals.len != 0 or class.signal_exposures.len != 0;
    builder.construct = class.is_instantiable and !class.is_singleton;
    if (builder.construct and !inputs.strip_deprecation) builder.ownership = true;

    if (class.ancestors.len != 0) try builder.accountName(class.ancestors[0]);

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
    for (class.signals) |signal| {
        if (signal.origin == .inherited) continue;
        for (signal.arguments) |argument| try builder.accountTypeUse(argument.type_use);
    }
    for (class.properties) |property| {
        if (property.type_use) |type_use| try builder.accountTypeUse(type_use);
    }

    var imported_ancestors: usize = 0;
    for (class.methods) |*method| {
        try accountClassMethodImports(builder, class, method, &imported_ancestors, inputs);
    }
    for (class.method_exposures) |exposure| {
        const method = exposedMethod(classes, exposure);
        try accountClassMethodImports(builder, class, &method, &imported_ancestors, inputs);
    }
    while (imported_ancestors < class.ancestors.len) : (imported_ancestors += 1) {
        try builder.accountName(class.ancestors[imported_ancestors]);
    }
}

fn accountClassMethodImports(
    builder: *ClassImportBuilder,
    class: Class,
    method: *const ClassMethod,
    imported_ancestors: *usize,
    inputs: ClassFlagInputs,
) !void {
    if (!isOverridden(inputs.sections, inputs.templates, .class, method.zig_name)) {
        if (method.returns.is_refcounted_class) builder.ownership = true;
        if (method.is_vararg and !method.is_virtual and method.origin == .own) builder.variant_args = true;
    }
    if (method.origin == .inherited) {
        const ancestor_index = method.origin.inherited.ancestor_index;
        while (imported_ancestors.* <= ancestor_index) : (imported_ancestors.* += 1) {
            if (imported_ancestors.* >= class.ancestors.len) break;
            try builder.accountName(class.ancestors[imported_ancestors.*]);
        }
    }
    if (method.is_virtual or method.is_vararg) {
        for (method.arguments) |argument| try builder.accountTypeUse(argument.type_use);
        try builder.accountTypeUse(method.returns.type_use);
        return;
    }
    if (method.origin == .own) {
        if (method.options) |options| {
            for (options.fields) |field| try builder.accountTypeUse(field.type_use);
        }
    }
    for (method.arguments) |argument| {
        if (argument.default_value != null) continue;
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

pub fn containsName(names_list: []const []const u8, name: []const u8) bool {
    for (names_list) |existing| {
        if (std.mem.eql(u8, existing, name)) return true;
    }
    return false;
}

test "virtual vararg methods do not import variant_args" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var types: TypePool = .init(arena);

    const void_id = try types.intern(.{ .ref = .void, .zig = "void" });
    const templates: template_mod.Set = .{};

    const cases = [_]struct { is_virtual: bool, expected_variant_args: bool }{
        .{ .is_virtual = true, .expected_variant_args = false },
        .{ .is_virtual = false, .expected_variant_args = true },
    };
    for (cases) |case| {
        const method: ClassMethod = .{
            .name = "virtual_vararg_void",
            .zig_name = "virtual_vararg_void",
            .is_vararg = true,
            .is_virtual = case.is_virtual,
            .arguments = &.{},
            .returns = &.{ .type_use = .{ .type_id = void_id } },
            .origin = .own,
        };
        var class: Class = std.mem.zeroes(Class);
        class.name = "Node";
        class.methods = &.{method};

        var builder: ClassImportBuilder = .{ .arena = arena, .types = &types };
        try accountClassImports(&builder, &.{}, class, .{ .templates = &templates });
        try std.testing.expectEqual(case.expected_variant_args, builder.variant_args);
    }
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const model = @import("../../model/Api.zig");
const abi = @import("../../model/abi.zig");
const class_path = @import("../../model/class_path.zig");
const names = @import("../../model/names.zig");
const plan_verify = @import("../../model/verify/plan.zig");
const type_resolver = @import("../../model/types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const TypePool = @import("../../model/types/pool.zig").TypePool;
const custom_code = @import("../custom.zig");
const template_mod = @import("../templates.zig");
const Builtin = @import("../plan.zig").Builtin;
const ClassImports = @import("../plan.zig").ClassImports;
const ClassImport = @import("../plan.zig").ClassImport;
const Class = @import("../plan.zig").Class;
const ClassMethod = @import("../plan.zig").ClassMethod;
const Imports = @import("../plan.zig").Imports;
const TypeUse = @import("../plan.zig").TypeUse;
const exposedMethod = @import("../plan.zig").exposedMethod;
const exposedVirtual = @import("../plan.zig").exposedVirtual;
