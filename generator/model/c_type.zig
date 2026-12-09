//! The C type-name subset the Godot JSON inputs use: an optional leading
//! `const` and trailing `*` levels. translate-c attaches qualifiers to the
//! pointee, so `const uint8_t **` is a `const` base behind two pointers.
//!
//! Shared by the interface wrapper (a C header translation) and the type
//! resolver (Godot semantic types), so the two cannot disagree about how many
//! pointer levels a spelling has. Godot-specific meaning stays out: ptrcall
//! slots are `type_rules`, interface wrapper names are `interface_types`.

pub const TypeName = struct {
    /// Base name with `const` and `*` removed.
    base: []const u8,

    pointer_depth: u8,

    /// The leading `const` applies to the innermost pointee.
    is_const: bool,

    pub fn parse(raw: []const u8) TypeName {
        var base = std.mem.trim(u8, raw, " ");
        var is_const = false;
        if (std.mem.startsWith(u8, base, "const ")) {
            is_const = true;
            base = std.mem.trim(u8, base["const ".len..], " ");
        }

        var pointer_depth: u8 = 0;
        while (std.mem.endsWith(u8, base, "*")) {
            pointer_depth += 1;
            base = std.mem.trimEnd(u8, base[0 .. base.len - 1], " ");
        }

        return .{ .base = base, .pointer_depth = pointer_depth, .is_const = is_const };
    }
};

/// One member declaration as Godot writes it in a native structure's
/// `format`: `type name`, `type *name`, an optional `[N]`, and `= default`.
pub const MemberDecl = struct {
    raw_type: []const u8,
    name: []const u8,
    pointer: bool = false,
    array_len: ?usize = null,
};

pub fn parseMember(input: []const u8) ?MemberDecl {
    var text = std.mem.trim(u8, input, " \r\n");
    if (text.len == 0) return null;
    if (std.mem.indexOfScalar(u8, text, '=')) |equals| {
        text = std.mem.trim(u8, text[0..equals], " ");
    }

    var array_len: ?usize = null;
    if (std.mem.endsWith(u8, text, "]")) {
        if (std.mem.lastIndexOfScalar(u8, text, '[')) |open| {
            const digits = text[open + 1 .. text.len - 1];
            if (std.fmt.parseInt(usize, digits, 10)) |length| {
                array_len = length;
                text = std.mem.trim(u8, text[0..open], " ");
            } else |_| {}
        }
    }

    if (std.mem.indexOfScalar(u8, text, '*')) |star| {
        const raw_type = std.mem.trim(u8, text[0..star], " ");
        const name = std.mem.trim(u8, text[star + 1 ..], " ");
        if (raw_type.len == 0 or name.len == 0) return null;
        return .{ .name = name, .raw_type = raw_type, .pointer = true, .array_len = array_len };
    }

    const space = std.mem.lastIndexOfScalar(u8, text, ' ') orelse return null;
    const raw_type = std.mem.trim(u8, text[0..space], " ");
    const name = std.mem.trim(u8, text[space + 1 ..], " ");
    if (raw_type.len == 0 or name.len == 0) return null;
    return .{ .name = name, .raw_type = raw_type, .array_len = array_len };
}

/// Writes one `[*c]` per pointer level beyond the innermost. The caller writes
/// that last level itself, because its pointee policy differs (C value,
/// interface declaration, Godot class, ...).
pub fn writeOuterPointers(writer: *Io.Writer, pointer_depth: u8) !void {
    for (1..pointer_depth) |_| try writer.writeAll("[*c]");
}

/// Zig type for a plain C primitive name as written in a declaration. This is
/// the C truth (`int` is 32-bit here), not the canonical ptrcall slot that
/// `type_rules.primitivePointerType` maps.
pub fn primitive(name: []const u8) ?[]const u8 {
    const primitives = .{
        .{ "bool", "bool" },
        .{ "char", "u8" },
        .{ "double", "f64" },
        .{ "float", "f32" },
        .{ "int", "i32" },
        .{ "int8_t", "i8" },
        .{ "int16_t", "i16" },
        .{ "int32_t", "i32" },
        .{ "int64_t", "i64" },
        .{ "uint8_t", "u8" },
        .{ "uint16_t", "u16" },
        .{ "uint32_t", "u32" },
        .{ "uint64_t", "u64" },
        .{ "uintptr_t", "usize" },
        .{ "void", "anyopaque" },
    };
    inline for (primitives) |entry| {
        if (std.mem.eql(u8, name, entry[0])) return entry[1];
    }
    return null;
}

test "type_names keep depth and innermost const" {
    const cases = [_]struct { raw: []const u8, base: []const u8, depth: u8, is_const: bool }{
        .{ .raw = "int", .base = "int", .depth = 0, .is_const = false },
        .{ .raw = "const uint8_t **", .base = "uint8_t", .depth = 2, .is_const = true },
        .{ .raw = " uint16_t ** ", .base = "uint16_t", .depth = 2, .is_const = false },
        .{ .raw = "const GDExtensionInitializationFunction*", .base = "GDExtensionInitializationFunction", .depth = 1, .is_const = true },
    };
    for (cases) |case| {
        const type_name = TypeName.parse(case.raw);
        try std.testing.expectEqualStrings(case.base, type_name.base);
        try std.testing.expectEqual(case.depth, type_name.pointer_depth);
        try std.testing.expectEqual(case.is_const, type_name.is_const);
    }
}

test "member declarations keep type, name, pointer and array length" {
    const plain = parseMember("uint32_t version").?;
    try std.testing.expectEqualStrings("uint32_t", plain.raw_type);
    try std.testing.expectEqualStrings("version", plain.name);
    try std.testing.expect(!plain.pointer);

    const pointer = parseMember("Object *collider").?;
    try std.testing.expectEqualStrings("Object", pointer.raw_type);
    try std.testing.expectEqualStrings("collider", pointer.name);
    try std.testing.expect(pointer.pointer);

    const array = parseMember("float matrix[16] = 0").?;
    try std.testing.expectEqualStrings("float", array.raw_type);
    try std.testing.expectEqualStrings("matrix", array.name);
    try std.testing.expectEqual(@as(?usize, 16), array.array_len);

    try std.testing.expect(parseMember("  ") == null);
}

test "outer pointers leave the innermost level to the caller" {
    var buffer: [64]u8 = undefined;
    var writer: Io.Writer = .fixed(&buffer);
    try writeOuterPointers(&writer, 3);
    try std.testing.expectEqualStrings("[*c][*c]", writer.buffered());
}

const std = @import("std");
const Io = std.Io;
