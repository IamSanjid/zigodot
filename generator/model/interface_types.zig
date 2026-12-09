//! Derived facts about the C type names declared by
//! `gdextension_interface.json`: the Zig wrapper name and the declaration
//! kind. The interface registry (bindgen) and the shared type resolver both
//! need them, so they live here rather than in one backend.

pub const Kind = enum {
    @"enum",
    handle,
    alias,
    @"struct",
    function,
};

pub const Entry = struct {
    /// Generated wrapper declaration name, e.g. `InitializationFunction`.
    zig: []const u8,
    kind: Kind,
};

/// Lookup of every C type declared by `gdextension_interface.json`.
pub const Types = struct {
    entries: std.StringHashMapUnmanaged(Entry) = .empty,

    pub fn init(arena: Allocator, decls: []const InterfaceJson.TypeDecl) !Types {
        var self: Types = .{};
        for (decls) |decl| {
            const kind = kindOf(decl.data);
            try self.entries.put(arena, decl.name, .{
                .zig = try wrapperName(arena, decl.name, kind),
                .kind = kind,
            });
        }
        return self;
    }

    pub fn get(self: Types, raw: []const u8) ?Entry {
        return self.entries.get(raw);
    }
};

pub fn kindOf(data: InterfaceJson.TypeDecl.Data) Kind {
    return switch (data) {
        .@"enum" => .@"enum",
        .handle => .handle,
        .alias => .alias,
        .@"struct" => .@"struct",
        .function => .function,
    };
}

/// C prefix fragments dropped when no declaration kind narrows the rule.
pub const default_removals = [_][]const u8{ "GDExtension", "GD" };

/// C prefix fragments the generated wrapper name drops.
pub fn removalsFor(kind: Kind) []const []const u8 {
    return switch (kind) {
        .@"enum" => &.{"GDExtension"},
        else => &default_removals,
    };
}

pub fn mangleInPlace(buf: []u8, removals: []const []const u8) usize {
    var len = buf.len;
    for (removals) |needle| {
        len = removeAll(buf[0..len], needle);
    }
    return len;
}

fn removeAll(buf: []u8, needle: []const u8) usize {
    std.debug.assert(needle.len > 0);
    var src: usize = 0;
    var dst: usize = 0;
    while (src + needle.len <= buf.len) {
        if (std.mem.eql(u8, buf[src..][0..needle.len], needle)) {
            src += needle.len;
        } else {
            buf[dst] = buf[src];
            dst += 1;
            src += 1;
        }
    }
    while (src < buf.len) : (src += 1) {
        buf[dst] = buf[src];
        dst += 1;
    }
    return dst;
}

/// Allocates the generated wrapper name for one interface C type.
pub fn wrapperName(arena: Allocator, raw: []const u8, kind: Kind) ![]const u8 {
    const buf = try arena.dupe(u8, raw);
    return buf[0..mangleInPlace(buf, removalsFor(kind))];
}

/// Renders one pointer level to an interface declaration. Struct and function
/// declarations take single-item pointers (`?*`), everything else a C pointer;
/// `module` is the path prefix the caller's file uses (empty inside
/// `interface.zig` itself).
pub fn writePointer(
    writer: *Io.Writer,
    module: []const u8,
    zig: []const u8,
    kind: Kind,
    is_const: bool,
) !void {
    switch (kind) {
        .@"struct", .function => try writer.writeAll(if (is_const) "?*const " else "?*"),
        else => try writer.writeAll(if (is_const) "[*c]const " else "[*c]"),
    }
    if (module.len != 0) try writer.print("{s}.", .{module});
    try writer.writeAll(zig);
}

test "wrapper names drop the C prefix" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try std.testing.expectEqualStrings(
        "InitializationFunction",
        try wrapperName(arena, "GDExtensionInitializationFunction", .function),
    );
    try std.testing.expectEqualStrings(
        "VariantType",
        try wrapperName(arena, "GDExtensionVariantType", .@"enum"),
    );
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const InterfaceJson = @import("../input/InterfaceJson.zig");
