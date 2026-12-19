pub fn writeClassDefault(
    writer: *Io.Writer,
    types: *const TypePool,
    default: plan.Default,
    type_use: plan.TypeUse,
) !bool {
    const parsed = default.parsed;
    if (parsed) |facts| {
        switch (facts) {
            .math => |literal| {
                try defaults_emit.writeMathLiteral(writer, "builtins.", literal);
                return true;
            },
            .string => |literal| {
                try defaults_emit.writeStringLiteral(writer, "builtins.", literal);
                return true;
            },
            .node_path => |contents| {
                try defaults_emit.writeNodePathLiteral(writer, "builtins.", contents);
                return true;
            },
            .variant_null, .variant_integer => {
                _ = try defaults_emit.writeVariantLiteral(writer, "builtins.", parsed, "dispatcher");
                return true;
            },
            .empty_array, .empty_dictionary => {
                _ = try defaults_emit.writeEmptyContainer(writer, "builtins.", parsed);
                return true;
            },
            .typed_array_empty => {
                try writer.writeAll("builtins.Array.init(dispatcher)");
                return true;
            },
            else => {},
        }
    }
    const resolved = types.resolved(type_use.type_id);
    switch (resolved.ref) {
        .enum_ref => |info| {
            const backing = defaults.spelling(parsed) orelse default.value;
            if (info.bitfield) {
                try writer.writeAll("@as(");
                try writer.writeAll(resolved.zig);
                try writer.print(", @bitCast(@as(u{d}, ", .{info.bitfield_bits});
                try writer.writeAll(backing);
                try writer.writeAll(")))");
            } else {
                try writer.writeAll("@as(");
                try writer.writeAll(resolved.zig);
                try writer.writeAll(", @fromBackingInt(@intCast(");
                try writer.writeAll(backing);
                try writer.writeAll(")))");
            }
            return true;
        },
        .boolean,
        .integer,
        .floatValue,

        .native_structure,
        .native_primitive,
        .object_id,
        .primitive_ptr,
        .c_ptr,
        => {
            try writer.writeAll(defaults.spelling(parsed) orelse default.value);
            return true;
        },
        .variant => {
            try writer.writeAll("std.mem.zeroes(builtins.Variant)");
            return false;
        },
        .class_ptr => {
            try writer.writeAll("null");
            return defaults.isFact(parsed, .null_pointer);
        },
        .native_ptr => {
            try writer.writeAll("null");
            return defaults.isFact(parsed, .null_pointer);
        },
        .builtin,
        .typed_array,
        .typed_dictionary,
        => {
            try writer.writeAll(resolved.zig);
            try writer.writeAll(".init(dispatcher)");
            return defaults.isEmptyConstructor(parsed);
        },
        .void => {
            try writer.writeAll("{}");
            return true;
        },
    }
}

pub fn writeBuiltinDefault(
    writer: *Io.Writer,
    types: *const TypePool,
    default: plan.Default,
    type_use: plan.TypeUse,
) !bool {
    const parsed = default.parsed;
    if (parsed) |facts| {
        switch (facts) {
            .math => |literal| {
                try defaults_emit.writeMathLiteral(writer, "", literal);
                return true;
            },
            .string => |literal| {
                try defaults_emit.writeStringLiteral(writer, "", literal);
                return true;
            },
            .node_path => |contents| {
                try defaults_emit.writeNodePathLiteral(writer, "", contents);
                return true;
            },
            .variant_null, .variant_integer => {
                _ = try defaults_emit.writeVariantLiteral(writer, "", parsed, "dispatcher");
                return true;
            },
            .empty_array, .empty_dictionary => {
                _ = try defaults_emit.writeEmptyContainer(writer, "", parsed);
                return true;
            },
            .typed_array_empty => {
                if (type_use.isTypedArray(types)) {
                    try writer.writeAll("Array.init(dispatcher)");
                    return true;
                }
            },
            else => {},
        }
    }
    const resolved = types.resolved(type_use.type_id);
    if (type_use.is_enum) {
        const backing = defaults.spelling(parsed) orelse default.value;
        if (type_use.is_bitfield) {
            try writer.writeAll("@as(");
            try writer.writeAll(resolved.zig);
            try writer.print(", @bitCast(@as(u{d}, ", .{type_use.bitfield_bits});
            try writer.writeAll(backing);
            try writer.writeAll(")))");
        } else {
            try writer.writeAll("@as(");
            try writer.writeAll(resolved.zig);
            try writer.writeAll(", @fromBackingInt(@intCast(");
            try writer.writeAll(backing);
            try writer.writeAll(")))");
        }
        return true;
    }
    if (type_use.scalar != null) {
        try writer.writeAll(defaults.spelling(parsed) orelse default.value);
        return true;
    }
    try writer.writeAll(resolved.zig);
    try writer.writeAll(".init(dispatcher)");
    return defaults.isEmptyConstructor(parsed);
}

const std = @import("std");
const Io = std.Io;

const model = @import("../model.zig");
const defaults = model.defaults;
const plan = model.plan;
const type_pool = model.types.pool;
const TypePool = type_pool.TypePool;
const emit = @import("../emit.zig");
const defaults_emit = emit.defaults;
