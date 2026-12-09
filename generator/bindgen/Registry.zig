const Registry = @This();

entries: []const Entry,

pub const Kind = interface_types.Kind;

pub const Entry = struct {
    raw: []const u8,

    zig: []const u8,
    kind: Kind,
};

pub const InitError = error{
    DuplicateTypeName,
    DuplicateWrapperName,
};

pub fn init(
    arena: Allocator,
    types: []const InterfaceJson.TypeDecl,
    strip_deprecation: bool,
) (Allocator.Error || InitError)!Registry {
    var active_count: usize = 0;
    var raw_bytes: usize = 0;
    for (types) |t| {
        if (isStripped(t, strip_deprecation)) continue;
        active_count += 1;
        raw_bytes += t.name.len;
    }

    const entries = try arena.alloc(Entry, active_count);

    const names = try arena.alloc(u8, raw_bytes);

    var offset: usize = 0;
    var entry_index: usize = 0;
    for (types) |t| {
        if (isStripped(t, strip_deprecation)) continue;

        const kind = kindOf(t.data);
        const slot = names[offset..][0..t.name.len];
        @memcpy(slot, t.name);
        const len = mangleInPlace(slot, removalsFor(kind));
        entries[entry_index] = .{
            .raw = t.name,
            .zig = slot[0..len],
            .kind = kind,
        };
        offset += t.name.len;
        entry_index += 1;
    }

    for (entries, 0..) |entry, i| {
        for (entries[0..i]) |previous| {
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
    }

    return .{ .entries = entries };
}

pub fn get(self: Registry, raw: []const u8) ?Entry {
    for (self.entries) |entry| {
        if (std.mem.eql(u8, entry.raw, raw)) return entry;
    }
    return null;
}

fn isStripped(t: InterfaceJson.TypeDecl, strip_deprecation: bool) bool {
    return strip_deprecation and t.deprecated != null;
}

pub const kindOf = interface_types.kindOf;

pub const removalsFor = interface_types.removalsFor;

pub const mangleInPlace = interface_types.mangleInPlace;

pub fn mangleToBuf(name: []const u8, buf: []u8) error{NameTooLong}![]const u8 {
    if (buf.len < name.len) return error.NameTooLong;
    @memcpy(buf[0..name.len], name);
    return buf[0..mangleInPlace(buf[0..name.len], &interface_types.default_removals)];
}

test "mangling drops the C prefix" {
    var buf: [64]u8 = undefined;

    try std.testing.expectEqualStrings("VariantType", try mangleToBuf("GDExtensionVariantType", &buf));
    try std.testing.expectEqualStrings("ObjectInstanceID", try mangleToBuf("GDObjectInstanceID", &buf));
    try std.testing.expectEqualStrings("ClassCreationInfo5", try mangleToBuf("GDExtensionClassCreationInfo5", &buf));
    try std.testing.expectEqualStrings("VariantPtr", try mangleToBuf("GDExtensionVariantPtr", &buf));
    try std.testing.expectEqualStrings("Foo", try mangleToBuf("GDFoo", &buf));
}

test "mangling applies removals sequentially" {
    var buf: [64]u8 = undefined;

    try std.testing.expectEqualStrings("Bar", try mangleToBuf("GDExtensionGDGDGDExtensionBar", &buf));
    try std.testing.expectEqualStrings("", try mangleToBuf("GD", &buf));
}

test "registry maps enum names without removing GD" {
    const types = [_]InterfaceJson.TypeDecl{
        .{ .name = "GDExtensionVariantType", .data = .{ .@"enum" = .{ .values = &.{} } } },
        .{ .name = "GDExtensionVariantPtr", .data = .{ .handle = .{} } },
    };
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const registry = try init(arena_state.allocator(), &types, false);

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

    const full = try init(arena_state.allocator(), &types, false);
    try std.testing.expect(full.get("GDExtensionDrop") != null);

    const stripped = try init(arena_state.allocator(), &types, true);
    try std.testing.expect(stripped.get("GDExtensionKeep") != null);
    try std.testing.expect(stripped.get("GDExtensionDrop") == null);
}

const std = @import("std");
const Allocator = std.mem.Allocator;

const diagnostics = @import("../diagnostics.zig");
const InterfaceJson = @import("../input/InterfaceJson.zig");
const interface_types = @import("../model/interface_types.zig");
