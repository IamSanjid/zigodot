//! Per-run interning of `TypeRef` values into compact `SemanticTypeId`s shared
//! by lowering and both plans.

pub const SemanticTypeId = enum(u32) {
    _,
};

pub const SemanticTypes = struct {
    arena: Allocator,

    entries: std.ArrayList(TypeRef) = .empty,

    ids: std.HashMapUnmanaged(TypeRef, SemanticTypeId, Context, std.hash_map.default_max_load_percentage) = .empty,

    pub fn init(arena: Allocator) SemanticTypes {
        return .{ .arena = arena };
    }

    pub fn intern(self: *SemanticTypes, semantic_ref: TypeRef) Allocator.Error!SemanticTypeId {
        const gop = try self.ids.getOrPutContext(self.arena, semantic_ref, .{});
        if (gop.found_existing) return gop.value_ptr.*;
        const id: SemanticTypeId = @fromBackingInt(@intCast(self.entries.items.len));
        try self.entries.append(self.arena, semantic_ref);
        gop.value_ptr.* = id;
        return id;
    }

    pub fn ref(self: *const SemanticTypes, id: SemanticTypeId) TypeRef {
        return self.entries.items[@backingInt(id)];
    }

    pub fn lookup(self: *const SemanticTypes, semantic_ref: TypeRef) ?SemanticTypeId {
        return self.ids.getContext(semantic_ref, .{});
    }

    pub fn len(self: *const SemanticTypes) usize {
        return self.entries.items.len;
    }
};

const Context = struct {
    pub fn hash(_: Context, ref: TypeRef) u64 {
        var hasher = std.hash.Wyhash.init(0);
        type_ref.hashInto(&hasher, ref);
        return hasher.final();
    }

    pub fn eql(_: Context, a: TypeRef, b: TypeRef) bool {
        return type_ref.eql(a, b);
    }
};

test "internment deduplicates only the semantic reference" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var semantic: SemanticTypes = .init(arena_state.allocator());

    const array = try semantic.intern(.{ .typed_array = "Node" });
    const same = try semantic.intern(.{ .typed_array = "Node" });
    const builtin = try semantic.intern(.{ .builtin = "Vector2" });

    try std.testing.expectEqual(array, same);
    try std.testing.expect(array != builtin);
    try std.testing.expectEqual(@as(usize, 2), semantic.len());
    try std.testing.expectEqualStrings("Node", semantic.ref(array).typed_array);
}

test "semantic identity separates payloads that render alike" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var semantic: SemanticTypes = .init(arena_state.allocator());

    const argument_node = try semantic.intern(.{ .class_ptr = .{ .name = "Node", .nullable = false } });
    const returned_node = try semantic.intern(.{ .class_ptr = .{ .name = "Node", .nullable = true } });
    try std.testing.expect(argument_node != returned_node);

    const global_bitfield = try semantic.intern(.{ .enum_ref = .{
        .name = "MouseButtonMask",
        .bitfield = true,
        .bitfield_bits = 64,
    } });
    const narrower = try semantic.intern(.{ .enum_ref = .{
        .name = "MouseButtonMask",
        .bitfield = true,
        .bitfield_bits = 32,
    } });
    try std.testing.expect(global_bitfield != narrower);

    const builtin_enum = try semantic.intern(.{ .enum_ref = .{
        .owner = "Vector2",
        .name = "Axis",
    } });
    const global_enum = try semantic.intern(.{ .enum_ref = .{ .name = "Axis" } });
    try std.testing.expect(builtin_enum != global_enum);
}

test "ids are stable insertion-order indexes" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var semantic: SemanticTypes = .init(arena_state.allocator());

    const void_id = try semantic.intern(.void);
    const int_id = try semantic.intern(.integer);
    try std.testing.expectEqual(@as(u32, 0), @backingInt(void_id));
    try std.testing.expectEqual(@as(u32, 1), @backingInt(int_id));

    _ = try semantic.intern(.{ .builtin = "AABB" });
    try std.testing.expectEqual(void_id, try semantic.intern(.void));
    try std.testing.expectEqual(@as(u32, 0), @backingInt(void_id));
}

test "lookup answers identity questions without interning" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var semantic: SemanticTypes = .init(arena_state.allocator());

    const node = try semantic.intern(.{ .class_ptr = .{ .name = "Node", .nullable = false } });
    try std.testing.expectEqual(node, semantic.lookup(.{ .class_ptr = .{ .name = "Node", .nullable = false } }).?);

    try std.testing.expect(semantic.lookup(.{ .class_ptr = .{ .name = "Node", .nullable = true } }) == null);
    try std.testing.expectEqual(@as(usize, 1), semantic.len());
}

const std = @import("std");
const Allocator = std.mem.Allocator;

const type_ref = @import("ref.zig");
const TypeRef = type_ref.TypeRef;
