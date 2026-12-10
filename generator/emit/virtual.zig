/// `virtuals` is own virtuals followed by exposed inherited virtuals.
/// `required_extra`, `optional_extra`, and `struct_extra` are emitted verbatim.
pub fn writeStruct(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    class_name: []const u8,
    virtuals: []const ClassVirtual,
    required_extra: []const u8,
    optional_extra: []const u8,
    struct_extra: []const u8,
) !void {
    if (virtuals.len == 0) return;

    try writer.writeAll("    pub const Virtual = struct {\n");
    try writeGroup(
        writer,
        arena,
        types,
        class_name,
        virtuals,
        required_extra,
        true,
    );
    try writeGroup(
        writer,
        arena,
        types,
        class_name,
        virtuals,
        optional_extra,
        false,
    );
    try writer.writeAll(struct_extra);
    try writer.writeAll("    };\n\n");
}

fn writeGroup(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    class_name: []const u8,
    virtuals: []const ClassVirtual,
    extra: []const u8,
    required: bool,
) !void {
    const group_name = if (required) "Required" else "Optional";
    try writer.print("        pub const {s} = struct {{\n", .{group_name});
    for (virtuals) |*virtual| {
        if (virtual.required != required) continue;
        try writeHook(writer, arena, types, class_name, virtual);
    }
    try writer.writeAll(extra);
    try writer.writeAll("        };\n\n");
}

fn writeHook(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    class_name: []const u8,
    virtual: *const ClassVirtual,
) !void {
    if (virtual.origin == .own) {
        try docs.write(writer, arena, virtual.description, 12, "///");
    } else {
        try docs.writeInheritedReference(
            writer,
            virtual.owner_has_docs,
            virtual.origin.inherited.owner,
            virtual.declaring_zig_name.?,
            12,
        );
    }
    try writer.writeAll("            pub const ");
    try names.writeRawIdent(writer, virtual.zig_name);
    try writer.writeAll(" = *const fn (");
    var first = true;
    if (!virtual.is_static) {
        try writer.writeAll("self: *");
        if (virtual.is_const) try writer.writeAll("const ");
        try names.writeRawIdent(writer, class_name);
        first = false;
    }
    for (virtual.arguments) |argument| {
        if (!first) try writer.writeAll(", ");
        first = false;
        try writer.writeAll(argument.zig_name);
        try writer.writeAll(": ");
        try writer.writeAll(argument.type_use.publicZig(types));
    }
    try writer.writeAll(") callconv(.c) ");
    try writer.writeAll(virtual.returns.publicZig(types));
    try writer.writeAll(";\n");
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const names = @import("../model/names.zig");
const model_plan = @import("../model/plan.zig");
const ClassVirtual = model_plan.ClassVirtual;
const type_pool = @import("../model/types/pool.zig");
const TypePool = type_pool.TypePool;
const docs = @import("docs.zig");
