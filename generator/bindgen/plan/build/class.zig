pub fn buildClasses(
    arena: Allocator,
    io: Io,
    pool: *TypePool,
    api: *const Api,
    resolver: *TypeResolver,
    real_name: []const u8,
    shared: []const lowered.Class,
    options: Options,
    templates: *const template_mod.Set,
) ![]const Class {
    const classes = try arena.alloc(Class, api.resolver.infos.len);

    var cache: ProjectionCache = .{};

    for (api.resolver.infos, 0..) |*info, index| {
        classes[index] = try buildClass(arena, pool, resolver, real_name, info, shared, index, &cache);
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
        var builder: ClassImportBuilder = .{ .arena = arena, .pool = pool };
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
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    info: *const type_resolver.Info,
    shared_classes: []const lowered.Class,
    class_index: usize,
    cache: *ProjectionCache,
) !Class {
    const shared = shared_classes[class_index];
    const enums = try arena.alloc(ClassEnum, shared.enums.len);
    for (shared.enums, 0..) |shared_enum, enum_index| {
        enums[enum_index] = .{
            .name = shared_enum.name,
            .zig_name = shared_enum.zig_name,
            .is_bitfield = shared_enum.is_bitfield,
            .values = shared_enum.values,
        };
    }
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
        .enums = enums,
        .properties = try projectClassProperties(arena, pool, resolver, real_name, shared_classes, class_index),
        .signals = try projectClassSignals(arena, pool, resolver, real_name, info, shared_classes, class_index, cache),
        .virtuals = try projectClassVirtuals(arena, pool, resolver, real_name, info, shared_classes, class_index, cache),
        .methods = try projectClassMethods(arena, pool, resolver, real_name, shared_classes, class_index, cache),
        .imports = .{ .entries = &.{} },
    };
    return planned;
}

fn buildAncestorCustomPaths(
    arena: Allocator,
    resolver: *TypeResolver,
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
    resolver: *TypeResolver,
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

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const model = @import("../../../model/Api.zig");
const Api = model.Api;
const lowered = @import("../../../model/lowered.zig");
const plan_build = @import("../../../model/plan_build.zig");
const names = @import("../../../model/names.zig");
const type_pool = @import("../../../model/types/pool.zig");
const TypePool = type_pool.TypePool;
const class_path = @import("../../../model/class_path.zig");
const type_resolver = @import("../../../model/types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const Options = @import("../../Options.zig");
const custom_code = @import("../../custom.zig");
const template_mod = @import("../../templates.zig");

const shared_build = @import("../imports.zig");
const ClassImportBuilder = shared_build.ClassImportBuilder;
const accountClassImports = shared_build.accountClassImports;

const plan_mod = @import("../../plan.zig");
const Class = plan_mod.Class;
const ClassEnum = plan_mod.ClassEnum;
const ProjectionCache = plan_build.ProjectionCache;
const projectClassConstants = plan_build.projectClassConstants;
const projectClassProperties = plan_build.projectClassProperties;
const buildConstantExposures = plan_build.buildConstantExposures;
const buildPropertyExposures = plan_build.buildPropertyExposures;

const plan_members = @import("members.zig");
const projectClassSignals = plan_members.projectClassSignals;
const projectClassVirtuals = plan_members.projectClassVirtuals;
const projectClassMethods = plan_members.projectClassMethods;
const buildSignalExposures = plan_members.buildSignalExposures;
const buildVirtualExposures = plan_members.buildVirtualExposures;
const buildMethodExposures = plan_members.buildMethodExposures;
