pub fn accountImports(imports: *Imports, types: *const TypePool, type_use: TypeUse) void {
    const resolved = types.resolved(type_use.type_id);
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

pub const ClassImportBuilder = struct {
    arena: Allocator,
    types: *const TypePool,
    names: std.ArrayList([]const u8) = .empty,
    /// Insertion order is the emitted order; the set only answers membership.
    seen: std.hash_map.String(void) = .empty,
    native: bool = false,
    interface: bool = false,
    lazy: bool = false,

    fn accountTypeUse(self: *ClassImportBuilder, type_use: TypeUse) !void {
        const resolved = self.types.resolved(type_use.type_id);
        self.native = self.native or resolved.import_native;
        self.interface = self.interface or resolved.import_interface;
        if (resolved.import_class) |name| try self.accountName(name);
    }

    fn accountName(self: *ClassImportBuilder, name: []const u8) !void {
        const entry = try self.seen.getOrPut(self.arena, name);
        if (entry.found_existing) return;
        try self.names.append(self.arena, name);
    }

    pub fn finish(
        self: *ClassImportBuilder,
        resolver: *const type_resolver.TypeResolver,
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
            .interface = self.interface,
            .lazy = self.lazy,
        };
    }
};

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
    } else if (!builder.types.resolved(method.returns.type_use.type_id).ref.isVoid()) {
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

pub fn containsName(names_list: []const []const u8, name: []const u8) bool {
    for (names_list) |existing| {
        if (std.mem.eql(u8, existing, name)) return true;
    }
    return false;
}

test "virtual vararg void methods import interface" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var types: TypePool = .init(arena);

    const void_id = try types.intern(.{ .ref = .void, .zig = "void" });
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

        var builder: ClassImportBuilder = .{ .arena = arena, .types = &types };
        try accountClassImports(&builder, &.{}, class, .{ .templates = &templates });
        try std.testing.expectEqual(case.expected_interface, builder.interface);
        try std.testing.expect(builder.lazy);
    }
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const diag = @import("../../diagnostics.zig");
const benchmark = @import("../../benchmark.zig");
const model = @import("../../model/Api.zig");
const Api = model.Api;
const abi = @import("../../model/abi.zig");
const class_path = @import("../../model/class_path.zig");
const builtin_catalog = @import("../../model/builtin_catalog.zig");
const declaration = @import("../../model/decl.zig");
const docs = @import("../../emit/docs.zig");
const lowered = @import("../../model/lowered.zig");
const lowered_verify = @import("../../model/verify/lowered.zig");
const names = @import("../../model/names.zig");
const plan_verify = @import("../../model/verify/plan.zig");
const semantic_types = @import("../../model/types/semantic.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const type_pool = @import("../../model/types/pool.zig");
const TypeId = type_pool.TypeId;
const TypePool = type_pool.TypePool;
const type_ref = @import("../../model/types/ref.zig");
const type_resolver = @import("../../model/types/resolver.zig");
const Options = @import("../Options.zig");
const custom_code = @import("../custom.zig");
const default_emit = @import("../default_emit.zig");
const template_mod = @import("../templates.zig");
const variant_support = @import("../variant_support.zig");

const plan_mod = @import("../plan.zig");
const Plan = plan_mod.Plan;
const Declaration = plan_mod.Declaration;
const Globals = plan_mod.Globals;
const GlobalConstant = plan_mod.GlobalConstant;
const GlobalEnum = plan_mod.GlobalEnum;
const NativeStructure = plan_mod.NativeStructure;
const NativeMember = plan_mod.NativeMember;
const Singleton = plan_mod.Singleton;
const UtilityFunction = plan_mod.UtilityFunction;
const UtilityArgument = plan_mod.UtilityArgument;
const Builtin = plan_mod.Builtin;
const Imports = plan_mod.Imports;
const Member = plan_mod.Member;
const Argument = plan_mod.Argument;
const Default = plan_mod.Default;
const Method = plan_mod.Method;
const Constructor = plan_mod.Constructor;
const Operator = plan_mod.Operator;
const TypeUse = plan_mod.TypeUse;
const VarargReturn = plan_mod.VarargReturn;
const Class = plan_mod.Class;
const ClassMethodExposure = plan_mod.ClassMethodExposure;
const exposedMethod = plan_mod.exposedMethod;
const ClassImports = plan_mod.ClassImports;
const ClassImport = plan_mod.ClassImport;
const ClassConstant = plan_mod.ClassConstant;
const ClassProperty = plan_mod.ClassProperty;
const ClassConstantExposure = plan_mod.ClassConstantExposure;
const ClassPropertyExposure = plan_mod.ClassPropertyExposure;
const ClassSignalExposure = plan_mod.ClassSignalExposure;
const exposedSignal = plan_mod.exposedSignal;
const ClassVirtualExposure = plan_mod.ClassVirtualExposure;
const exposedVirtual = plan_mod.exposedVirtual;
const ClassSignal = plan_mod.ClassSignal;
const ClassSignalArgument = plan_mod.ClassSignalArgument;
const ClassVirtual = plan_mod.ClassVirtual;
const ClassMethod = plan_mod.ClassMethod;
const ClassArgument = plan_mod.ClassArgument;
const ClassReturn = plan_mod.ClassReturn;
