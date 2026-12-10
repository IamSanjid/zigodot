//! Memo over the shared naming policy for one render. Conversions are pure,
//! so a hit returns the stored slice instead of running `casez` again.
//!
//! The cache is a value with an arena-backed table; pass a pointer to it where
//! conversions happen. Single-threaded, like the rest of the generator.

pub const NameCache = struct {
    arena: Allocator,
    styles: std.EnumArray(Style, std.hash_map.String([]const u8)) = .initFill(.empty),

    pub fn init(arena: Allocator) NameCache {
        return .{ .arena = arena };
    }

    pub const Style = enum { pascal, camel, snake };

    pub fn to(self: *NameCache, comptime style: Style, raw: []const u8) ![]const u8 {
        const entries = self.styles.getPtr(style);
        const entry = try entries.getOrPut(self.arena, raw);
        if (!entry.found_existing) {
            var buffer: Io.Writer.Allocating = .init(self.arena);
            switch (style) {
                .pascal => try naming.pascal(&buffer.writer, raw),
                .camel => try naming.camel(&buffer.writer, raw),
                .snake => try naming.snake(&buffer.writer, raw),
            }
            entry.value_ptr.* = buffer.written();
        }
        return entry.value_ptr.*;
    }
};

test "bare styles cache independently" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    var cache: NameCache = .init(arena_state.allocator());
    const pascal = try cache.to(.pascal, "get_instance_id");
    const camel = try cache.to(.camel, "get_instance_id");
    const snake = try cache.to(.snake, "get_instance_id");
    try std.testing.expectEqualStrings("GetInstanceId", pascal);
    try std.testing.expectEqualStrings("getInstanceId", camel);
    try std.testing.expectEqualStrings("get_instance_id", snake);

    const again = try cache.to(.camel, "get_instance_id");
    try std.testing.expectEqual(camel.ptr, again.ptr);
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const naming = @import("naming");
