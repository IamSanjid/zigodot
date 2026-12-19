pub fn buildDefault(argument_type: []const u8, default_value: ?[]const u8) ?plan.Default {
    const value = default_value orelse return null;
    const parsed = defaults.parseDefault(argument_type, value);
    return .{
        .value = value,
        .parsed = parsed,
        .inline_default = defaults.inlineEligible(parsed),
        .needs_deinit = defaults.needsDeinit(argument_type, parsed),
        .empty_constructor = defaults.isEmptyConstructor(parsed),
    };
}

pub fn classArgumentDefault(
    arena: Allocator,
    pool: *const TypePool,
    real_name: []const u8,
    argument: lowered.ClassMethodArgument,
    type_use: plan.TypeUse,
) !?plan.Default {
    var default = buildDefault(argument.type, argument.default_value);
    if (default) |*planned| {
        if (planned.inline_default) {
            planned.inline_zig = try renderInlineDefault(
                arena,
                .class_file,
                pool,
                argument.type,
                planned.*,
                type_use,
                .of(.class, real_name),
            );
        }
    }
    return default;
}

pub const DefaultFileKind = enum { class_file, builtin_file };

pub fn renderInlineDefault(
    arena: Allocator,
    comptime context: DefaultFileKind,
    pool: *const TypePool,
    raw_type: []const u8,
    default: plan.Default,
    type_use: plan.TypeUse,
    owner: diag.Provenance,
) ![]const u8 {
    var buffer: std.Io.Writer.Allocating = .init(arena);
    const rendered = switch (context) {
        .class_file => try default_emit.writeClassDefault(&buffer.writer, pool, default, type_use),
        .builtin_file => try default_emit.writeBuiltinDefault(&buffer.writer, pool, default, type_use),
    };
    if (!rendered) {
        diag.reportWith(
            .unsupported_inline_default,
            .{
                .input = owner.input,
                .declaration = owner.declaration,
                .spelling = raw_type,
            },
            .err,
            "Unsupported inline default `{s}` of type `{s}` in planned {s}",
            .{ default.value, raw_type, @tagName(context) },
        );
        return error.UnsupportedInlineDefault;
    }
    return try arena.dupe(u8, buffer.written());
}

pub fn projectSignatureTypeUse(
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    use: lowered.BuiltinTypeUse,
    meta: ?[]const u8,
) !plan.TypeUse {
    const projected = try project.projectBuiltinTypeUse(pool, resolver, .builtin_file, use);
    return plan_build.typeUseFromProjected(projected, abi.scalar(use.raw, meta, real_name));
}

pub fn projectResultTypeUse(
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    use: lowered.BuiltinTypeUse,
) !plan.TypeUse {
    var type_use = try projectSignatureTypeUse(pool, resolver, real_name, use, null);
    type_use.result_init = classifyResultInit(pool.resolved(type_use.type_id));
    return type_use;
}

pub fn buildBuiltinDefault(argument: lowered.BuiltinArgument) ?plan.Default {
    const value = argument.default_value orelse return null;
    const parsed = defaults.parseDefault(argument.type, value);
    return .{
        .value = value,
        .parsed = parsed,
        .inline_default = defaults.inlineEligible(parsed),
        .needs_deinit = defaults.needsDeinit(argument.type, parsed),
        .empty_constructor = defaults.isEmptyConstructor(parsed),
    };
}

const std = @import("std");
const Allocator = std.mem.Allocator;

const diag = @import("../../../diagnostics.zig");
const abi = @import("../../../model/abi.zig");
const defaults = @import("../../../model/defaults.zig");
const lowered = @import("../../../model/lowered.zig");
const plan_build = @import("../../../model/plan_build.zig");
const type_pool = @import("../../../model/types/pool.zig");
const TypePool = type_pool.TypePool;
const project = @import("../../../model/types/project.zig");
const type_resolver = @import("../../../model/types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const default_emit = @import("../../default_emit.zig");

const result_init = @import("../result_init.zig");
const classifyResultInit = result_init.classifyResultInit;

const plan = @import("../../../model/plan.zig");
