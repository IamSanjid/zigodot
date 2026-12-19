pub const ResolvedType = type_resolver.ResolvedType;
pub const TypePosition = type_resolver.TypePosition;
pub const Scope = type_resolver.Scope;

pub fn resolve(
    resolver: *type_resolver.TypeResolver,
    raw: []const u8,
    context: TypePosition,
) !ResolvedType {
    return resolver.resolveFor(raw, context, .class_file);
}

pub fn writeArg(writer: *Io.Writer, resolved: ResolvedType, expr: []const u8) !void {
    switch (resolved.ref) {
        .class_ptr => try writer.print("@ptrCast({s})", .{expr}),
        .builtin,
        .typed_array,
        .typed_dictionary,
        .variant,
        => try writer.print("{s}.toBinding()", .{expr}),
        .void,
        .boolean,
        .integer,
        .floatValue,
        .enum_ref,
        .native_ptr,

        .native_structure,
        .native_primitive,
        .object_id,
        .primitive_ptr,
        .c_ptr,
        => try writer.writeAll(expr),
    }
}

pub const writeOptionValue = writeArg;

pub fn writeSelfOptionValue(
    writer: *Io.Writer,
    arena: Allocator,
    resolved: ResolvedType,
    field_name: []const u8,
) !void {
    var buf: [160]u8 = undefined;
    var fixed: Io.Writer = .fixed(&buf);
    try names.writeMemberIdent(&fixed, field_name);
    const expr = try std.fmt.allocPrint(arena, "self.{s}", .{fixed.buffered()});
    try writeOptionValue(writer, resolved, expr);
}

pub fn writeDefaultValue(
    writer: *Io.Writer,
    resolver: *type_resolver.TypeResolver,
    raw_type: []const u8,
    parsed: defaults.ParsedDefault,
    scope: Scope,
) !bool {
    if (!defaults.inlineEligible(parsed)) return false;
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
            const resolved = try resolver.resolveFor(raw_type, .argument, scope);
            switch (resolved.ref) {
                .enum_ref => |info| {
                    try defaults_emit.writeEnumLiteral(
                        writer,
                        resolved.zig,
                        info.bitfield,
                        info.bitfield_bits,
                        backing,
                    );
                    return true;
                },
                else => return false,
            }
        },
        else => return false,
    }
}

pub fn writeReturn(writer: *Io.Writer, resolved: ResolvedType, expr: []const u8) !void {
    switch (resolved.ref) {
        .class_ptr => |class_ref| {
            if (class_ref.nullable) {
                try writer.print("if ({s}) |ptr| @ptrCast(ptr) else null", .{expr});
            } else {
                try writer.print("@ptrCast({s})", .{expr});
            }
        },
        .builtin,
        .typed_array,
        .typed_dictionary,
        .variant,
        => try writer.print("{s}.fromBinding({s})", .{ resolved.zig, expr }),
        .void,
        .boolean,
        .integer,
        .floatValue,
        .enum_ref,
        .native_ptr,
        .native_structure,
        .native_primitive,
        .object_id,
        .primitive_ptr,
        .c_ptr,
        => try writer.writeAll(expr),
    }
}

pub fn isVoid(resolved: ResolvedType) bool {
    return resolved.ref.isVoid();
}

pub fn writeBindingBuiltinPath(writer: *Io.Writer, name: []const u8) !void {
    try writer.print("bindings.builtins.{s}", .{name});
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const emit = @import("../emit.zig");
const defaults_emit = emit.defaults;
const model = @import("../model.zig");
const defaults = model.defaults;
const names = model.names;
const type_resolver = model.types.resolver;
