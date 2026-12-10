pub const ProjectionCache = struct {
    class_arguments: std.AutoHashMapUnmanaged(usize, []const ClassArgument) = .empty,
    signal_arguments: std.AutoHashMapUnmanaged(usize, []const ClassSignalArgument) = .empty,
    class_returns: std.AutoHashMapUnmanaged(usize, *const ClassReturn) = .empty,
    virtual_returns: std.AutoHashMapUnmanaged(usize, *const TypeUse) = .empty,
    /// Engine method name -> camelCase spelling. The same ancestor methods are
    /// projected for every derived class, so convert each raw name once.
    camel_names: std.StringHashMapUnmanaged([]const u8) = .empty,
};

pub fn projectClassSignals(
    arena: Allocator,
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
    real_name: []const u8,
    info: *const type_resolver.Info,
    shared_classes: []const lowered.Class,
    class_index: usize,
    cache: *ProjectionCache,
) ![]const ClassSignal {
    const class = shared_classes[class_index];
    const signals = try arena.alloc(ClassSignal, class.signals.len);
    for (class.signals, 0..) |signal, index| {
        signals[index] = try buildClassSignal(arena, types, resolver, real_name, info, signal, cache);
    }
    return signals;
}

fn buildClassSignal(
    arena: Allocator,
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
    real_name: []const u8,
    info: *const type_resolver.Info,
    shared: lowered.ClassSignal,
    cache: *ProjectionCache,
) !ClassSignal {
    const arguments = try projectClassSignalArguments(arena, cache, types, resolver, real_name, shared.arguments);
    return .{
        .name = shared.name,
        .zig_name = shared.zig_name,
        .description = shared.description,
        .owner_has_docs = false,
        .class_name = info.class.name,
        .is_object = std.mem.eql(u8, info.class.name, "Object"),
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
    const is_object = std.mem.eql(u8, class.name, "Object");
    for (class.inherited.signals, 0..) |ref, index| {
        const owner_class_index = class.ancestor_indices[ref.ancestor_index];
        const owner_signal = classes[owner_class_index].signals[ref.member_index];
        exposures[index] = .{
            .ancestor_index = ref.ancestor_index,
            .owner_class_index = owner_class_index,
            .member_index = ref.member_index,
            .owner_has_docs = docs.hasText(owner_signal.description),
            .class_name = class.name,
            .is_object = is_object,
        };
    }
    return exposures;
}

fn projectClassSignalArguments(
    arena: Allocator,
    cache: *ProjectionCache,
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
    real_name: []const u8,
    decls: []const lowered.ClassSignalArgument,
) ![]const ClassSignalArgument {
    const key = @intFromPtr(decls.ptr);
    if (cache.signal_arguments.get(key)) |planned| return planned;
    const arguments = try arena.alloc(ClassSignalArgument, decls.len);
    for (decls, 0..) |argument, index| {
        arguments[index] = .{
            .name = argument.name,
            .member_name = try names.memberName(arena, argument.name),
            .type = argument.type,
            .type_use = try resolveTypeUse(
                types,
                resolver,
                real_name,
                argument.type,
                .argument,
                argument.semantic_id,
                argument.meta,
                .class_file,
            ),
        };
    }
    try cache.signal_arguments.put(arena, key, arguments);
    return arguments;
}

pub fn projectClassVirtuals(
    arena: Allocator,
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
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
            types,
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
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
    real_name: []const u8,
    entry: *const lowered.ClassVirtual,
    cache: *ProjectionCache,
) !ClassVirtual {
    const arguments = try projectClassArguments(arena, cache, types, resolver, real_name, entry.arguments);

    return .{
        .name = entry.name,
        .zig_name = entry.zig_name,
        .description = entry.description,
        .owner_has_docs = false,
        .required = entry.required,
        .hash = entry.hash,
        .is_static = entry.is_static,
        .is_const = entry.is_const,
        .return_raw = entry.returns.type,
        .arguments = arguments,
        .returns = try projectClassVirtualReturn(arena, cache, types, resolver, real_name, entry),
        .origin = .own,
        .declaring_zig_name = null,
    };
}

pub fn buildVirtualExposures(
    arena: Allocator,
    resolver: *type_resolver.TypeResolver,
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
            .declaring_zig_name = try inheritedVirtualName(resolver, class, ref, owner_virtual.name),
            .owner_has_docs = docs.hasText(owner_virtual.description),
        };
    }
    return exposures;
}

fn projectClassVirtualReturn(
    arena: Allocator,
    cache: *ProjectionCache,
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
    real_name: []const u8,
    entry: *const lowered.ClassVirtual,
) !*const TypeUse {
    const key = @intFromPtr(entry);
    if (cache.virtual_returns.get(key)) |planned| return planned;
    const returns = try arena.create(TypeUse);
    returns.* = try resolveTypeUse(
        types,
        resolver,
        real_name,
        entry.returns.type,
        .return_value,
        entry.returns.semantic_id,
        entry.returns.meta,
        .class_file,
    );
    try cache.virtual_returns.put(arena, key, returns);
    return returns;
}

fn projectClassArguments(
    arena: Allocator,
    cache: *ProjectionCache,
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
    real_name: []const u8,
    decls: []const lowered.ClassMethodArgument,
) ![]const ClassArgument {
    const key = @intFromPtr(decls.ptr);
    if (cache.class_arguments.get(key)) |planned| return planned;
    const arguments = try arena.alloc(ClassArgument, decls.len);
    for (decls, 0..) |argument, index| {
        const type_use = try resolveTypeUse(
            types,
            resolver,
            real_name,
            argument.type,
            .argument,
            argument.semantic_id,
            argument.meta,
            .class_file,
        );
        var default = buildDefault(argument.type, argument.default_value);
        if (default) |*planned| {
            if (planned.inline_default) {
                planned.inline_zig = try renderInlineDefault(
                    arena,
                    .class_file,
                    types,
                    argument.type,
                    planned.*,
                    type_use,
                    .of(.class, real_name),
                );
            }
        }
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

pub fn projectClassMethods(
    arena: Allocator,
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
    real_name: []const u8,
    shared_classes: []const lowered.Class,
    class_index: usize,
    cache: *ProjectionCache,
) ![]const ClassMethod {
    const class = shared_classes[class_index];
    const planned = try arena.alloc(ClassMethod, class.methods.len);
    for (class.methods, 0..) |_, method_index| {
        planned[method_index] = try projectClassMethod(
            arena,
            types,
            resolver,
            real_name,
            &class.methods[method_index],
            cache,
        );
    }
    return planned;
}

pub fn buildMethodExposures(
    arena: Allocator,
    resolver: *type_resolver.TypeResolver,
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
        const wrapper_name: ?[]const u8 = if (owner_method.is_virtual)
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
                .class_name = doc_owner,
                .wrapper_name = wrapper_name,
                .doc_owner = doc_owner,
                .doc_symbol = wrapper_name orelse try names.methodName(arena, owner_method.name),
            } },
        };
    }
    return exposures;
}

fn projectClassMethod(
    arena: Allocator,
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
    real_name: []const u8,
    method: *const lowered.ClassMethod,
    cache: *ProjectionCache,
) !ClassMethod {
    const arguments = try projectClassArguments(arena, cache, types, resolver, real_name, method.arguments);

    const returns = try projectClassReturn(arena, cache, types, resolver, real_name, method);
    if (method.is_vararg) {
        try verifyVarargMethod(types, real_name, method.*, arguments, method.returns.type, returns.type_use);
    }
    const has_options = !method.is_virtual and !method.is_vararg and
        lowered.classMethodArgumentsHaveDefault(method.arguments);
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
        .hash_compatibility = method.hash_compatibility,
        .arguments = arguments,
        .returns = returns,
        .has_options = has_options,
        .options_name = if (has_options) try names.methodOptionsName(arena, method.name) else null,
        .origin = .own,
    };
}

fn projectClassReturn(
    arena: Allocator,
    cache: *ProjectionCache,
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
    real_name: []const u8,
    method: *const lowered.ClassMethod,
) !*const ClassReturn {
    const key = @intFromPtr(method);
    if (cache.class_returns.get(key)) |planned| return planned;
    const raw_return = method.returns.type;
    const returns = try arena.create(ClassReturn);
    returns.* = .{
        .raw = raw_return,
        .type_use = try resolveResultTypeUse(
            types,
            resolver,
            real_name,
            raw_return,
            method.returns.semantic_id,
            method.returns.meta,
            .class_file,
        ),
        .is_refcounted_class = resolver.isRefCountedClass(raw_return),
    };
    try cache.class_returns.put(arena, key, returns);
    return returns;
}

fn verifyVarargMethod(
    types: *const TypePool,
    class_name: []const u8,
    method: lowered.ClassMethod,
    arguments: []const ClassArgument,
    raw_return: []const u8,
    returns: TypeUse,
) !void {
    for (arguments) |argument| {
        const resolved = types.resolved(argument.type_use.type_id);
        if (!variant_support.supportsFixedArgument(resolved)) {
            diag.reportWith(
                .unsupported_vararg,
                .{ .input = .extension_api_json, .declaration = .{ .kind = .class, .name = class_name }, .spelling = argument.type },
                .err,
                "Unsupported raw Variant fixed argument type `{s}` in {s}.{s}",
                .{ argument.type, class_name, method.name },
            );
            return error.UnsupportedVarargFixedArgument;
        }
        switch (resolved.ref) {
            .class_ptr => |class_ref| if (class_ref.nullable) {
                diag.reportWith(
                    .unsupported_vararg,
                    .{ .input = .extension_api_json, .declaration = .{ .kind = .class, .name = class_name }, .spelling = resolved.zig },
                    .err,
                    "Vararg class argument `{s}` has unexpected type `{s}`",
                    .{ argument.name, resolved.zig },
                );
                return error.UnsupportedVarargClassArgument;
            },
            else => {},
        }
    }
    const resolved_return = types.resolved(returns.type_id);
    const supported_return = switch (resolved_return.ref) {
        .void, .variant, .enum_ref => true,
        else => false,
    };
    if (!supported_return) {
        diag.reportWith(
            .unsupported_vararg,
            .{ .input = .extension_api_json, .declaration = .{ .kind = .class, .name = class_name }, .spelling = raw_return },
            .err,
            "Unsupported vararg return type `{s}` for {s}.{s}",
            .{ raw_return, class_name, method.name },
        );
        return error.UnsupportedVarargReturn;
    }
}

fn inheritedVirtualName(
    resolver: *type_resolver.TypeResolver,
    class: lowered.Class,
    ref: lowered.InheritedRef,
    raw_name: []const u8,
) ![]const u8 {
    const ancestor_name = class.ancestors[ref.ancestor_index];
    const base = resolver.classInfo(ancestor_name) orelse {
        plan_verify.report(
            "Class {s}: virtual forwarder ancestor `{s}` is not a resolver class",
            .{ class.name, ancestor_name },
        );
        return error.MissingAncestorClass;
    };
    return base.virtualName(raw_name);
}

pub fn buildMethod(
    arena: Allocator,
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
    real_name: []const u8,
    class_name: []const u8,
    shared: lowered.BuiltinMethod,
) !Method {
    const arguments = try buildArguments(arena, types, resolver, real_name, shared.arguments);
    const returns = try projectResultTypeUse(types, resolver, real_name, shared.returns);
    const has_options = !shared.is_vararg and lowered.argumentsHaveDefault(shared.arguments);
    if (!shared.is_vararg) {
        return .{
            .name = shared.name,
            .description = shared.description,
            .is_vararg = shared.is_vararg,
            .is_const = shared.is_const,
            .is_static = shared.is_static,
            .hash = shared.hash,
            .hash_compatibility = shared.hash_compatibility,
            .arguments = arguments,
            .returns = returns,
            .has_options = has_options,
        };
    }

    for (arguments) |argument| {
        if (!variant_support.supportsFixedArgument(types.resolved(argument.type_use.type_id))) {
            diag.reportWith(
                .unsupported_vararg,
                .{ .input = .extension_api_json, .declaration = .{ .kind = .builtin, .name = class_name }, .spelling = argument.type },
                .err,
                "Unsupported raw Variant fixed argument type `{s}` in {s}.{s}",
                .{ argument.type, class_name, shared.name },
            );
            return error.UnsupportedVarargFixedArgument;
        }
    }
    const vararg_return = varargReturn(types, returns) orelse {
        diag.reportWith(
            .unsupported_vararg,
            .{ .input = .extension_api_json, .declaration = .{ .kind = .builtin, .name = class_name }, .spelling = shared.returns.raw },
            .err,
            "Unsupported vararg return type `{s}` for builtin {s}.{s}",
            .{ shared.returns.raw, class_name, shared.name },
        );
        return error.UnsupportedVarargReturn;
    };
    return .{
        .name = shared.name,
        .description = shared.description,
        .is_vararg = shared.is_vararg,
        .is_const = shared.is_const,
        .is_static = shared.is_static,
        .hash = shared.hash,
        .hash_compatibility = shared.hash_compatibility,
        .arguments = arguments,
        .returns = returns,
        .has_options = has_options,
        .vararg_return = vararg_return,
    };
}

pub fn buildArguments(
    arena: Allocator,
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
    real_name: []const u8,
    shared: []const lowered.BuiltinArgument,
) ![]const Argument {
    const arguments = try arena.alloc(Argument, shared.len);
    for (shared, 0..) |argument, index| {
        const type_use = try projectSignatureTypeUse(
            types,
            resolver,
            real_name,
            argument.type_use,
            argument.meta,
        );
        var default = buildBuiltinDefault(argument);
        if (default) |*planned| {
            if (planned.inline_default) {
                planned.inline_zig = try renderInlineDefault(
                    arena,
                    .builtin_file,
                    types,
                    argument.type,
                    planned.*,
                    type_use,
                    .of(.builtin, real_name),
                );
            }
        }
        arguments[index] = .{
            .name = argument.name,
            .type = argument.type,
            .type_use = type_use,
            .default = default,
        };
    }
    return arguments;
}

pub fn varargReturn(types: *const TypePool, returns: TypeUse) ?VarargReturn {
    const resolved = types.resolved(returns.type_id);
    if (resolved.ref.isVoid()) return .void;
    if (resolved.ref.isVariant()) return .variant;
    if (resolved.ref.builtinName()) |name| {
        if (std.mem.eql(u8, name, "Callable")) return .callable;
    }
    return null;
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
const type_resolver = @import("../../../model/types/resolver.zig");
const Options = @import("../../Options.zig");
const default_emit = @import("../../default_emit.zig");
const variant_support = @import("../../variant_support.zig");

const shared_build = @import("../imports.zig");
const ClassImportBuilder = shared_build.ClassImportBuilder;
const accountClassImports = shared_build.accountClassImports;
const accountImports = shared_build.accountImports;
const classifyResultInit = plan_mod.classifyResultInit;
const containsName = shared_build.containsName;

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

const plan_defaults = @import("defaults.zig");
const buildDefault = plan_defaults.buildDefault;
const renderInlineDefault = plan_defaults.renderInlineDefault;
const buildBuiltinDefault = plan_defaults.buildBuiltinDefault;
const resolveTypeUse = plan_defaults.resolveTypeUse;
const resolveResultTypeUse = plan_defaults.resolveResultTypeUse;
const projectSignatureTypeUse = plan_defaults.projectSignatureTypeUse;
const projectResultTypeUse = plan_defaults.projectResultTypeUse;
