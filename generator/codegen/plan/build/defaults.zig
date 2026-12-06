pub fn planDefault(
    arena: Allocator,
    pool: *const TypePool,
    type_use: TypeUse,
    raw_type: []const u8,
    value: []const u8,
) !Default {
    const parsed = defaults.parseDefault(raw_type, value);
    const inline_default = defaults.inlineEligible(parsed);
    var inline_zig: ?[]const u8 = null;
    if (inline_default) {
        var buffer: std.Io.Writer.Allocating = .init(arena);
        if (!try writeInlineDefaultLiteral(&buffer.writer, pool, type_use, parsed.?)) {
            return error.UnsupportedInlineDefault;
        }
        inline_zig = try arena.dupe(u8, buffer.written());
    }
    return .{ .value = value, .parsed = parsed, .inline_default = inline_default, .inline_zig = inline_zig };
}

fn writeInlineDefaultLiteral(
    writer: *Io.Writer,
    pool: *const TypePool,
    type_use: TypeUse,
    parsed: defaults.ParsedDefault,
) !bool {
    const resolved = pool.resolved(type_use.type_id);
    switch (parsed) {
        .math => |literal| {
            try defaults_emit.writeMathLiteral(writer, "builtins.", literal);
            return true;
        },
        .scalar => |scalar| {
            try writer.writeAll(scalar.spelling);
            return true;
        },
        .enum_backing => |backing| {
            switch (resolved.ref) {
                .enum_ref => |info| try defaults_emit.writeEnumLiteral(
                    writer,
                    resolved.zig,
                    info.bitfield,
                    info.bitfield_bits,
                    backing,
                ),
                else => return false,
            }
            return true;
        },
        else => return false,
    }
}

pub fn resolveSignalTypeUse(
    pool: *TypePool,
    resolver: *const TypeResolver,
    real_name: []const u8,
    raw: []const u8,
    semantic_id: SemanticTypeId,
    meta: ?[]const u8,
) !TypeUse {
    var type_use = try resolveClassTypeUse(pool, resolver, real_name, raw, .argument, semantic_id, meta);
    switch (pool.resolved(type_use.type_id).ref) {
        .floatValue => type_use.scalar = .{ .slot = .float64, .public_type = "f64" },
        else => {},
    }
    return type_use;
}

pub fn resolveClassTypeUse(
    pool: *TypePool,
    resolver: *const TypeResolver,
    real_name: []const u8,
    raw: []const u8,
    position: type_resolver.TypePosition,
    semantic_id: SemanticTypeId,
    meta: ?[]const u8,
) !TypeUse {
    const projected = try lowered.projectClassTypeUse(pool, resolver, .class_file, raw, position, semantic_id);
    return .{
        .type_id = projected.type_id,
        .semantic_id = projected.semantic_id,
        .scalar = abi.scalar(raw, meta, real_name),
        .is_enum = projected.is_enum,
        .is_bitfield = projected.is_bitfield,
        .bitfield_bits = projected.bitfield_bits,
    };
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
const lowered_verify = @import("../../../model/lowered_verify.zig");
const names = @import("../../../model/names.zig");
const option_fields = @import("../../../model/options.zig");
const plan_verify = @import("../../../model/plan_verify.zig");
const semantic_types = @import("../../../model/semantic_types.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const type_pool = @import("../../../model/type_pool.zig");
const TypePool = type_pool.TypePool;
const type_resolver = @import("../../../model/type_resolver.zig");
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
const writeSingletonClassPath = shared_build.writeSingletonClassPath;
