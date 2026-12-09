//! The C declarator subset the Godot JSON inputs use: an optional leading
//! `const` and trailing `*` levels. translate-c attaches qualifiers to the
//! pointee, so `const uint8_t **` is a `const` base behind two pointers.
//!
//! Shared by the interface wrapper (a C header translation) and the type
//! resolver (Godot semantic types), so the two cannot disagree about how many
//! pointer levels a spelling has.

pub const Declarator = struct {
    /// Base name with `const` and `*` removed.
    base: []const u8,

    pointer_depth: u8,

    /// The leading `const` applies to the innermost pointee.
    is_const: bool,

    pub fn parse(raw: []const u8) Declarator {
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

/// Writes one `[*c]` per pointer level beyond the innermost. The caller writes
/// that last level itself, because its pointee policy differs (C value,
/// interface declaration, Godot class, ...).
pub fn writeOuterPointers(writer: *Io.Writer, pointer_depth: u8) !void {
    for (1..pointer_depth) |_| try writer.writeAll("[*c]");
}

test "declarators keep depth and innermost const" {
    const cases = [_]struct { raw: []const u8, base: []const u8, depth: u8, is_const: bool }{
        .{ .raw = "int", .base = "int", .depth = 0, .is_const = false },
        .{ .raw = "const uint8_t **", .base = "uint8_t", .depth = 2, .is_const = true },
        .{ .raw = " uint16_t ** ", .base = "uint16_t", .depth = 2, .is_const = false },
        .{ .raw = "const GDExtensionInitializationFunction*", .base = "GDExtensionInitializationFunction", .depth = 1, .is_const = true },
    };
    for (cases) |case| {
        const declarator = Declarator.parse(case.raw);
        try std.testing.expectEqualStrings(case.base, declarator.base);
        try std.testing.expectEqual(case.depth, declarator.pointer_depth);
        try std.testing.expectEqual(case.is_const, declarator.is_const);
    }
}

test "outer pointers leave the innermost level to the caller" {
    var buffer: [64]u8 = undefined;
    var writer: Io.Writer = .fixed(&buffer);
    try writeOuterPointers(&writer, 3);
    try std.testing.expectEqualStrings("[*c][*c]", writer.buffered());
}

const std = @import("std");
const Io = std.Io;
