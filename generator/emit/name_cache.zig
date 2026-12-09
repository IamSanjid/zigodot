//! Memo over the shared naming policy for one render. Conversions are pure,
//! so a hit returns the stored slice instead of running `casez` again.
//!
//! The cache is a value with an arena-backed table; pass a pointer to it where
//! conversions happen. Single-threaded, like the rest of the generator.

pub const NameCache = struct {
    arena: Allocator,
    conversions: std.hash_map.Custom(
        Key,
        []const u8,
        KeyContext,
        std.hash_map.default_max_load_percentage,
    ) = .empty,

    pub fn init(arena: Allocator) NameCache {
        return .{ .arena = arena };
    }

    /// `case` and `@"for"` select a `naming` configuration; `raw` is the engine
    /// spelling. The result lives in the cache's arena.
    pub fn convert(
        self: *NameCache,
        comptime case: naming.Case,
        comptime @"for": @EnumLiteral(),
        raw: []const u8,
    ) ![]const u8 {
        const key: Key = .{ .case = case, .style = @tagName(@"for"), .raw = raw };
        const entry = try self.conversions.getOrPutContext(self.arena, key, .{});
        if (!entry.found_existing) {
            entry.value_ptr.* = try naming.allocConvert(case, @"for", self.arena, raw);
        }
        return entry.value_ptr.*;
    }
};

const Key = struct {
    case: naming.Case,
    style: []const u8,
    raw: []const u8,
};

const KeyContext = struct {
    pub fn hash(_: KeyContext, key: Key) u64 {
        var hasher = std.hash.Wyhash.init(0);
        hasher.update(std.mem.asBytes(&key.case));
        hasher.update(key.style);
        hasher.update(key.raw);
        return hasher.final();
    }

    pub fn eql(_: KeyContext, a: Key, b: Key) bool {
        return a.case == b.case and
            std.mem.eql(u8, a.style, b.style) and
            std.mem.eql(u8, a.raw, b.raw);
    }
};

test "conversions are memoized per configuration and spelling" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    var cache: NameCache = .init(arena_state.allocator());
    const first = try cache.convert(.zig, .method, "get_instance_id");
    const second = try cache.convert(.zig, .method, "get_instance_id");
    try std.testing.expectEqualStrings("getInstanceId", first);
    try std.testing.expectEqual(first.ptr, second.ptr);

    // The same spelling under another configuration is a different entry.
    const snake = try cache.convert(.godot, .method, "get_instance_id");
    try std.testing.expectEqualStrings("get_instance_id", snake);
    try std.testing.expect(snake.ptr != first.ptr);
}

test "cached argument names match the uncached policy" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    var cache: NameCache = .init(arena_state.allocator());
    for ([_][]const u8{ "p_foo", "foo", "_get_packet", "type", "", "u8", "get_instance_id" }) |raw| {
        var plain_buf: [160]u8 = undefined;
        var plain: Io.Writer = .fixed(&plain_buf);
        try names.writeArgName(&plain, raw, 0);

        var cached_buf: [160]u8 = undefined;
        var cached: Io.Writer = .fixed(&cached_buf);
        try names.writeArgNameCached(&cache, &cached, raw, 0);

        try std.testing.expectEqualStrings(plain.buffered(), cached.buffered());
    }
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const names = @import("../model/names.zig");
const naming = @import("naming");
