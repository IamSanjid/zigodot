//! Shared lowered-to-plan projections, exposure views, and class-import builder for both backends.
//! Backend-only record facts stay at their defaults here; each backend
//! fills its own facts through Hooks or after the shared call returns.

pub const ProjectionCache = struct {
    class_arguments: std.AutoHashMapUnmanaged(usize, []const plan.ClassArgument) = .empty,
    signal_arguments: std.AutoHashMapUnmanaged(usize, []const plan.ClassSignalArgument) = .empty,
    class_returns: std.AutoHashMapUnmanaged(usize, *const plan.ClassReturn) = .empty,
    virtual_returns: std.AutoHashMapUnmanaged(usize, *const plan.TypeUse) = .empty,
};

pub const ClassArgumentDefaultFn = *const fn (
    Allocator,
    *const TypePool,
    []const u8,
    lowered.ClassMethodArgument,
    plan.TypeUse,
) anyerror!?plan.Default;

pub const ClassifyResultInitFn = *const fn (type_resolver.ResolvedType) plan.ResultInit;

pub const ClassReturnFillFn = *const fn (
    *TypePool,
    *TypeResolver,
    *plan.ClassReturn,
    *const lowered.ClassMethod,
) void;

pub const SignalArgumentFillFn = *const fn (
    Allocator,
    *TypePool,
    *plan.ClassSignalArgument,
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

pub fn typeUseFromProjected(projected: project.ProjectedTypeUse, scalar: ?abi.Scalar) plan.TypeUse {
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
) ![]plan.Member {
    const members = try arena.alloc(plan.Member, shared.len);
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

pub fn projectSingletons(arena: Allocator, shared: []const lowered.Singleton) ![]plan.Singleton {
    const singletons = try arena.alloc(plan.Singleton, shared.len);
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
) ![]plan.UtilityFunction {
    const functions = try arena.alloc(plan.UtilityFunction, shared.len);
    for (shared, 0..) |function, index| {
        const arguments = try arena.alloc(plan.UtilityArgument, function.arguments.len);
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

pub fn nativeMemberZig(
    arena: Allocator,
    real_name: []const u8,
    member_type: lowered.NativeMemberType,
) ![]const u8 {
    var allocating: Io.Writer.Allocating = .init(arena);
    const writer = &allocating.writer;
    switch (member_type) {
        .class => |class| {
            try writer.writeByte('*');
            try class_path.writeBindingName(writer, class);
        },
        .builtin => |name| try writer.print("builtins.{s}", .{name}),
        .native_structure => |name| try names.writeRawIdent(writer, name),
        .class_enum => |enum_ref| {
            try class_path.writeBindingName(writer, enum_ref.class);
            try writer.writeAll(".");
            try names.writeRawIdent(writer, enum_ref.name);
        },
        .primitive => |zig| try writer.writeAll(zig),
        .real_t => try writer.writeAll(real_name),
        .object_id => try writer.writeAll("ObjectID"),
    }
    return allocating.writer.buffered();
}

pub fn projectClassConstants(
    arena: Allocator,
    shared_classes: []const lowered.Class,
    class_index: usize,
) ![]plan.ClassConstant {
    const class = shared_classes[class_index];
    const constants = try arena.alloc(plan.ClassConstant, class.constants.len);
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
) ![]plan.ClassProperty {
    const class = shared_classes[class_index];
    const properties = try arena.alloc(plan.ClassProperty, class.properties.len);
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
) !plan.ClassProperty {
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
) ![]plan.ClassSignal {
    const class = shared_classes[class_index];
    const signals = try arena.alloc(plan.ClassSignal, class.signals.len);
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
) !plan.ClassSignal {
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
) ![]const plan.ClassSignalArgument {
    const key = @intFromPtr(decls.ptr);
    if (cache.signal_arguments.get(key)) |planned| return planned;
    const arguments = try arena.alloc(plan.ClassSignalArgument, decls.len);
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
) ![]plan.ClassVirtual {
    const class = shared_classes[class_index];
    const planned = try arena.alloc(plan.ClassVirtual, class.virtuals.len);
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
) !plan.ClassVirtual {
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
) !*const plan.TypeUse {
    const key = @intFromPtr(entry);
    if (cache.virtual_returns.get(key)) |planned| return planned;
    const returns = try arena.create(plan.TypeUse);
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
) ![]plan.ClassMethod {
    const class = shared_classes[class_index];
    const planned = try arena.alloc(plan.ClassMethod, class.methods.len);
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
) !plan.ClassMethod {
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
) !*const plan.ClassReturn {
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
    const returns = try arena.create(plan.ClassReturn);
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
) ![]const plan.ClassArgument {
    const key = @intFromPtr(decls.ptr);
    if (cache.class_arguments.get(key)) |planned| return planned;
    const arguments = try arena.alloc(plan.ClassArgument, decls.len);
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
        const default: ?plan.Default = if (hooks.build_argument_default) |build_default|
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
    classes: []const plan.Class,
) ![]plan.ClassConstantExposure {
    const class = shared_classes[class_index];
    const exposures = try arena.alloc(plan.ClassConstantExposure, class.inherited.constants.len);
    for (class.inherited.constants, 0..) |ref, index| {
        const owner_class_index = class.ancestor_indices[ref.ancestor_index];
        const owner_constant = classes[owner_class_index].constants[ref.member_index];
        exposures[index] = .{
            .ancestor_index = ref.ancestor_index,
            .owner_class_index = owner_class_index,
            .member_index = ref.member_index,
            .owner_has_docs = plan.hasText(owner_constant.description),
        };
    }
    return exposures;
}

pub fn buildPropertyExposures(
    arena: Allocator,
    shared_classes: []const lowered.Class,
    class_index: usize,
    classes: []const plan.Class,
) ![]plan.ClassPropertyExposure {
    const class = shared_classes[class_index];
    const exposures = try arena.alloc(plan.ClassPropertyExposure, class.inherited.properties.len);
    for (class.inherited.properties, 0..) |ref, index| {
        const owner_class_index = class.ancestor_indices[ref.ancestor_index];
        const owner_property = classes[owner_class_index].properties[ref.member_index];
        exposures[index] = .{
            .ancestor_index = ref.ancestor_index,
            .owner_class_index = owner_class_index,
            .member_index = ref.member_index,
            .owner_has_docs = plan.hasText(owner_property.description),
        };
    }
    return exposures;
}

pub fn buildSignalExposures(
    arena: Allocator,
    shared_classes: []const lowered.Class,
    class_index: usize,
    classes: []const plan.Class,
) ![]plan.ClassSignalExposure {
    const class = shared_classes[class_index];
    const exposures = try arena.alloc(plan.ClassSignalExposure, class.inherited.signals.len);
    for (class.inherited.signals, 0..) |ref, index| {
        const owner_class_index = class.ancestor_indices[ref.ancestor_index];
        const owner_signal = classes[owner_class_index].signals[ref.member_index];
        exposures[index] = .{
            .ancestor_index = ref.ancestor_index,
            .owner_class_index = owner_class_index,
            .member_index = ref.member_index,
            .owner_has_docs = plan.hasText(owner_signal.description),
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
    classes: []const plan.Class,
    hooks: Hooks,
) ![]plan.ClassVirtualExposure {
    const class = shared_classes[class_index];
    const exposures = try arena.alloc(plan.ClassVirtualExposure, class.inherited.virtuals.len);
    for (class.inherited.virtuals, 0..) |ref, index| {
        const owner_class_index = class.ancestor_indices[ref.ancestor_index];
        const owner_virtual = classes[owner_class_index].virtuals[ref.member_index];
        exposures[index] = .{
            .ancestor_index = ref.ancestor_index,
            .owner_class_index = owner_class_index,
            .member_index = ref.member_index,
            .zig_name = info.virtualName(owner_virtual.name),
            .declaring_zig_name = try hooks.inherited_virtual_name(resolver, class, ref, owner_virtual.name),
            .owner_has_docs = plan.hasText(owner_virtual.description),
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
    classes: []const plan.Class,
    hooks: Hooks,
) ![]plan.ClassMethodExposure {
    const class = shared_classes[class_index];
    const exposures = try arena.alloc(plan.ClassMethodExposure, class.inherited.methods.len);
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
            .owner_has_docs = plan.hasText(owner_method.description),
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

pub fn exposedMethod(
    classes: []const plan.Class,
    exposure: plan.ClassMethodExposure,
) plan.ClassMethod {
    const owner = classes[exposure.owner_class_index].methods[exposure.member_index];
    return .{
        .name = owner.name,
        .zig_name = exposure.zig_name,
        .description = null,
        .owner_has_docs = exposure.owner_has_docs,
        .is_const = owner.is_const,
        .is_vararg = owner.is_vararg,
        .is_static = owner.is_static,
        .is_virtual = owner.is_virtual,
        .hash = 0,
        .hash_compatibility = &.{},
        .arguments = owner.arguments,
        .returns = owner.returns,
        .options = owner.options,
        .options_name = owner.options_name,
        .origin = exposure.origin,
    };
}

pub fn exposedConstant(
    classes: []const plan.Class,
    exposure: plan.ClassConstantExposure,
) plan.ClassConstant {
    const owner = classes[exposure.owner_class_index];
    const constant = owner.constants[exposure.member_index];
    return .{
        .name = constant.name,
        .value = constant.value,
        .description = null,
        .owner_has_docs = exposure.owner_has_docs,
        .origin = .{ .inherited = .{
            .ancestor_index = exposure.ancestor_index,
            .owner = owner.zig_class_name,
        } },
    };
}

pub fn exposedProperty(
    classes: []const plan.Class,
    exposure: plan.ClassPropertyExposure,
) plan.ClassProperty {
    const owner = classes[exposure.owner_class_index];
    const property = owner.properties[exposure.member_index];
    return .{
        .name = property.name,
        .type = property.type,
        .description = null,
        .owner_has_docs = exposure.owner_has_docs,
        .setter = property.setter,
        .getter = property.getter,
        .index = property.index,
        .multi_type = property.multi_type,
        .type_use = property.type_use,
        .origin = .{ .inherited = .{
            .ancestor_index = exposure.ancestor_index,
            .owner = owner.zig_class_name,
        } },
    };
}

pub fn exposedSignal(
    classes: []const plan.Class,
    exposure: plan.ClassSignalExposure,
) plan.ClassSignal {
    const owner = classes[exposure.owner_class_index];
    const signal = owner.signals[exposure.member_index];
    return .{
        .name = signal.name,
        .zig_name = signal.zig_name,
        .description = null,
        .owner_has_docs = exposure.owner_has_docs,
        .class_name = exposure.class_name,
        .is_object = exposure.is_object,
        .arguments = signal.arguments,
        .origin = .{ .inherited = .{
            .ancestor_index = exposure.ancestor_index,
            .owner = owner.zig_class_name,
        } },
    };
}

pub fn exposedVirtual(
    classes: []const plan.Class,
    exposure: plan.ClassVirtualExposure,
) plan.ClassVirtual {
    const owner = classes[exposure.owner_class_index];
    const virtual = owner.virtuals[exposure.member_index];
    return .{
        .name = virtual.name,
        .zig_name = exposure.zig_name,
        .description = null,
        .owner_has_docs = exposure.owner_has_docs,
        .required = virtual.required,
        .hash = 0,
        .is_static = virtual.is_static,
        .is_const = virtual.is_const,
        .return_raw = virtual.return_raw,
        .arguments = virtual.arguments,
        .returns = virtual.returns,
        .origin = .{ .inherited = .{
            .ancestor_index = exposure.ancestor_index,
            .owner = owner.zig_class_name,
        } },
        .owner_zig_name = if (exposure.owner_zig_name.len == 0) null else exposure.owner_zig_name,
        .declaring_zig_name = exposure.declaring_zig_name,
    };
}

pub const ExposeVirtualFn = *const fn (
    []const plan.Class,
    plan.ClassVirtualExposure,
) plan.ClassVirtual;

/// Own virtuals followed by exposed inherited virtuals, resolved in planned order.
pub fn mergedVirtuals(
    arena: Allocator,
    classes: []const plan.Class,
    own: []const plan.ClassVirtual,
    exposures: []const plan.ClassVirtualExposure,
    expose_virtual: ExposeVirtualFn,
) ![]const plan.ClassVirtual {
    var virtuals: std.ArrayList(plan.ClassVirtual) = .empty;
    try virtuals.appendSlice(arena, own);
    for (exposures) |exposure| try virtuals.append(arena, expose_virtual(classes, exposure));
    return virtuals.items;
}

pub const ExposePropertyFn = *const fn (
    []const plan.Class,
    plan.ClassPropertyExposure,
) plan.ClassProperty;

/// Own properties followed by exposed inherited properties, resolved in planned order.
pub fn mergedProperties(
    arena: Allocator,
    classes: []const plan.Class,
    own: []const plan.ClassProperty,
    exposures: []const plan.ClassPropertyExposure,
    expose_property: ExposePropertyFn,
) ![]const plan.ClassProperty {
    var properties: std.ArrayList(plan.ClassProperty) = .empty;
    try properties.appendSlice(arena, own);
    for (exposures) |exposure| try properties.append(arena, expose_property(classes, exposure));
    return properties.items;
}

pub const ClassImportBuilder = struct {
    arena: Allocator,
    pool: *const TypePool,
    names: std.ArrayList([]const u8) = .empty,
    /// Insertion order is the emitted order; the set only answers membership.
    seen: std.hash_map.String(void) = .empty,
    native: bool = false,
    interface: bool = false,
    enums: bool = false,
    lazy: bool = false,
    signal: bool = false,
    construct: bool = false,
    ownership: bool = false,
    variant_args: bool = false,

    pub fn accountTypeUse(self: *ClassImportBuilder, type_use: plan.TypeUse) !void {
        const resolved = self.pool.resolved(type_use.type_id);
        self.native = self.native or resolved.import_native;
        self.interface = self.interface or resolved.import_interface;
        self.enums = self.enums or resolved.import_enums;
        if (resolved.import_class) |name| try self.accountName(name);
    }

    pub fn accountName(self: *ClassImportBuilder, name: []const u8) !void {
        const entry = try self.seen.getOrPut(self.arena, name);
        if (entry.found_existing) return;
        try self.names.append(self.arena, name);
    }

    pub fn finish(
        self: *ClassImportBuilder,
        resolver: *const TypeResolver,
        api_type: ?[]const u8,
        owner: []const u8,
    ) !plan.ClassImports {
        const entries = try self.arena.alloc(plan.ClassImport, self.names.items.len);
        for (self.names.items, 0..) |name, index| {
            const path = try resolver.classImportPath(self.arena, api_type, name) orelse {
                diagnostics.note("class {s}: import `{s}` is not a declared class", .{ owner, name });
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
            .enums = self.enums,
            .lazy = self.lazy,
            .signal = self.signal,
            .construct = self.construct,
            .ownership = self.ownership,
            .variant_args = self.variant_args,
        };
    }
};

fn classTypeUse(
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    raw: []const u8,
    position: type_resolver.TypePosition,
    semantic_id: SemanticTypeId,
    meta: ?[]const u8,
) !plan.TypeUse {
    const projected = try project.projectClassTypeUse(pool, resolver, .class_file, raw, position, semantic_id);
    return typeUseFromProjected(projected, abi.scalar(raw, meta, real_name));
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const diagnostics = @import("../diagnostics.zig");
const abi = @import("abi.zig");
const class_path = @import("class_path.zig");
const lowered = @import("lowered.zig");
const model = @import("Api.zig");
const names = @import("names.zig");

const plan = @import("plan.zig");

const type_pool = @import("types/pool.zig");
const TypePool = type_pool.TypePool;
const project = @import("types/project.zig");
const type_resolver = @import("types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const semantic_types = @import("types/semantic.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
