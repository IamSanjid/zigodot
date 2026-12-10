//! Derived facts about the C type names declared by
//! `gdextension_interface.json`: the Zig wrapper name and the declaration
//! kind. The interface registry and the shared type resolver both need them,
//! so they live here rather than in one backend.

pub const Kind = std.meta.Tag(InterfaceJson.TypeDecl.Data);

pub const InterfaceType = struct {
    raw: []const u8,

    /// Generated wrapper declaration name, e.g. `InitializationFunction`.
    zig: []const u8,
    kind: Kind,
    deprecated: ?InterfaceJson.Deprecated = null,
};

/// Lookup of every C type declared by `gdextension_interface.json`.
pub const Registry = struct {
    entries: []const InterfaceType = &.{},

    pub const InitError = error{
        DuplicateTypeName,
        DuplicateWrapperName,
    };

    pub fn init(
        arena: Allocator,
        decls: []const InterfaceJson.TypeDecl,
        strip_deprecation: bool,
    ) (Allocator.Error || InitError)!Registry {
        var active_count: usize = 0;
        for (decls) |decl| {
            if (strip_deprecation and decl.deprecated != null) continue;
            active_count += 1;
        }

        const entries = try arena.alloc(InterfaceType, active_count);

        var entry_index: usize = 0;
        for (decls) |decl| {
            if (strip_deprecation and decl.deprecated != null) continue;

            const kind = std.meta.activeTag(decl.data);
            const entry: InterfaceType = .{
                .raw = decl.name,
                .zig = try wrapperName(arena, decl.name, kind),
                .kind = kind,
                .deprecated = decl.deprecated,
            };

            for (entries[0..entry_index]) |previous| {
                if (std.mem.eql(u8, entry.raw, previous.raw)) {
                    diagnostics.reportWith(
                        .duplicate_interface_type,
                        .{ .input = .gdextension_interface_json, .spelling = entry.raw },
                        .err,
                        "Duplicate type `{s}` in interface JSON",
                        .{entry.raw},
                    );
                    return error.DuplicateTypeName;
                }
                if (std.mem.eql(u8, entry.zig, previous.zig)) {
                    diagnostics.reportWith(
                        .duplicate_interface_type,
                        .{ .input = .gdextension_interface_json, .spelling = entry.raw },
                        .err,
                        "Types `{s}` and `{s}` both map to wrapper name `{s}`",
                        .{ previous.raw, entry.raw, entry.zig },
                    );
                    return error.DuplicateWrapperName;
                }
            }

            entries[entry_index] = entry;
            entry_index += 1;
        }

        return .{ .entries = entries };
    }

    pub fn get(self: Registry, raw: []const u8) ?InterfaceType {
        for (self.entries) |entry| {
            if (std.mem.eql(u8, entry.raw, raw)) return entry;
        }
        return null;
    }
};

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

test "mangling drops the C prefix" {
    var buf: [64]u8 = undefined;

    try expectMangled(&buf, "VariantType", "GDExtensionVariantType");
    try expectMangled(&buf, "ObjectInstanceID", "GDObjectInstanceID");
    try expectMangled(&buf, "ClassCreationInfo5", "GDExtensionClassCreationInfo5");
    try expectMangled(&buf, "VariantPtr", "GDExtensionVariantPtr");
    try expectMangled(&buf, "Foo", "GDFoo");
}

test "mangling applies removals sequentially" {
    var buf: [64]u8 = undefined;

    try expectMangled(&buf, "Bar", "GDExtensionGDGDGDExtensionBar");
    try expectMangled(&buf, "", "GD");
}

fn expectMangled(buf: []u8, expected: []const u8, raw: []const u8) !void {
    @memcpy(buf[0..raw.len], raw);
    try std.testing.expectEqualStrings(
        expected,
        buf[0..mangleInPlace(buf[0..raw.len], &default_removals)],
    );
}

test "registry maps enum names without removing GD" {
    const types = [_]InterfaceJson.TypeDecl{
        .{ .name = "GDExtensionVariantType", .data = .{ .@"enum" = .{ .values = &.{} } } },
        .{ .name = "GDExtensionVariantPtr", .data = .{ .handle = .{} } },
    };
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const registry = try Registry.init(arena_state.allocator(), &types, false);

    try std.testing.expectEqualStrings("VariantType", registry.get("GDExtensionVariantType").?.zig);
    try std.testing.expectEqualStrings("VariantPtr", registry.get("GDExtensionVariantPtr").?.zig);
    try std.testing.expect(registry.get("GDExtensionVariantType").?.kind == .@"enum");
    try std.testing.expect(registry.get("GDExtensionVariantPtr").?.kind == .handle);
    try std.testing.expect(registry.get("Missing") == null);
}

test "strip_deprecation omits deprecated types" {
    const types = [_]InterfaceJson.TypeDecl{
        .{ .name = "GDExtensionKeep", .data = .{ .@"struct" = .{ .members = &.{} } } },
        .{
            .name = "GDExtensionDrop",
            .data = .{ .@"struct" = .{ .members = &.{} } },
            .deprecated = .{ .since = "4.0" },
        },
    };

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const full = try Registry.init(arena_state.allocator(), &types, false);
    try std.testing.expect(full.get("GDExtensionDrop") != null);

    const stripped = try Registry.init(arena_state.allocator(), &types, true);
    try std.testing.expect(stripped.get("GDExtensionKeep") != null);
    try std.testing.expect(stripped.get("GDExtensionDrop") == null);
}

test "duplicate names keep their diagnostic" {
    var sink: diagnostics.Sink = .{};
    diagnostics.captureInto(&sink);
    defer diagnostics.captureInto(null);

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const duplicate_type = [_]InterfaceJson.TypeDecl{
        .{ .name = "GDExtensionFoo", .data = .{ .handle = .{} } },
        .{ .name = "GDExtensionFoo", .data = .{ .handle = .{} } },
    };
    try std.testing.expectError(error.DuplicateTypeName, Registry.init(arena, &duplicate_type, false));
    try std.testing.expectEqual(.duplicate_interface_type, sink.slice()[0].code);
    try std.testing.expectEqualStrings(
        "Duplicate type `GDExtensionFoo` in interface JSON",
        sink.slice()[0].detail.?,
    );

    const duplicate_wrapper = [_]InterfaceJson.TypeDecl{
        .{ .name = "GDExtensionFoo", .data = .{ .handle = .{} } },
        .{ .name = "GDFoo", .data = .{ .handle = .{} } },
    };
    try std.testing.expectError(error.DuplicateWrapperName, Registry.init(arena, &duplicate_wrapper, false));
    try std.testing.expectEqual(.duplicate_interface_type, sink.slice()[1].code);
    try std.testing.expectEqualStrings(
        "Types `GDExtensionFoo` and `GDFoo` both map to wrapper name `Foo`",
        sink.slice()[1].detail.?,
    );
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const diagnostics = @import("../diagnostics.zig");
const InterfaceJson = @import("../input/InterfaceJson.zig");
