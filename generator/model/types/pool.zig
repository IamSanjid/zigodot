//! Per-plan interning of fully resolved type uses (semantic ref + Zig spelling +
//! import facts), addressed by the compact `TypeId` plans and renderers carry.

pub const TypeId = enum(u32) {
    _,
};

pub const TypePool = struct {
    arena: Allocator,

    semantic: SemanticTypes,

    entries: std.ArrayList(ResolvedType) = .empty,

    ids: std.HashMapUnmanaged(ResolvedType, TypeId, Context, std.hash_map.default_max_load_percentage) = .empty,

    pub fn init(arena: Allocator) TypePool {
        return .{ .arena = arena, .semantic = .init(arena) };
    }

    pub fn intern(self: *TypePool, value: ResolvedType) Allocator.Error!TypeId {
        const gop = try self.ids.getOrPutContext(self.arena, value, .{});
        if (gop.found_existing) return gop.value_ptr.*;
        const id: TypeId = @fromBackingInt(@intCast(self.entries.items.len));
        try self.entries.append(self.arena, value);
        gop.value_ptr.* = id;
        return id;
    }

    pub fn resolved(self: *const TypePool, id: TypeId) ResolvedType {
        return self.entries.items[@backingInt(id)];
    }

    pub fn len(self: *const TypePool) usize {
        return self.entries.items.len;
    }
};

const Context = struct {
    pub fn hash(_: Context, resolved: ResolvedType) u64 {
        var hasher = std.hash.Wyhash.init(0);
        type_ref.hashInto(&hasher, resolved.ref);
        hashString(&hasher, resolved.zig);
        hashOptionalString(&hasher, resolved.import_class);
        hasher.update(&.{@as(u8, @intFromBool(resolved.import_native))});
        hasher.update(&.{@as(u8, @intFromBool(resolved.import_enums))});
        hasher.update(&.{@as(u8, @intFromBool(resolved.import_interface))});
        hasher.update(&.{@as(u8, @intFromBool(resolved.use_classes))});
        return hasher.final();
    }

    pub fn eql(_: Context, a: ResolvedType, b: ResolvedType) bool {
        return type_ref.eql(a.ref, b.ref) and
            std.mem.eql(u8, a.zig, b.zig) and
            eqlOptionalString(a.import_class, b.import_class) and
            a.import_native == b.import_native and
            a.import_enums == b.import_enums and
            a.import_interface == b.import_interface and
            a.use_classes == b.use_classes;
    }
};

fn hashString(hasher: *std.hash.Wyhash, text: []const u8) void {
    const length: u64 = text.len;
    hasher.update(std.mem.asBytes(&length));
    hasher.update(text);
}

fn hashOptionalString(hasher: *std.hash.Wyhash, text: ?[]const u8) void {
    if (text) |value| {
        hasher.update(&.{1});
        hashString(hasher, value);
    } else {
        hasher.update(&.{0});
    }
}

fn eqlOptionalString(a: ?[]const u8, b: ?[]const u8) bool {
    const left = a orelse return b == null;
    const right = b orelse return false;
    return std.mem.eql(u8, left, right);
}

test "interning deduplicates equivalent resolutions" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var pool: TypePool = .init(arena_state.allocator());

    const first = try pool.intern(.{
        .ref = .{ .builtin = "Vector2" },
        .zig = "builtins.Vector2",
        .use_classes = true,
    });
    const duplicate = try pool.intern(.{
        .ref = .{ .builtin = "Vector2" },
        .zig = "builtins.Vector2",
        .use_classes = true,
    });
    try std.testing.expectEqual(first, duplicate);
    try std.testing.expectEqual(@as(usize, 1), pool.len());
}

test "the canonical entry is the first interned instance" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var pool: TypePool = .init(arena);

    const spelling = try arena.dupe(u8, "builtins.Vector2");
    const id = try pool.intern(.{
        .ref = .{ .builtin = "Vector2" },
        .zig = spelling,
    });
    const duplicate = try pool.intern(.{
        .ref = .{ .builtin = "Vector2" },
        .zig = try arena.dupe(u8, "builtins.Vector2"),
    });

    try std.testing.expectEqual(id, duplicate);
    try std.testing.expectEqual(spelling.ptr, pool.resolved(id).zig.ptr);
}

test "different spellings and import facts stay distinct" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var pool: TypePool = .init(arena_state.allocator());

    const bare = try pool.intern(.{ .ref = .{ .builtin = "Vector2" }, .zig = "Vector2" });
    const scoped = try pool.intern(.{
        .ref = .{ .builtin = "Vector2" },
        .zig = "builtins.Vector2",
    });
    try std.testing.expect(bare != scoped);

    const plain_class = try pool.intern(.{
        .ref = .{ .class_ptr = .{ .name = "Node", .nullable = true } },
        .zig = "?*classes.Node",
    });
    const classes_import = try pool.intern(.{
        .ref = .{ .class_ptr = .{ .name = "Node", .nullable = true } },
        .zig = "?*classes.Node",
        .use_classes = true,
    });
    try std.testing.expect(plain_class != classes_import);

    const native = try pool.intern(.{
        .ref = .{ .native_ptr = "AudioFrame" },
        .zig = "*native.AudioFrame",
        .import_native = true,
    });
    const no_native_import = try pool.intern(.{
        .ref = .{ .native_ptr = "AudioFrame" },
        .zig = "*native.AudioFrame",
    });
    try std.testing.expect(native != no_native_import);

    const ownerless_enum = try pool.intern(.{
        .ref = .{ .enum_ref = .{ .name = "Type", .bitfield = true, .bitfield_bits = 64 } },
        .zig = "enums.Type",
    });
    const owned_enum = try pool.intern(.{
        .ref = .{ .enum_ref = .{ .owner = "Variant", .name = "Type", .bitfield = true, .bitfield_bits = 64 } },
        .zig = "enums.Variant.Type",
    });
    try std.testing.expect(ownerless_enum != owned_enum);
    try std.testing.expectEqual(@as(usize, 8), pool.len());
}

test "ids are stable insertion-order indexes" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var pool: TypePool = .init(arena_state.allocator());

    const vector = try pool.intern(.{ .ref = .{ .builtin = "Vector2" }, .zig = "Vector2" });
    const node = try pool.intern(.{
        .ref = .{ .class_ptr = .{ .name = "Node", .nullable = false } },
        .zig = "*Node",
    });
    const error_enum = try pool.intern(.{
        .ref = .{ .enum_ref = .{ .name = "Error" } },
        .zig = "enums.Error",
    });

    try std.testing.expectEqual(@as(u32, 0), @backingInt(vector));
    try std.testing.expectEqual(@as(u32, 1), @backingInt(node));
    try std.testing.expectEqual(@as(u32, 2), @backingInt(error_enum));

    for (0..64) |index| {
        const name = try std.fmt.allocPrint(arena_state.allocator(), "Type{d}", .{index});
        _ = try pool.intern(.{
            .ref = .{ .builtin = name },
            .zig = name,
        });
    }

    try std.testing.expectEqual(vector, try pool.intern(.{
        .ref = .{ .builtin = "Vector2" },
        .zig = "Vector2",
    }));
    try std.testing.expectEqual(@as(u32, 0), @backingInt(vector));
    try std.testing.expectEqual(@as(u32, 2), @backingInt(error_enum));
}

const std = @import("std");
const Allocator = std.mem.Allocator;

const semantic_types = @import("semantic.zig");
const SemanticTypes = semantic_types.SemanticTypes;
const type_ref = @import("ref.zig");
const type_resolver = @import("resolver.zig");
const ResolvedType = type_resolver.ResolvedType;
