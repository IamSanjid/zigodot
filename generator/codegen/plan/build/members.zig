pub const ProjectionCache = struct {
    class_arguments: std.AutoHashMapUnmanaged(usize, []const ClassArgument) = .empty,
    signal_arguments: std.AutoHashMapUnmanaged(usize, []const ClassSignalArgument) = .empty,
    class_returns: std.AutoHashMapUnmanaged(usize, *const ClassReturn) = .empty,
    virtual_returns: std.AutoHashMapUnmanaged(usize, *const TypeUse) = .empty,
};

pub fn projectClassMethods(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    shared_classes: []const lowered.Class,
    class_index: usize,
    cache: *ProjectionCache,
) ![]const ClassMethod {
    const class = shared_classes[class_index];
    const methods = try arena.alloc(ClassMethod, class.methods.len);
    for (class.methods, 0..) |_, method_index| {
        methods[method_index] = try projectClassMethod(
            arena,
            pool,
            resolver,
            real_name,
            &class.methods[method_index],
            cache,
        );
    }
    return methods;
}

pub fn buildMethodExposures(
    arena: Allocator,
    resolver: *TypeResolver,
    info: *const type_resolver.Info,
    shared_classes: []const lowered.Class,
    class_index: usize,
    classes: []const Class,
) ![]const ClassMethodExposure {
    const class = shared_classes[class_index];
    const exposures = try arena.alloc(ClassMethodExposure, class.inherited.methods.len);
    for (class.inherited.methods, 0..) |ref, index| {
        const owner = lowered.exposedOwner(shared_classes, &class, ref);
        const owner_class_index = class.ancestor_indices[ref.ancestor_index];
        const owner_method = classes[owner_class_index].methods[ref.member_index];
        const wrapper_zig: ?[]const u8 = if (owner_method.is_virtual)
            try inheritedVirtualName(resolver, class, ref, owner_method.name)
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
            .owner_has_docs = docs.hasText(owner_method.description),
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

fn projectClassMethod(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    method: *const lowered.ClassMethod,
    cache: *ProjectionCache,
) !ClassMethod {
    const arguments = try projectClassArguments(arena, cache, pool, resolver, real_name, method.arguments);

    const returns = try projectClassReturn(arena, cache, pool, resolver, real_name, method);

    var options: ?ClassOptions = null;
    var options_name: ?[]const u8 = null;
    if (!method.is_virtual and !method.is_vararg and
        lowered.classMethodArgumentsHaveDefault(method.arguments))
    {
        options_name = try names.methodOptionsName(arena, method.name);
        options = .{
            .fields = try buildOptionFields(arena, pool, resolver, real_name, method.arguments),
        };
    }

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
        .options = options,
        .options_name = options_name,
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
) !*const ClassReturn {
    const key = @intFromPtr(method);
    if (cache.class_returns.get(key)) |planned| return planned;
    const return_type_use = try resolveClassTypeUse(
        pool,
        resolver,
        real_name,
        method.returns.type,
        .return_value,
        method.returns.semantic_id,
        method.returns.meta,
    );
    const returns = try arena.create(ClassReturn);
    returns.* = .{ .type_use = return_type_use };
    const resolved_return = pool.resolved(return_type_use.type_id);
    switch (resolved_return.ref) {
        .class_ptr => |class_ref| if (resolver.isRefCountedClass(class_ref.name)) {
            returns.is_refcounted_class = true;
            returns.ref_class = resolver.zigClassName(class_ref.name);
        },
        else => {},
    }
    try cache.class_returns.put(arena, key, returns);
    return returns;
}

fn inheritedVirtualName(
    resolver: *TypeResolver,
    class: lowered.Class,
    ref: lowered.InheritedRef,
    raw_name: []const u8,
) ![]const u8 {
    const ancestor_name = class.ancestors[ref.ancestor_index];
    const base = resolver.classInfo(ancestor_name) orelse {
        plan_verify.report(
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

pub fn projectClassSignals(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    shared_classes: []const lowered.Class,
    class_index: usize,
    cache: *ProjectionCache,
) ![]const ClassSignal {
    const class = shared_classes[class_index];
    const signals = try arena.alloc(ClassSignal, class.signals.len);
    for (class.signals, 0..) |signal, index| {
        signals[index] = try buildClassSignal(arena, pool, resolver, real_name, signal, cache);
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
) !ClassSignal {
    const arguments = try projectClassSignalArguments(arena, cache, pool, resolver, real_name, shared.arguments);
    return .{
        .name = shared.name,
        .description = shared.description,
        .owner_has_docs = false,
        .zig_name = shared.zig_name,
        .arguments = arguments,
        .origin = .own,
    };
}

pub fn buildSignalExposures(
    arena: Allocator,
    shared_classes: []const lowered.Class,
    class_index: usize,
    classes: []const Class,
) ![]const ClassSignalExposure {
    const class = shared_classes[class_index];
    const exposures = try arena.alloc(ClassSignalExposure, class.inherited.signals.len);
    for (class.inherited.signals, 0..) |ref, index| {
        const owner_class_index = class.ancestor_indices[ref.ancestor_index];
        const owner_signal = classes[owner_class_index].signals[ref.member_index];
        exposures[index] = .{
            .ancestor_index = ref.ancestor_index,
            .owner_class_index = owner_class_index,
            .member_index = ref.member_index,
            .owner_has_docs = docs.hasText(owner_signal.description),
        };
    }
    return exposures;
}

fn projectClassSignalArguments(
    arena: Allocator,
    cache: *ProjectionCache,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    decls: []const lowered.ClassSignalArgument,
) ![]const ClassSignalArgument {
    const key = @intFromPtr(decls.ptr);
    if (cache.signal_arguments.get(key)) |planned| return planned;
    const arguments = try arena.alloc(ClassSignalArgument, decls.len);
    for (decls, 0..) |argument, index| {
        const type_use = try resolveSignalTypeUse(
            pool,
            resolver,
            real_name,
            argument.type,
            argument.semantic_id,
            argument.meta,
        );
        arguments[index] = .{
            .name = argument.name,
            .type = argument.type,
            .type_use = type_use,
            .borrowed_object = pool.resolved(type_use.type_id).ref.isClassPtr(),
        };
    }
    try cache.signal_arguments.put(arena, key, arguments);
    return arguments;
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
    const class = shared_classes[class_index];
    _ = info;
    const planned = try arena.alloc(ClassVirtual, class.virtuals.len);
    for (class.virtuals, 0..) |_, virtual_index| {
        planned[virtual_index] = try projectClassVirtual(
            arena,
            pool,
            resolver,
            real_name,
            &class.virtuals[virtual_index],
            cache,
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
) !ClassVirtual {
    const arguments = try projectClassArguments(arena, cache, pool, resolver, real_name, entry.arguments);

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
        .owner_zig_name = null,
        .declaring_zig_name = null,
    };
}

pub fn buildVirtualExposures(
    arena: Allocator,
    resolver: *TypeResolver,
    info: *const type_resolver.Info,
    shared_classes: []const lowered.Class,
    class_index: usize,
    classes: []const Class,
) ![]const ClassVirtualExposure {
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
            .owner_zig_name = try baseVirtualName(resolver, info, class, owner_virtual.name),
            .declaring_zig_name = try inheritedVirtualName(resolver, class, ref, owner_virtual.name),
            .owner_has_docs = docs.hasText(owner_virtual.description),
        };
    }
    return exposures;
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
    returns.* = try resolveClassTypeUse(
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

fn projectClassArguments(
    arena: Allocator,
    cache: *ProjectionCache,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    decls: []const lowered.ClassMethodArgument,
) ![]const ClassArgument {
    const key = @intFromPtr(decls.ptr);
    if (cache.class_arguments.get(key)) |planned| return planned;
    const arguments = try arena.alloc(ClassArgument, decls.len);
    for (decls, 0..) |argument, index| {
        arguments[index] = .{
            .name = argument.name,
            .zig_name = try names.argName(arena, argument.name, 0),
            .member_name = try names.memberName(arena, argument.name),
            .actual_name = try names.actualName(arena, argument.name),
            .type = argument.type,
            .default_value = argument.default_value,
            .type_use = try resolveClassTypeUse(
                pool,
                resolver,
                real_name,
                argument.type,
                .argument,
                argument.semantic_id,
                argument.meta,
            ),
        };
    }
    try cache.class_arguments.put(arena, key, arguments);
    return arguments;
}

fn baseVirtualName(
    resolver: *TypeResolver,
    info: *const type_resolver.Info,
    class: lowered.Class,
    raw_name: []const u8,
) ![]const u8 {
    const base = resolver.baseInfo(info) orelse {
        plan_verify.report(
            "Class {s}: inherited virtual `{s}` has no base class to alias",
            .{ class.name, raw_name },
        );
        return error.MissingAncestorClass;
    };
    return base.virtualName(raw_name);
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
const type_mapping = @import("../../type_mapping.zig");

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

const plan_defaults = @import("defaults.zig");
const resolveSignalTypeUse = plan_defaults.resolveSignalTypeUse;
const resolveClassTypeUse = plan_defaults.resolveClassTypeUse;
