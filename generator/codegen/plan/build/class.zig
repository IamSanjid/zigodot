pub fn buildClasses(
    arena: Allocator,
    io: Io,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    shared: []const lowered.Class,
    options: Options,
    templates: *const template_mod.Set,
) ![]const plan.Class {
    const classes = try arena.alloc(plan.Class, resolver.infos.len);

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
        const sections = (try custom_code.read(arena, io, options.custom_root, classes[index].custom_path, options.custom_cache)) orelse custom_code.Sections{};
        const active_templates = try templates.*.filtered(arena, .class, classes[index].name, classes[index].template_ancestry);
        var builder: ClassImportBuilder = .{ .arena = arena, .pool = pool };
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
) !plan.Class {
    const class = info.class;
    const shared = shared_classes[class_index];

    const planned_enums = try buildClassEnums(arena, resolver, shared_classes, class_index);
    const constants = try projectClassConstants(arena, shared_classes, class_index);
    const properties = try projectClassProperties(arena, pool, resolver, real_name, shared_classes, class_index);
    const signals = try projectClassSignals(arena, pool, resolver, real_name, shared_classes, class_index, cache);
    const planned_virtuals = try projectClassVirtuals(arena, pool, resolver, real_name, info, shared_classes, class_index, cache);
    const planned_methods = try projectClassMethods(arena, pool, resolver, real_name, shared_classes, class_index, cache);

    const planned: plan.Class = .{
        .name = shared.name,
        .zig_class_name = shared.zig_class_name,
        .root_prefix = shared.root_prefix,
        .api_type = shared.api_type,
        .inherits = shared.inherits,
        .inherits_zig = if (shared.inherits) |base| resolver.zigClassName(base) else null,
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
) ![]const plan.ClassEnum {
    var enums: std.ArrayList(plan.ClassEnum) = .empty;
    var seen: std.ArrayList([]const u8) = .empty;
    var current: ?usize = class_index;
    while (current) |index| {
        const shared = shared_classes[index];
        const declaring = resolver.classInfo(shared.name) orelse {
            common_verify.report("Class {s}: enum owner is not a resolver class", .{shared.name});
            return error.MissingEnumOwner;
        };
        for (shared.enums) |class_enum| {
            if (names.containsName(seen.items, class_enum.name)) continue;
            try seen.append(arena, class_enum.name);
            try enums.append(arena, .{
                .name = class_enum.name,
                .zig_name = class_enum.zig_name,
                .is_bitfield = class_enum.is_bitfield,
                .values = class_enum.values,
                .binding_path = try class_path.bindingName(arena, declaring.class),
            });
        }
        current = if (shared.ancestor_indices.len == 0) null else shared.ancestor_indices[0];
    }
    return enums.toOwnedSlice(arena);
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const model = @import("../../../model.zig");
const class_path = model.class_path;
const lowered = model.lowered;
const names = model.names;
const model_plan_build = model.plan_build;
const common_verify = model.verify.common;
const type_pool = model.types.pool;
const TypePool = type_pool.TypePool;
const type_resolver = model.types.resolver;
const TypeResolver = type_resolver.TypeResolver;
const plan = model.plan;
const Options = @import("../../Options.zig");
const custom_code = @import("../../custom.zig");
const template_mod = @import("../../templates.zig");

const ProjectionCache = model_plan_build.ProjectionCache;
const projectClassConstants = model_plan_build.projectClassConstants;
const projectClassProperties = model_plan_build.projectClassProperties;
const buildConstantExposures = model_plan_build.buildConstantExposures;
const buildPropertyExposures = model_plan_build.buildPropertyExposures;

const shared_build = @import("../imports.zig");
const ClassImportBuilder = model_plan_build.ClassImportBuilder;
const accountClassImports = shared_build.accountClassImports;

const plan_members = @import("members.zig");
const projectClassSignals = plan_members.projectClassSignals;
const buildSignalExposures = plan_members.buildSignalExposures;
const projectClassVirtuals = plan_members.projectClassVirtuals;
const buildVirtualExposures = plan_members.buildVirtualExposures;
const projectClassMethods = plan_members.projectClassMethods;
const buildMethodExposures = plan_members.buildMethodExposures;
