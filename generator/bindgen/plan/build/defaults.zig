pub fn buildDefault(argument_type: []const u8, default_value: ?[]const u8) ?Default {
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

pub const DefaultFileKind = enum { class_file, builtin_file };

pub fn renderInlineDefault(
    arena: Allocator,
    comptime context: DefaultFileKind,
    types: *const TypePool,
    raw_type: []const u8,
    default: Default,
    type_use: TypeUse,
    owner: diag.Provenance,
) ![]const u8 {
    var buffer: std.Io.Writer.Allocating = .init(arena);
    const rendered = switch (context) {
        .class_file => try default_emit.writeClassDefault(&buffer.writer, types, default, type_use),
        .builtin_file => try default_emit.writeBuiltinDefault(&buffer.writer, types, default, type_use),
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

pub fn resolveTypeUse(
    types: *TypePool,
    resolver: *const type_resolver.TypeResolver,
    real_name: []const u8,
    raw: []const u8,
    position: type_resolver.TypePosition,
    semantic_id: SemanticTypeId,
    meta: ?[]const u8,
    scope: type_resolver.Scope,
) !TypeUse {
    const projected = try lowered.projectClassTypeUse(types, resolver, scope, raw, position, semantic_id);
    return .{
        .type_id = projected.type_id,
        .semantic_id = projected.semantic_id,
        .scalar = abi.scalar(raw, meta, real_name),
        .is_enum = projected.is_enum,
        .is_bitfield = projected.is_bitfield,
        .bitfield_bits = projected.bitfield_bits,
    };
}

pub fn resolveResultTypeUse(
    types: *TypePool,
    resolver: *const type_resolver.TypeResolver,
    real_name: []const u8,
    raw: []const u8,
    semantic_id: SemanticTypeId,
    meta: ?[]const u8,
    scope: type_resolver.Scope,
) !TypeUse {
    var type_use = try resolveTypeUse(types, resolver, real_name, raw, .return_value, semantic_id, meta, scope);
    type_use.result_init = classifyResultInit(types.resolved(type_use.type_id));
    return type_use;
}

pub fn projectSignatureTypeUse(
    types: *TypePool,
    resolver: *const type_resolver.TypeResolver,
    real_name: []const u8,
    use: lowered.BuiltinTypeUse,
    meta: ?[]const u8,
) !TypeUse {
    const projected = try lowered.projectBuiltinTypeUse(types, resolver, .builtin_file, use);
    return .{
        .type_id = projected.type_id,
        .semantic_id = projected.semantic_id,
        .scalar = abi.scalar(use.raw, meta, real_name),
        .is_enum = projected.is_enum,
        .is_bitfield = projected.is_bitfield,
        .bitfield_bits = projected.bitfield_bits,
    };
}

pub fn projectResultTypeUse(
    types: *TypePool,
    resolver: *const type_resolver.TypeResolver,
    real_name: []const u8,
    use: lowered.BuiltinTypeUse,
) !TypeUse {
    var type_use = try projectSignatureTypeUse(types, resolver, real_name, use, null);
    type_use.result_init = classifyResultInit(types.resolved(type_use.type_id));
    return type_use;
}

pub fn buildBuiltinDefault(argument: lowered.BuiltinArgument) ?Default {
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

pub fn projectUtilityTypeUse(
    types: *TypePool,
    resolver: *const type_resolver.TypeResolver,
    shared: lowered.TypeUse,
) !TypeUse {
    const projected = try lowered.projectUtilityTypeUse(types, resolver, shared);
    return .{
        .type_id = projected.type_id,
        .semantic_id = projected.semantic_id,
        .scalar = projected.scalar,
        .is_enum = projected.is_enum,
        .is_bitfield = projected.is_bitfield,
        .bitfield_bits = projected.bitfield_bits,
    };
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
const lowered_verify = @import("../../../model/lowered_verify.zig");
const names = @import("../../../model/names.zig");
const option_fields = @import("../../../model/options.zig");
const plan_verify = @import("../../../model/plan_verify.zig");
const semantic_types = @import("../../../model/semantic_types.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const type_pool = @import("../../../model/type_pool.zig");
const TypeId = type_pool.TypeId;
const TypePool = type_pool.TypePool;
const type_ref = @import("../../../model/type_ref.zig");
const type_resolver = @import("../../../model/type_resolver.zig");
const Options = @import("../../Options.zig");
const default_emit = @import("../../default_emit.zig");
const variant_support = @import("../../variant_support.zig");

const shared_build = @import("../imports.zig");
const ClassImportBuilder = shared_build.ClassImportBuilder;
const accountClassImports = shared_build.accountClassImports;
const accountImports = shared_build.accountImports;
const classifyResultInit = plan_mod.classifyResultInit;
const containsName = shared_build.containsName;
const writeSingletonClassPath = shared_build.writeSingletonClassPath;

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
