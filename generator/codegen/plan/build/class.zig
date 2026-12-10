pub fn buildClasses(
    arena: Allocator,
    io: Io,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    shared: []const lowered.Class,
    options: Options,
    templates: *const template_mod.Set,
) ![]const Class {
    const classes = try arena.alloc(Class, resolver.infos.len);

    var cache: ProjectionCache = .{};

    for (resolver.infos, 0..) |*info, index| {
        classes[index] = try buildClass(arena, pool, resolver, real_name, info, shared, index, &cache);
    }
    for (resolver.infos, 0..) |*info, index| {
        classes[index].constant_exposures = try buildConstantExposures(arena, shared, index, classes);
        classes[index].property_exposures = try buildPropertyExposures(arena, shared, index, classes);
        classes[index].signal_exposures = try buildSignalExposures(arena, shared, index, classes);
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
        const sections = (try custom_code.read(arena, io, classes[index].custom_path, options.custom_cache)) orelse custom_code.Sections{};
        const active_templates = try templates.*.filtered(arena, .class, classes[index].name, classes[index].template_ancestry);
        var builder: ClassImportBuilder = .{ .arena = arena, .types = pool };
        try accountClassImports(&builder, classes, classes[index], .{
            .sections = sections,
            .templates = &active_templates,
            .strip_deprecation = options.api.strip_deprecation,
        });
        classes[index].imports = try builder.finish(resolver, classes[index].api_type, classes[index].name);
    }
    return classes;
}

fn buildClass(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    info: *const type_resolver.Info,
    shared_classes: []const lowered.Class,
    class_index: usize,
    cache: *ProjectionCache,
) !Class {
    const class = info.class;
    const shared = shared_classes[class_index];

    const planned_enums = try buildClassEnums(arena, resolver, shared_classes, class_index);
    const constants = try projectClassConstants(arena, shared_classes, class_index);
    const properties = try projectClassProperties(arena, pool, resolver, real_name, shared_classes, class_index);
    const signals = try projectClassSignals(arena, pool, resolver, real_name, shared_classes, class_index, cache);
    const planned_virtuals = try projectClassVirtuals(arena, pool, resolver, real_name, info, shared_classes, class_index, cache);
    const planned_methods = try projectClassMethods(arena, pool, resolver, real_name, shared_classes, class_index, cache);

    const inherited_name: ?[]const u8 = if (shared.ancestors.len == 0) null else shared.ancestors[0];
    const planned: Class = .{
        .name = shared.name,
        .zig_class_name = shared.zig_class_name,
        .root_prefix = shared.root_prefix,
        .api_type = shared.api_type,
        .inherits = inherited_name,
        .inherits_zig = if (inherited_name) |base| resolver.zigClassName(base) else null,
        .docs = shared.docs,
        .path = shared.path,
        .custom_path = shared.path,
        .binding_path = try class_path.bindingName(arena, class),
        .is_singleton = shared.is_singleton,
        .is_instantiable = shared.is_instantiable,
        .is_refcounted = shared.is_refcounted,
        .ancestors = shared.ancestors,
        .template_ancestry = shared.template_ancestry,
        .constants = constants,
        .enums = planned_enums,
        .properties = properties,
        .signals = signals,
        .virtuals = planned_virtuals,
        .methods = planned_methods,
        .imports = .{ .entries = &.{} },
    };
    return planned;
}

fn buildClassEnums(
    arena: Allocator,
    resolver: *TypeResolver,
    shared_classes: []const lowered.Class,
    class_index: usize,
) ![]const ClassEnum {
    var enums: std.ArrayList(ClassEnum) = .empty;
    var seen: std.ArrayList([]const u8) = .empty;
    var current: ?usize = class_index;
    while (current) |index| {
        const shared = shared_classes[index];
        const declaring = resolver.classInfo(shared.name) orelse {
            plan_verify.report("Class {s}: enum owner is not a resolver class", .{shared.name});
            return error.MissingEnumOwner;
        };
        for (shared.enums) |class_enum| {
            if (containsName(seen.items, class_enum.name)) continue;
            try seen.append(arena, class_enum.name);
            try enums.append(arena, .{
                .name = class_enum.name,
                .binding_path = try class_path.bindingName(arena, declaring.class),
            });
        }
        current = if (shared.ancestor_indices.len == 0) null else shared.ancestor_indices[0];
    }
    return enums.toOwnedSlice(arena);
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
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    shared_classes: []const lowered.Class,
    class_index: usize,
) ![]const ClassProperty {
    const class = shared_classes[class_index];
    const properties = try arena.alloc(ClassProperty, class.properties.len);
    for (class.properties, 0..) |property, index| {
        properties[index] = try projectClassProperty(pool, resolver, real_name, property);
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
    pool: *TypePool,
    resolver: *TypeResolver,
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
            try resolveClassTypeUse(pool, resolver, real_name, property.type, .return_value, semantic_id, null)
        else
            null,
    };
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const benchmark = @import("../../../benchmark.zig");
const defaults_emit = @import("../../../emit/defaults.zig");
const model = @import("../../../model/Api.zig");
const Api = model.Api;
const Schema = model.Schema;
const abi = @import("../../../model/abi.zig");
const builtin_catalog = @import("../../../model/builtin_catalog.zig");
const class_path = @import("../../../model/class_path.zig");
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
const TypePool = type_pool.TypePool;
const type_resolver = @import("../../../model/types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const Options = @import("../../Options.zig");
const custom_code = @import("../../custom.zig");
const template_mod = @import("../../templates.zig");

const plan_mod = @import("../../plan.zig");
const Plan = plan_mod.Plan;
const Declaration = plan_mod.Declaration;
const GlobalEnum = plan_mod.GlobalEnum;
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
const Class = plan_mod.Class;
const ClassMethodExposure = plan_mod.ClassMethodExposure;
const exposedMethod = plan_mod.exposedMethod;
const ClassImports = plan_mod.ClassImports;
const ClassImport = plan_mod.ClassImport;
const ClassConstant = plan_mod.ClassConstant;
const ClassEnum = plan_mod.ClassEnum;
const ClassProperty = plan_mod.ClassProperty;
const ClassConstantExposure = plan_mod.ClassConstantExposure;
const exposedConstant = plan_mod.exposedConstant;
const ClassPropertyExposure = plan_mod.ClassPropertyExposure;
const exposedProperty = plan_mod.exposedProperty;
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
const ClassOptions = plan_mod.ClassOptions;
const OptionField = plan_mod.OptionField;

const shared_build = @import("../imports.zig");
const ClassImportBuilder = shared_build.ClassImportBuilder;
const accountClassImports = shared_build.accountClassImports;
const accountImports = shared_build.accountImports;
const accountResolvedImports = shared_build.accountResolvedImports;
const containsName = shared_build.containsName;
const isHandwritten = shared_build.isHandwritten;

const plan_members = @import("members.zig");
const ProjectionCache = plan_members.ProjectionCache;
const projectClassSignals = plan_members.projectClassSignals;
const buildSignalExposures = plan_members.buildSignalExposures;
const projectClassVirtuals = plan_members.projectClassVirtuals;
const buildVirtualExposures = plan_members.buildVirtualExposures;
const projectClassMethods = plan_members.projectClassMethods;
const buildMethodExposures = plan_members.buildMethodExposures;

const plan_defaults = @import("defaults.zig");
const resolveClassTypeUse = plan_defaults.resolveClassTypeUse;
