pub fn buildClasses(
    arena: Allocator,
    io: Io,
    types: *TypePool,
    api: *const Api,
    resolver: *type_resolver.TypeResolver,
    real_name: []const u8,
    shared: []const lowered.Class,
    options: Options,
    templates: *const template_mod.Set,
) ![]const Class {
    const classes = try arena.alloc(Class, api.resolver.infos.len);

    var cache: ProjectionCache = .{};

    for (api.resolver.infos, 0..) |*info, index| {
        classes[index] = try buildClass(arena, types, resolver, real_name, info, shared, index, &cache);
    }
    for (api.resolver.infos, 0..) |*info, index| {
        classes[index].constant_exposures = try buildConstantExposures(
            arena,
            shared,
            index,
            classes,
        );
        classes[index].property_exposures = try buildPropertyExposures(
            arena,
            shared,
            index,
            classes,
        );
        classes[index].signal_exposures = try buildSignalExposures(
            arena,
            shared,
            index,
            classes,
        );
        classes[index].virtual_exposures = try buildVirtualExposures(
            arena,
            resolver,
            info,
            shared,
            index,
            classes,
        );
        classes[index].method_exposures = try buildMethodExposures(
            arena,
            resolver,
            info,
            shared,
            index,
            classes,
        );
        const sections = try custom_code.loadClassSections(
            arena,
            io,
            options.custom_root,
            options.custom_cache,
            &classes[index],
            false,
        );
        const active_templates = try templates.*.filtered(arena, .class, classes[index].name, classes[index].template_ancestry);
        var builder: ClassImportBuilder = .{ .arena = arena, .types = types };
        try accountClassImports(&builder, classes, classes[index], .{
            .sections = sections,
            .templates = &active_templates,
        });
        classes[index].imports = try builder.finish(&api.resolver, classes[index].api_type, classes[index].name);
    }
    return classes;
}

fn buildClass(
    arena: Allocator,
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
    real_name: []const u8,
    info: *const type_resolver.Info,
    shared_classes: []const lowered.Class,
    class_index: usize,
    cache: *ProjectionCache,
) !Class {
    const shared = shared_classes[class_index];
    const planned: Class = .{
        .name = shared.name,
        .zig_class_name = shared.zig_class_name,
        .root_prefix = shared.root_prefix,
        .api_type = shared.api_type,
        .inherits = shared.inherits,
        .inherits_zig = if (shared.inherits) |base| resolver.zigClassName(base) else null,
        .docs = shared.docs,
        .path = shared.path,
        .custom_path = shared.path,
        .ancestor_custom_paths = try buildAncestorCustomPaths(arena, resolver, info),
        .is_singleton = shared.is_singleton,
        .is_instantiable = shared.is_instantiable,
        .is_refcounted = shared.is_refcounted,
        .ancestors = shared.ancestors,
        .template_ancestry = shared.template_ancestry,
        .api_method_names = try buildApiMethodNames(arena, info),
        .reserved_method_names = try buildReservedMethodNames(arena, resolver, info, cache),
        .constants = try projectClassConstants(arena, shared_classes, class_index),
        .enums = shared.enums,
        .properties = try projectClassProperties(arena, types, resolver, real_name, shared_classes, class_index),
        .signals = try projectClassSignals(arena, types, resolver, real_name, info, shared_classes, class_index, cache),
        .virtuals = try projectClassVirtuals(arena, types, resolver, real_name, info, shared_classes, class_index, cache),
        .methods = try projectClassMethods(arena, types, resolver, real_name, shared_classes, class_index, cache),
        .imports = .{ .entries = &.{} },
    };
    return planned;
}

fn buildAncestorCustomPaths(
    arena: Allocator,
    resolver: *type_resolver.TypeResolver,
    info: *const type_resolver.Info,
) ![]const []const u8 {
    var paths: std.ArrayList([]const u8) = .empty;
    var current = resolver.baseInfo(info);
    while (current) |base| {
        try paths.append(arena, try class_path.outputFile(arena, base.class));
        current = resolver.baseInfo(base);
    }
    return paths.toOwnedSlice(arena);
}

fn buildApiMethodNames(arena: Allocator, info: *const type_resolver.Info) ![]const []const u8 {
    const names_list = try arena.alloc([]const u8, info.class.methods.len);
    for (info.class.methods, 0..) |method, index| names_list[index] = method.name;
    return names_list;
}

fn buildReservedMethodNames(
    arena: Allocator,
    resolver: *type_resolver.TypeResolver,
    info: *const type_resolver.Info,
    cache: *ProjectionCache,
) ![]const []const u8 {
    var names_list: std.ArrayList([]const u8) = .empty;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var current: ?*const type_resolver.Info = info;
    while (current) |class_info| {
        for (class_info.class.methods) |method| {
            // Virtual spellings are class-context dependent (collision
            // suffixes), so only the plain conversion is memoized.
            const name = if (method.is_virtual)
                info.virtualName(method.name)
            else
                try cachedCamel(arena, cache, method.name);
            const entry = try seen.getOrPut(arena, name);
            if (entry.found_existing) continue;
            try names_list.append(arena, name);
        }
        current = resolver.baseInfo(class_info);
    }
    return names_list.toOwnedSlice(arena);
}

fn cachedCamel(arena: Allocator, cache: *ProjectionCache, raw: []const u8) ![]const u8 {
    const entry = try cache.camel_names.getOrPut(arena, raw);
    if (!entry.found_existing) entry.value_ptr.* = try names.camel(arena, raw);
    return entry.value_ptr.*;
}

fn projectClassConstants(
    arena: Allocator,
    shared_classes: []const lowered.Class,
    class_index: usize,
) ![]const ClassConstant {
    const class = shared_classes[class_index];
    const constants = try arena.alloc(ClassConstant, class.constants.len);
    for (class.constants, 0..) |constant, index| {
        constants[index] = .{
            .name = constant.name,
            .value = constant.value,
            .description = constant.description,
        };
    }
    return constants;
}

fn buildConstantExposures(
    arena: Allocator,
    shared_classes: []const lowered.Class,
    class_index: usize,
    classes: []const Class,
) ![]const ClassConstantExposure {
    const class = shared_classes[class_index];
    const exposures = try arena.alloc(ClassConstantExposure, class.inherited.constants.len);
    for (class.inherited.constants, 0..) |ref, index| {
        const owner_class_index = class.ancestor_indices[ref.ancestor_index];
        const owner_constant = classes[owner_class_index].constants[ref.member_index];
        exposures[index] = .{
            .ancestor_index = ref.ancestor_index,
            .owner_class_index = owner_class_index,
            .member_index = ref.member_index,
            .owner_has_docs = docs.hasText(owner_constant.description),
        };
    }
    return exposures;
}

fn projectClassProperties(
    arena: Allocator,
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
    real_name: []const u8,
    shared_classes: []const lowered.Class,
    class_index: usize,
) ![]const ClassProperty {
    const class = shared_classes[class_index];
    const properties = try arena.alloc(ClassProperty, class.properties.len);
    for (class.properties, 0..) |property, index| {
        properties[index] = try projectClassProperty(types, resolver, real_name, property);
    }
    return properties;
}

fn buildPropertyExposures(
    arena: Allocator,
    shared_classes: []const lowered.Class,
    class_index: usize,
    classes: []const Class,
) ![]const ClassPropertyExposure {
    const class = shared_classes[class_index];
    const exposures = try arena.alloc(ClassPropertyExposure, class.inherited.properties.len);
    for (class.inherited.properties, 0..) |ref, index| {
        const owner_class_index = class.ancestor_indices[ref.ancestor_index];
        const owner_property = classes[owner_class_index].properties[ref.member_index];
        exposures[index] = .{
            .ancestor_index = ref.ancestor_index,
            .owner_class_index = owner_class_index,
            .member_index = ref.member_index,
            .owner_has_docs = docs.hasText(owner_property.description),
        };
    }
    return exposures;
}

fn projectClassProperty(
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
    real_name: []const u8,
    property: lowered.ClassProperty,
) !ClassProperty {
    return .{
        .name = property.name,
        .type = property.type,
        .description = property.description,
        .setter = property.setter,
        .getter = property.getter,
        .index = property.index,
        .multi_type = property.multi_type,
        .type_use = if (property.semantic_id) |semantic_id|
            try resolveTypeUse(types, resolver, real_name, property.type, .return_value, semantic_id, null, .class_file)
        else
            null,
    };
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const diag = @import("../../../diagnostics.zig");
const benchmark = @import("../../../benchmark.zig");
const model = @import("../../../model/Api.zig");
const Api = model.Api;
const abi = @import("../../../model/abi.zig");
const builtin_catalog = @import("../../../model/builtin_catalog.zig");
const declaration = @import("../../../model/decl.zig");
const defaults = @import("../../../model/defaults.zig");
const docs = @import("../../../emit/docs.zig");
const lowered = @import("../../../model/lowered.zig");
const lowered_verify = @import("../../../model/verify/lowered.zig");
const names = @import("../../../model/names.zig");
const plan_verify = @import("../../../model/verify/plan.zig");
const semantic_types = @import("../../../model/types/semantic.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const type_pool = @import("../../../model/types/pool.zig");
const TypeId = type_pool.TypeId;
const TypePool = type_pool.TypePool;
const type_ref = @import("../../../model/types/ref.zig");
const class_path = @import("../../../model/class_path.zig");
const type_resolver = @import("../../../model/types/resolver.zig");
const Options = @import("../../Options.zig");
const custom_code = @import("../../custom.zig");
const default_emit = @import("../../default_emit.zig");
const template_mod = @import("../../templates.zig");
const variant_support = @import("../../variant_support.zig");

const shared_build = @import("../imports.zig");
const ClassImportBuilder = shared_build.ClassImportBuilder;
const accountClassImports = shared_build.accountClassImports;
const accountImports = shared_build.accountImports;
const classifyResultInit = plan_mod.classifyResultInit;

const plan_mod = @import("../../plan.zig");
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
const ResultInit = plan_mod.ResultInit;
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

const plan_members = @import("members.zig");
const ProjectionCache = plan_members.ProjectionCache;
const projectClassSignals = plan_members.projectClassSignals;
const projectClassVirtuals = plan_members.projectClassVirtuals;
const projectClassMethods = plan_members.projectClassMethods;
const buildSignalExposures = plan_members.buildSignalExposures;
const buildVirtualExposures = plan_members.buildVirtualExposures;
const buildMethodExposures = plan_members.buildMethodExposures;
const plan_defaults = @import("defaults.zig");
const resolveTypeUse = plan_defaults.resolveTypeUse;
