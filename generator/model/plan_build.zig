//! Shared lowered-to-plan projections used by both generator backends.
//! Backend-only record facts stay at their defaults here; each backend
//! fills its own facts through Hooks or after the shared call returns.

pub const ProjectionCache = struct {
    class_arguments: std.AutoHashMapUnmanaged(usize, []const ClassArgument) = .empty,
    signal_arguments: std.AutoHashMapUnmanaged(usize, []const ClassSignalArgument) = .empty,
    class_returns: std.AutoHashMapUnmanaged(usize, *const ClassReturn) = .empty,
    virtual_returns: std.AutoHashMapUnmanaged(usize, *const TypeUse) = .empty,
    /// Engine method name -> camelCase spelling. The same ancestor methods are
    /// projected for every derived class, so convert each raw name once.
    camel_names: std.StringHashMapUnmanaged([]const u8) = .empty,
};

pub const ClassArgumentDefaultFn = *const fn (
    Allocator,
    *const TypePool,
    []const u8,
    lowered.ClassMethodArgument,
    TypeUse,
) anyerror!?Default;

pub const ClassifyResultInitFn = *const fn (type_resolver.ResolvedType) ResultInit;

pub const ClassReturnFillFn = *const fn (
    *TypePool,
    *TypeResolver,
    *ClassReturn,
    *const lowered.ClassMethod,
) void;

pub const SignalArgumentFillFn = *const fn (
    Allocator,
    *TypePool,
    *ClassSignalArgument,
    lowered.ClassSignalArgument,
) anyerror!void;

pub const InheritedVirtualNameFn = *const fn (
    *TypeResolver,
    lowered.Class,
    lowered.InheritedRef,
    []const u8,
) error{MissingAncestorClass}![]const u8;

pub const Hooks = struct {
    inherited_virtual_name: InheritedVirtualNameFn,

    build_argument_default: ?ClassArgumentDefaultFn = null,
    classify_result_init: ?ClassifyResultInitFn = null,
    fill_return: ?ClassReturnFillFn = null,
    fill_signal_argument: ?SignalArgumentFillFn = null,
};

pub fn typeUseFromProjected(projected: project.ProjectedTypeUse, scalar: ?abi.Scalar) TypeUse {
    return .{
        .type_id = projected.type_id,
        .semantic_id = projected.semantic_id,
        .scalar = scalar,
        .is_enum = projected.is_enum,
        .is_bitfield = projected.is_bitfield,
        .bitfield_bits = projected.bitfield_bits,
    };
}

pub fn projectBuiltinMembers(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    scope: type_resolver.Scope,
    shared: []const lowered.BuiltinMember,
) ![]Member {
    const members = try arena.alloc(Member, shared.len);
    for (shared, 0..) |member, index| {
        members[index] = .{
            .name = member.name,
            .offset = member.offset,
            .member_type = member.type,
            .type_id = try project.internBuiltinMemberType(pool, resolver, scope, member),
            .semantic_id = member.semantic_id,
            .doc = member.doc,
        };
    }
    return members;
}

pub fn projectSingletons(arena: Allocator, shared: []const lowered.Singleton) ![]Singleton {
    const singletons = try arena.alloc(Singleton, shared.len);
    for (shared, 0..) |singleton, index| {
        singletons[index] = .{
            .name = singleton.name,
            .class_path = try singletonClassPath(arena, singleton.class),
        };
    }
    return singletons;
}

fn singletonClassPath(arena: Allocator, class: *const model.Class) ![]const u8 {
    var allocating: Io.Writer.Allocating = .init(arena);
    try class_path.writeQualifiedName(&allocating.writer, class);
    return allocating.writer.buffered();
}

pub fn projectUtilityFunctions(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    shared: []const lowered.UtilityFunction,
    classify_result_init: ?ClassifyResultInitFn,
) ![]UtilityFunction {
    const functions = try arena.alloc(UtilityFunction, shared.len);
    for (shared, 0..) |function, index| {
        const arguments = try arena.alloc(UtilityArgument, function.arguments.len);
        for (function.arguments, 0..) |argument, argument_index| {
            const projected = try project.projectUtilityTypeUse(pool, resolver, argument.type_use);
            arguments[argument_index] = .{
                .name = argument.name,
                .type_use = typeUseFromProjected(projected, projected.scalar),
            };
        }
        const projected_returns = try project.projectUtilityTypeUse(pool, resolver, function.returns);
        var returns = typeUseFromProjected(projected_returns, projected_returns.scalar);
        if (classify_result_init) |classify| {
            returns.result_init = classify(pool.resolved(returns.type_id));
        }
        functions[index] = .{
            .name = function.name,
            .description = function.description,
            .category = function.category,
            .category_file = try names.snake(arena, function.category),
            .is_vararg = function.is_vararg,
            .hash = function.hash,
            .hash_compatibility = function.hash_compatibility,
            .arguments = arguments,
            .returns = returns,
        };
    }
    return functions;
}

pub fn projectClassConstants(
    arena: Allocator,
    shared_classes: []const lowered.Class,
    class_index: usize,
) ![]ClassConstant {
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

pub fn projectClassProperties(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    shared_classes: []const lowered.Class,
    class_index: usize,
) ![]ClassProperty {
    const class = shared_classes[class_index];
    const properties = try arena.alloc(ClassProperty, class.properties.len);
    for (class.properties, 0..) |property, index| {
        properties[index] = try projectClassProperty(pool, resolver, real_name, property);
    }
    return properties;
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
            try classTypeUse(pool, resolver, real_name, property.type, .return_value, semantic_id, null)
        else
            null,
    };
}

pub fn projectClassSignals(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    shared_classes: []const lowered.Class,
    class_index: usize,
    cache: *ProjectionCache,
    hooks: Hooks,
) ![]ClassSignal {
    const class = shared_classes[class_index];
    const signals = try arena.alloc(ClassSignal, class.signals.len);
    for (class.signals, 0..) |signal, index| {
        signals[index] = try buildClassSignal(arena, pool, resolver, real_name, signal, cache, hooks);
    }
    return signals;
}

fn buildClassSignal(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    shared: lowered.ClassSignal,
    cache: *ProjectionCache,
    hooks: Hooks,
) !ClassSignal {
    const arguments = try projectClassSignalArguments(arena, cache, pool, resolver, real_name, shared.arguments, hooks);
    return .{
        .name = shared.name,
        .zig_name = shared.zig_name,
        .description = shared.description,
        .owner_has_docs = false,
        .arguments = arguments,
        .origin = .own,
    };
}

fn projectClassSignalArguments(
    arena: Allocator,
    cache: *ProjectionCache,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    decls: []const lowered.ClassSignalArgument,
    hooks: Hooks,
) ![]const ClassSignalArgument {
    const key = @intFromPtr(decls.ptr);
    if (cache.signal_arguments.get(key)) |planned| return planned;
    const arguments = try arena.alloc(ClassSignalArgument, decls.len);
    for (decls, 0..) |argument, index| {
        arguments[index] = .{
            .name = argument.name,
            .type = argument.type,
            .type_use = try classTypeUse(
                pool,
                resolver,
                real_name,
                argument.type,
                .argument,
                argument.semantic_id,
                argument.meta,
            ),
        };
        if (hooks.fill_signal_argument) |fill| {
            try fill(arena, pool, &arguments[index], argument);
        }
    }
    try cache.signal_arguments.put(arena, key, arguments);
    return arguments;
}

pub fn projectClassVirtuals(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    shared_classes: []const lowered.Class,
    class_index: usize,
    cache: *ProjectionCache,
    hooks: Hooks,
) ![]ClassVirtual {
    const class = shared_classes[class_index];
    const planned = try arena.alloc(ClassVirtual, class.virtuals.len);
    for (class.virtuals, 0..) |_, virtual_index| {
        planned[virtual_index] = try projectClassVirtual(
            arena,
            pool,
            resolver,
            real_name,
            &class.virtuals[virtual_index],
            cache,
            hooks,
        );
    }
    return planned;
}

fn projectClassVirtual(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    entry: *const lowered.ClassVirtual,
    cache: *ProjectionCache,
    hooks: Hooks,
) !ClassVirtual {
    const arguments = try projectClassArguments(arena, cache, pool, resolver, real_name, entry.arguments, hooks);

    return .{
        .name = entry.name,
        .zig_name = entry.zig_name,
        .description = entry.description,
        .owner_has_docs = false,
        .required = entry.required,
        .hash = entry.hash,
        .is_static = entry.is_static,
        .is_const = entry.is_const,
        .arguments = arguments,
        .returns = try projectClassVirtualReturn(arena, cache, pool, resolver, real_name, entry),
        .origin = .own,
    };
}

fn projectClassVirtualReturn(
    arena: Allocator,
    cache: *ProjectionCache,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    entry: *const lowered.ClassVirtual,
) !*const TypeUse {
    const key = @intFromPtr(entry);
    if (cache.virtual_returns.get(key)) |planned| return planned;
    const returns = try arena.create(TypeUse);
    returns.* = try classTypeUse(
        pool,
        resolver,
        real_name,
        entry.returns.type,
        .return_value,
        entry.returns.semantic_id,
        entry.returns.meta,
    );
    try cache.virtual_returns.put(arena, key, returns);
    return returns;
}

pub fn projectClassMethods(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    shared_classes: []const lowered.Class,
    class_index: usize,
    cache: *ProjectionCache,
    hooks: Hooks,
) ![]ClassMethod {
    const class = shared_classes[class_index];
    const planned = try arena.alloc(ClassMethod, class.methods.len);
    for (class.methods, 0..) |_, method_index| {
        planned[method_index] = try projectClassMethod(
            arena,
            pool,
            resolver,
            real_name,
            &class.methods[method_index],
            cache,
            hooks,
        );
    }
    return planned;
}

fn projectClassMethod(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    method: *const lowered.ClassMethod,
    cache: *ProjectionCache,
    hooks: Hooks,
) !ClassMethod {
    const arguments = try projectClassArguments(arena, cache, pool, resolver, real_name, method.arguments, hooks);
    const returns = try projectClassReturn(arena, cache, pool, resolver, real_name, method, hooks);
    return .{
        .name = method.name,
        .zig_name = method.zig_name,
        .description = method.description,
        .owner_has_docs = false,
        .is_const = method.is_const,
        .is_vararg = method.is_vararg,
        .is_static = method.is_static,
        .is_virtual = method.is_virtual,
        .hash = method.hash,
        .arguments = arguments,
        .returns = returns,
        .origin = .own,
    };
}

fn projectClassReturn(
    arena: Allocator,
    cache: *ProjectionCache,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    method: *const lowered.ClassMethod,
    hooks: Hooks,
) !*const ClassReturn {
    const key = @intFromPtr(method);
    if (cache.class_returns.get(key)) |planned| return planned;
    var type_use = try classTypeUse(
        pool,
        resolver,
        real_name,
        method.returns.type,
        .return_value,
        method.returns.semantic_id,
        method.returns.meta,
    );
    if (hooks.classify_result_init) |classify| {
        type_use.result_init = classify(pool.resolved(type_use.type_id));
    }
    const returns = try arena.create(ClassReturn);
    returns.* = .{ .type_use = type_use };
    if (hooks.fill_return) |fill| {
        fill(pool, resolver, returns, method);
    }
    try cache.class_returns.put(arena, key, returns);
    return returns;
}

fn projectClassArguments(
    arena: Allocator,
    cache: *ProjectionCache,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    decls: []const lowered.ClassMethodArgument,
    hooks: Hooks,
) ![]const ClassArgument {
    const key = @intFromPtr(decls.ptr);
    if (cache.class_arguments.get(key)) |planned| return planned;
    const arguments = try arena.alloc(ClassArgument, decls.len);
    for (decls, 0..) |argument, index| {
        const type_use = try classTypeUse(
            pool,
            resolver,
            real_name,
            argument.type,
            .argument,
            argument.semantic_id,
            argument.meta,
        );
        const default: ?Default = if (hooks.build_argument_default) |build_default|
            try build_default(arena, pool, real_name, argument, type_use)
        else
            null;
        arguments[index] = .{
            .name = argument.name,
            .zig_name = try names.argName(arena, argument.name, 0),
            .member_name = try names.memberName(arena, argument.name),
            .actual_name = try names.actualName(arena, argument.name),
            .type = argument.type,
            .default_value = argument.default_value,
            .type_use = type_use,
            .default = default,
        };
    }
    try cache.class_arguments.put(arena, key, arguments);
    return arguments;
}

pub fn buildConstantExposures(
    arena: Allocator,
    shared_classes: []const lowered.Class,
    class_index: usize,
    classes: []const Class,
) ![]ClassConstantExposure {
    const class = shared_classes[class_index];
    const exposures = try arena.alloc(ClassConstantExposure, class.inherited.constants.len);
    for (class.inherited.constants, 0..) |ref, index| {
        const owner_class_index = class.ancestor_indices[ref.ancestor_index];
        const owner_constant = classes[owner_class_index].constants[ref.member_index];
        exposures[index] = .{
            .ancestor_index = ref.ancestor_index,
            .owner_class_index = owner_class_index,
            .member_index = ref.member_index,
            .owner_has_docs = hasDescription(owner_constant.description),
        };
    }
    return exposures;
}

pub fn buildPropertyExposures(
    arena: Allocator,
    shared_classes: []const lowered.Class,
    class_index: usize,
    classes: []const Class,
) ![]ClassPropertyExposure {
    const class = shared_classes[class_index];
    const exposures = try arena.alloc(ClassPropertyExposure, class.inherited.properties.len);
    for (class.inherited.properties, 0..) |ref, index| {
        const owner_class_index = class.ancestor_indices[ref.ancestor_index];
        const owner_property = classes[owner_class_index].properties[ref.member_index];
        exposures[index] = .{
            .ancestor_index = ref.ancestor_index,
            .owner_class_index = owner_class_index,
            .member_index = ref.member_index,
            .owner_has_docs = hasDescription(owner_property.description),
        };
    }
    return exposures;
}

pub fn buildSignalExposures(
    arena: Allocator,
    shared_classes: []const lowered.Class,
    class_index: usize,
    classes: []const Class,
) ![]ClassSignalExposure {
    const class = shared_classes[class_index];
    const exposures = try arena.alloc(ClassSignalExposure, class.inherited.signals.len);
    for (class.inherited.signals, 0..) |ref, index| {
        const owner_class_index = class.ancestor_indices[ref.ancestor_index];
        const owner_signal = classes[owner_class_index].signals[ref.member_index];
        exposures[index] = .{
            .ancestor_index = ref.ancestor_index,
            .owner_class_index = owner_class_index,
            .member_index = ref.member_index,
            .owner_has_docs = hasDescription(owner_signal.description),
        };
    }
    return exposures;
}

pub fn buildVirtualExposures(
    arena: Allocator,
    resolver: *TypeResolver,
    info: *const type_resolver.Info,
    shared_classes: []const lowered.Class,
    class_index: usize,
    classes: []const Class,
    hooks: Hooks,
) ![]ClassVirtualExposure {
    const class = shared_classes[class_index];
    const exposures = try arena.alloc(ClassVirtualExposure, class.inherited.virtuals.len);
    for (class.inherited.virtuals, 0..) |ref, index| {
        const owner_class_index = class.ancestor_indices[ref.ancestor_index];
        const owner_virtual = classes[owner_class_index].virtuals[ref.member_index];
        exposures[index] = .{
            .ancestor_index = ref.ancestor_index,
            .owner_class_index = owner_class_index,
            .member_index = ref.member_index,
            .zig_name = info.virtualName(owner_virtual.name),
            .declaring_zig_name = try hooks.inherited_virtual_name(resolver, class, ref, owner_virtual.name),
            .owner_has_docs = hasDescription(owner_virtual.description),
        };
    }
    return exposures;
}

pub fn buildMethodExposures(
    arena: Allocator,
    resolver: *TypeResolver,
    info: *const type_resolver.Info,
    shared_classes: []const lowered.Class,
    class_index: usize,
    classes: []const Class,
    hooks: Hooks,
) ![]ClassMethodExposure {
    const class = shared_classes[class_index];
    const exposures = try arena.alloc(ClassMethodExposure, class.inherited.methods.len);
    for (class.inherited.methods, 0..) |ref, index| {
        const owner = lowered.exposedOwner(shared_classes, &class, ref);
        const owner_class_index = class.ancestor_indices[ref.ancestor_index];
        const owner_method = classes[owner_class_index].methods[ref.member_index];
        const wrapper_zig: ?[]const u8 = if (owner_method.is_virtual)
            try hooks.inherited_virtual_name(resolver, class, ref, owner_method.name)
        else
            null;
        const doc_owner = resolver.zigClassName(owner.name);
        exposures[index] = .{
            .ancestor_index = ref.ancestor_index,
            .owner_class_index = owner_class_index,
            .member_index = ref.member_index,

            .zig_name = if (owner_method.is_virtual)
                info.virtualName(owner_method.name)
            else
                owner_method.zig_name,
            .owner_has_docs = hasDescription(owner_method.description),
            .origin = .{ .inherited = .{
                .ancestor_index = ref.ancestor_index,
                .owner_zig = doc_owner,
                .wrapper_zig = wrapper_zig,
                .doc_owner = doc_owner,
                .doc_symbol = wrapper_zig orelse try names.methodName(arena, owner_method.name),
            } },
        };
    }
    return exposures;
}

fn classTypeUse(
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    raw: []const u8,
    position: type_resolver.TypePosition,
    semantic_id: SemanticTypeId,
    meta: ?[]const u8,
) !TypeUse {
    const projected = try project.projectClassTypeUse(pool, resolver, .class_file, raw, position, semantic_id);
    return typeUseFromProjected(projected, abi.scalar(raw, meta, real_name));
}

fn hasDescription(description: ?[]const u8) bool {
    const text = description orelse return false;
    return std.mem.trim(u8, text, " \t\r\n").len != 0;
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const abi = @import("abi.zig");
const class_path = @import("class_path.zig");
const lowered = @import("lowered.zig");
const model = @import("Api.zig");
const names = @import("names.zig");

const plan_mod = @import("plan.zig");
const Class = plan_mod.Class;
const ClassArgument = plan_mod.ClassArgument;
const ClassConstant = plan_mod.ClassConstant;
const ClassConstantExposure = plan_mod.ClassConstantExposure;
const ClassMethod = plan_mod.ClassMethod;
const ClassMethodExposure = plan_mod.ClassMethodExposure;
const ClassProperty = plan_mod.ClassProperty;
const ClassPropertyExposure = plan_mod.ClassPropertyExposure;
const ClassReturn = plan_mod.ClassReturn;
const ClassSignal = plan_mod.ClassSignal;
const ClassSignalArgument = plan_mod.ClassSignalArgument;
const ClassSignalExposure = plan_mod.ClassSignalExposure;
const ClassVirtual = plan_mod.ClassVirtual;
const ClassVirtualExposure = plan_mod.ClassVirtualExposure;
const Default = plan_mod.Default;
const Member = plan_mod.Member;
const ResultInit = plan_mod.ResultInit;
const Singleton = plan_mod.Singleton;
const TypeUse = plan_mod.TypeUse;
const UtilityArgument = plan_mod.UtilityArgument;
const UtilityFunction = plan_mod.UtilityFunction;

const type_pool = @import("types/pool.zig");
const TypePool = type_pool.TypePool;
const project = @import("types/project.zig");
const type_resolver = @import("types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const semantic_types = @import("types/semantic.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
