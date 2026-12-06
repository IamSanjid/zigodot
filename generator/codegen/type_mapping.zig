pub const ResolvedType = resolver.ResolvedType;
pub const TypePosition = resolver.TypePosition;
pub const Scope = resolver.Scope;

pub fn resolve(
    type_resolver: *const resolver.TypeResolver,
    raw: []const u8,
    context: TypePosition,
) !ResolvedType {
    return type_resolver.resolveFor(raw, context, .class_file);
}

pub fn resolveBuiltin(
    type_resolver: *const resolver.TypeResolver,
    raw: []const u8,
    context: TypePosition,
) !ResolvedType {
    return type_resolver.resolveFor(raw, context, .builtin_file);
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
        .opaque_ptr,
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
    type_resolver: *const resolver.TypeResolver,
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
            const resolved = try type_resolver.resolveFor(raw_type, .argument, scope);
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
        .opaque_ptr,
        => try writer.writeAll(expr),
    }
}

pub fn isVoid(resolved: ResolvedType) bool {
    return resolved.ref.isVoid();
}

pub fn bindingClassPath(arena: Allocator, class: *const Api.Class) ![]const u8 {
    if (class.api_type) |api_type| {
        return std.fmt.allocPrint(arena, "classes.{s}.{s}", .{ api_type, class.name });
    }
    return std.fmt.allocPrint(arena, "classes.{s}", .{class.name});
}

pub fn writeBindingClassPath(writer: *Io.Writer, class: *const Api.Class) !void {
    try writer.writeAll("bindings.classes.");
    if (class.api_type) |api_type| {
        try writer.print("{s}.", .{api_type});
    }
    try writer.writeAll(class.name);
}

pub fn writeBindingBuiltinPath(writer: *Io.Writer, name: []const u8) !void {
    try writer.print("bindings.builtins.{s}", .{name});
}

pub fn writeCodegenClassPath(writer: *Io.Writer, class: *const Api.Class) !void {
    try writer.writeAll("classes.");
    if (class.api_type) |api_type| {
        try writer.print("{s}.", .{api_type});
    }
    try writer.writeAll(class.name);
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const defaults_emit = @import("../emit/defaults.zig");
const Api = @import("../model/Api.zig");
const defaults = @import("../model/defaults.zig");
const names = @import("../model/names.zig");
const resolver = @import("../model/type_resolver.zig");
