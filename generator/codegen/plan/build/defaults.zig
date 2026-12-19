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

pub fn resolveClassTypeUse(
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    raw: []const u8,
    position: type_resolver.TypePosition,
    semantic_id: SemanticTypeId,
    meta: ?[]const u8,
) !TypeUse {
    const projected = try project.projectClassTypeUse(pool, resolver, .class_file, raw, position, semantic_id);
    return model_plan_build.typeUseFromProjected(projected, abi.scalar(raw, meta, real_name));
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const emit = @import("../../../emit.zig");
const defaults_emit = emit.defaults;
const model = @import("../../../model.zig");
const abi = model.abi;
const defaults = model.defaults;
const model_plan_build = model.plan_build;
const semantic_types = model.types.semantic;
const SemanticTypeId = semantic_types.SemanticTypeId;
const type_pool = model.types.pool;
const TypePool = type_pool.TypePool;
const project = model.types.project;
const type_resolver = model.types.resolver;
const TypeResolver = type_resolver.TypeResolver;
const plan = model.plan;
const Default = plan.Default;
const TypeUse = plan.TypeUse;
