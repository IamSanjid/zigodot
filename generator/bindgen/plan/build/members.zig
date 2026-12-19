pub fn projectClassSignals(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    info: *const type_resolver.Info,
    shared_classes: []const lowered.Class,
    class_index: usize,
    cache: *ProjectionCache,
) ![]const plan.ClassSignal {
    const signals = try plan_build.projectClassSignals(arena, pool, resolver, real_name, shared_classes, class_index, cache, hooks);
    for (signals) |*signal| {
        signal.class_name = info.class.name;
        signal.is_object = std.mem.eql(u8, info.class.name, "Object");
    }
    return signals;
}

pub fn buildSignalExposures(
    arena: Allocator,
    shared_classes: []const lowered.Class,
    class_index: usize,
    classes: []const plan.Class,
) ![]const plan.ClassSignalExposure {
    const exposures = try plan_build.buildSignalExposures(arena, shared_classes, class_index, classes);
    const class = shared_classes[class_index];
    for (exposures) |*exposure| {
        exposure.class_name = class.name;
        exposure.is_object = std.mem.eql(u8, class.name, "Object");
    }
    return exposures;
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
) ![]const plan.ClassVirtual {
    _ = info;
    const planned = try plan_build.projectClassVirtuals(arena, pool, resolver, real_name, shared_classes, class_index, cache, hooks);
    for (planned, shared_classes[class_index].virtuals) |*virtual, entry| {
        virtual.return_raw = entry.returns.type;
    }
    return planned;
}

pub fn buildVirtualExposures(
    arena: Allocator,
    resolver: *TypeResolver,
    info: *const type_resolver.Info,
    shared_classes: []const lowered.Class,
    class_index: usize,
    classes: []const plan.Class,
) ![]const plan.ClassVirtualExposure {
    return plan_build.buildVirtualExposures(arena, resolver, info, shared_classes, class_index, classes, hooks);
}

pub fn projectClassMethods(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    shared_classes: []const lowered.Class,
    class_index: usize,
    cache: *ProjectionCache,
) ![]const plan.ClassMethod {
    const planned = try plan_build.projectClassMethods(arena, pool, resolver, real_name, shared_classes, class_index, cache, hooks);
    for (planned, shared_classes[class_index].methods) |*method, shared_method| {
        method.hash_compatibility = shared_method.hash_compatibility;
        const has_options = !shared_method.is_virtual and !shared_method.is_vararg and
            lowered.classMethodArgumentsHaveDefault(shared_method.arguments);
        method.options_name = if (has_options) try names.methodOptionsName(arena, shared_method.name) else null;
        if (shared_method.is_vararg) {
            try verifyVarargMethod(pool, real_name, shared_method, method.arguments, shared_method.returns.type, method.returns.type_use);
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
    classes: []const plan.Class,
) ![]const plan.ClassMethodExposure {
    return plan_build.buildMethodExposures(arena, resolver, info, shared_classes, class_index, classes, hooks);
}

fn fillSignalArgument(
    arena: Allocator,
    pool: *TypePool,
    argument: *plan.ClassSignalArgument,
    shared: lowered.ClassSignalArgument,
) !void {
    _ = pool;
    argument.member_name = try names.memberName(arena, shared.name);
}

fn fillClassReturn(
    pool: *TypePool,
    resolver: *TypeResolver,
    returns: *plan.ClassReturn,
    method: *const lowered.ClassMethod,
) void {
    _ = pool;
    returns.raw = method.returns.type;
    returns.is_refcounted_class = resolver.isRefCountedClass(method.returns.type);
}

fn verifyVarargMethod(
    pool: *const TypePool,
    class_name: []const u8,
    method: lowered.ClassMethod,
    arguments: []const plan.ClassArgument,
    raw_return: []const u8,
    returns: plan.TypeUse,
) !void {
    for (arguments) |argument| {
        const resolved = pool.resolved(argument.type_use.type_id);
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
    const resolved_return = pool.resolved(returns.type_id);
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
    resolver: *TypeResolver,
    class: lowered.Class,
    ref: lowered.InheritedRef,
    raw_name: []const u8,
) ![]const u8 {
    const ancestor_name = class.ancestors[ref.ancestor_index];
    const base = resolver.classInfo(ancestor_name) orelse {
        common_verify.report(
            "Class {s}: virtual forwarder ancestor `{s}` is not a resolver class",
            .{ class.name, ancestor_name },
        );
        return error.MissingAncestorClass;
    };
    return base.virtualName(raw_name);
}

pub fn buildMethod(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    class_name: []const u8,
    shared: lowered.BuiltinMethod,
) !plan.Method {
    const arguments = try buildArguments(arena, pool, resolver, real_name, shared.arguments);
    const returns = try projectResultTypeUse(pool, resolver, real_name, shared.returns);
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
        if (!variant_support.supportsFixedArgument(pool.resolved(argument.type_use.type_id))) {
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
    const vararg_return = varargReturn(pool, returns) orelse {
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
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    shared: []const lowered.BuiltinArgument,
) ![]const plan.Argument {
    const arguments = try arena.alloc(plan.Argument, shared.len);
    for (shared, 0..) |argument, index| {
        const type_use = try projectSignatureTypeUse(
            pool,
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
                    pool,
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

pub fn varargReturn(pool: *const TypePool, returns: plan.TypeUse) ?plan.VarargReturn {
    const resolved = pool.resolved(returns.type_id);
    if (resolved.ref.isVoid()) return .void;
    if (resolved.ref.isVariant()) return .variant;
    if (resolved.ref.builtinName()) |name| {
        if (std.mem.eql(u8, name, "Callable")) return .callable;
    }
    return null;
}

const std = @import("std");
const Allocator = std.mem.Allocator;

const diag = @import("../../../diagnostics.zig");
const lowered = @import("../../../model/lowered.zig");
const names = @import("../../../model/names.zig");
const plan_build = @import("../../../model/plan_build.zig");
const common_verify = @import("../../../model/verify/common.zig");
const type_pool = @import("../../../model/types/pool.zig");
const TypePool = type_pool.TypePool;
const type_resolver = @import("../../../model/types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const variant_support = @import("../../variant_support.zig");

const plan = @import("../../../model/plan.zig");
const ProjectionCache = plan_build.ProjectionCache;
const result_init = @import("../result_init.zig");
const classifyResultInit = result_init.classifyResultInit;

const plan_defaults = @import("defaults.zig");
const classArgumentDefault = plan_defaults.classArgumentDefault;
const renderInlineDefault = plan_defaults.renderInlineDefault;
const buildBuiltinDefault = plan_defaults.buildBuiltinDefault;
const projectSignatureTypeUse = plan_defaults.projectSignatureTypeUse;
const projectResultTypeUse = plan_defaults.projectResultTypeUse;

const hooks: plan_build.Hooks = .{
    .inherited_virtual_name = inheritedVirtualName,
    .build_argument_default = classArgumentDefault,
    .classify_result_init = classifyResultInit,
    .fill_return = fillClassReturn,
    .fill_signal_argument = fillSignalArgument,
};
