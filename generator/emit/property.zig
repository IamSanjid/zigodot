/// `extension_code` is emitted verbatim; empty on an inherited property
/// selects the `Extends.Properties` alias.
pub const PropertyRender = struct {
    property: *const ClassProperty,
    extension_code: []const u8 = "",
};

/// `after_properties` is emitted verbatim.
pub fn writeBlock(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    renders: []const PropertyRender,
    after_properties: []const u8,
) !void {
    if (renders.len == 0) return;

    try writer.writeAll("    pub const Properties = struct {\n");
    for (renders) |render| {
        try writeProperty(
            writer,
            arena,
            types,
            render.property,
            render.extension_code,
        );
    }
    try writer.writeAll(after_properties);
    try writer.writeAll("    };\n\n");
}

fn writeProperty(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    property: *const ClassProperty,
    extension_code: []const u8,
) !void {
    if (property.origin == .inherited) {
        if (extension_code.len == 0) {
            try docs.writeInheritedReference(
                writer,
                property.owner_has_docs,
                property.origin.inherited.owner,
                try names.memberIdent(arena, property.name),
                8,
            );
            try writer.writeAll("        pub const ");
            try names.writeMemberIdent(writer, property.name);
            try writer.writeAll(" = Extends.Properties.");
            try names.writeMemberIdent(writer, property.name);
            try writer.writeAll(";\n");
            return;
        }
    } else {
        try docs.write(writer, arena, property.description, 8, "///");
    }
    try writer.writeAll("        pub const ");
    try names.writeMemberIdent(writer, property.name);
    try writer.writeAll(" = struct {\n");
    try writer.writeAll("            pub const Type = ");
    if (property.type_use) |type_use| {
        try writer.writeAll(types.resolved(type_use.type_id).zig);
    } else {
        try writer.writeAll("builtins.Variant");
    }
    try writer.writeAll(";\n");
    try writer.writeAll("            pub const getter: ?[]const u8 = ");
    try text.writeOptionalString(writer, property.getter);
    try writer.writeAll(";\n");
    try writer.writeAll("            pub const setter: ?[]const u8 = ");
    try text.writeOptionalString(writer, property.setter);
    try writer.writeAll(";\n");
    try writer.writeAll("            pub const index: ?i64 = ");
    if (property.index) |index| {
        try writer.print("{d}", .{index});
    } else {
        try writer.writeAll("null");
    }
    try writer.writeAll(";\n");
    try writer.writeAll(extension_code);
    try writer.writeAll("        };\n\n");
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const names = @import("../model/names.zig");
const model_plan = @import("../model/plan.zig");
const ClassProperty = model_plan.ClassProperty;
const type_pool = @import("../model/types/pool.zig");
const TypePool = type_pool.TypePool;
const docs = @import("docs.zig");
const text = @import("text.zig");
