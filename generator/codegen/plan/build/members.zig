pub fn projectClassMethods(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    shared_classes: []const lowered.Class,
    class_index: usize,
    cache: *ProjectionCache,
) ![]const ClassMethod {
    const planned = try plan_build.projectClassMethods(arena, pool, resolver, real_name, shared_classes, class_index, cache, hooks);
    for (planned, shared_classes[class_index].methods) |*method, shared_method| {
        if (!shared_method.is_virtual and !shared_method.is_vararg and
            lowered.classMethodArgumentsHaveDefault(shared_method.arguments))
        {
            method.options_name = try names.methodOptionsName(arena, shared_method.name);
            method.options = .{
                .fields = try buildOptionFields(arena, pool, resolver, real_name, shared_method.arguments),
            };
        }
    }
    return planned;
}

pub fn buildMethodExposures(
    arena: Allocator,
    resolver: *TypeResolver,
    info: *const type_resolver.Info,
    shared_classes: []const lowered.Class,
    class_index: usize,
    classes: []const Class,
) ![]const ClassMethodExposure {
    return plan_build.buildMethodExposures(arena, resolver, info, shared_classes, class_index, classes, hooks);
}

pub fn projectClassSignals(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    shared_classes: []const lowered.Class,
    class_index: usize,
    cache: *ProjectionCache,
) ![]const ClassSignal {
    return plan_build.projectClassSignals(arena, pool, resolver, real_name, shared_classes, class_index, cache, hooks);
}

pub fn buildSignalExposures(
    arena: Allocator,
    shared_classes: []const lowered.Class,
    class_index: usize,
    classes: []const Class,
) ![]const ClassSignalExposure {
    return plan_build.buildSignalExposures(arena, shared_classes, class_index, classes);
}

pub fn projectClassVirtuals(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    info: *const type_resolver.Info,
    shared_classes: []const lowered.Class,
    class_index: usize,
    cache: *ProjectionCache,
) ![]const ClassVirtual {
    _ = info;
    return plan_build.projectClassVirtuals(arena, pool, resolver, real_name, shared_classes, class_index, cache, hooks);
}

pub fn buildVirtualExposures(
    arena: Allocator,
    resolver: *TypeResolver,
    info: *const type_resolver.Info,
    shared_classes: []const lowered.Class,
    class_index: usize,
    classes: []const Class,
) ![]const ClassVirtualExposure {
    const exposures = try plan_build.buildVirtualExposures(arena, resolver, info, shared_classes, class_index, classes, hooks);
    const class = shared_classes[class_index];
    for (exposures, class.inherited.virtuals) |*exposure, ref| {
        const owner_class_index = class.ancestor_indices[ref.ancestor_index];
        const owner_virtual = classes[owner_class_index].virtuals[ref.member_index];
        exposure.owner_zig_name = try baseVirtualName(resolver, info, class, owner_virtual.name);
    }
    return exposures;
}

fn fillSignalArgument(
    arena: Allocator,
    pool: *TypePool,
    argument: *ClassSignalArgument,
    shared: lowered.ClassSignalArgument,
) !void {
    _ = arena;
    _ = shared;
    switch (pool.resolved(argument.type_use.type_id).ref) {
        .floatValue => argument.type_use.scalar = .{ .slot = .float64, .public_type = "f64" },
        else => {},
    }
    argument.borrowed_object = pool.resolved(argument.type_use.type_id).ref.isClassPtr();
}

fn fillClassReturn(
    pool: *TypePool,
    resolver: *TypeResolver,
    returns: *ClassReturn,
    method: *const lowered.ClassMethod,
) void {
    _ = method;
    switch (pool.resolved(returns.type_use.type_id).ref) {
        .class_ptr => |class_ref| if (resolver.isRefCountedClass(class_ref.name)) {
            returns.is_refcounted_class = true;
            returns.ref_class = resolver.zigClassName(class_ref.name);
        },
        else => {},
    }
}

fn inheritedVirtualName(
    resolver: *TypeResolver,
    class: lowered.Class,
    ref: lowered.InheritedRef,
    raw_name: []const u8,
) ![]const u8 {
    const ancestor_name = class.ancestors[ref.ancestor_index];
    const base = resolver.classInfo(ancestor_name) orelse {
        shared_verify.report(
            "Class {s}: codegen forwarder ancestor `{s}` is not a resolver class",
            .{ class.name, ancestor_name },
        );
        return error.MissingAncestorClass;
    };
    return base.virtualName(raw_name);
}

fn buildOptionFields(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    decls: []const lowered.ClassMethodArgument,
) ![]const OptionField {
    var fields: std.ArrayList(OptionField) = .empty;
    for (decls) |argument| {
        const default_value = argument.default_value orelse continue;
        const parsed = defaults.parseDefault(argument.type, default_value);
        const inline_default = defaults.inlineEligible(parsed);
        var inline_zig: ?[]const u8 = null;
        if (inline_default) {
            var buffer: std.Io.Writer.Allocating = .init(arena);
            const rendered = try type_mapping.writeDefaultValue(
                &buffer.writer,
                resolver,
                argument.type,
                parsed.?,
                .class_file,
            );
            if (!rendered) return error.UnsupportedInlineDefault;
            inline_zig = try arena.dupe(u8, buffer.written());
        }
        try fields.append(arena, .{
            .name = argument.name,
            .member_name = try names.memberName(arena, argument.name),
            .type = argument.type,
            .value = default_value,
            .parsed = parsed,
            .type_use = try resolveClassTypeUse(
                pool,
                resolver,
                real_name,
                argument.type,
                .argument,
                argument.semantic_id,
                argument.meta,
            ),
            .inline_default = inline_default,
            .inline_zig = inline_zig,
        });
    }
    return fields.toOwnedSlice(arena);
}

fn baseVirtualName(
    resolver: *TypeResolver,
    info: *const type_resolver.Info,
    class: lowered.Class,
    raw_name: []const u8,
) ![]const u8 {
    const base = resolver.baseInfo(info) orelse {
        shared_verify.report(
            "Class {s}: inherited virtual `{s}` has no base class to alias",
            .{ class.name, raw_name },
        );
        return error.MissingAncestorClass;
    };
    return base.virtualName(raw_name);
}

const std = @import("std");
const Allocator = std.mem.Allocator;

const defaults = @import("../../../model/defaults.zig");
const lowered = @import("../../../model/lowered.zig");
const names = @import("../../../model/names.zig");
const plan_build = @import("../../../model/plan_build.zig");
const shared_verify = @import("../../../model/verify/plan.zig");
const type_pool = @import("../../../model/types/pool.zig");
const TypePool = type_pool.TypePool;
const type_resolver = @import("../../../model/types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const type_mapping = @import("../../type_mapping.zig");

const plan_mod = @import("../../plan.zig");
const Class = plan_mod.Class;
const ClassMethodExposure = plan_mod.ClassMethodExposure;
const ClassSignalExposure = plan_mod.ClassSignalExposure;
const ClassVirtualExposure = plan_mod.ClassVirtualExposure;
const ClassSignal = plan_mod.ClassSignal;
const ClassSignalArgument = plan_mod.ClassSignalArgument;
const ClassVirtual = plan_mod.ClassVirtual;
const ClassMethod = plan_mod.ClassMethod;
const ClassReturn = plan_mod.ClassReturn;
const OptionField = plan_mod.OptionField;
const ProjectionCache = plan_build.ProjectionCache;

const plan_defaults = @import("defaults.zig");
const resolveClassTypeUse = plan_defaults.resolveClassTypeUse;

const hooks: plan_build.Hooks = .{
    .inherited_virtual_name = inheritedVirtualName,
    .fill_return = fillClassReturn,
    .fill_signal_argument = fillSignalArgument,
};
