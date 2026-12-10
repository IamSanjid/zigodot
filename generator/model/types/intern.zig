pub fn Interner(comptime T: type, comptime Id: type, comptime Context: type) type {
    return struct {
        arena: Allocator,

        entries: std.ArrayList(T) = .empty,

        ids: std.HashMapUnmanaged(T, Id, Context, std.hash_map.default_max_load_percentage) = .empty,

        pub fn init(arena: Allocator) @This() {
            return .{ .arena = arena };
        }

        pub fn intern(self: *@This(), value: T) Allocator.Error!Id {
            const gop = try self.ids.getOrPutContext(self.arena, value, .{});
            if (gop.found_existing) return gop.value_ptr.*;
            const id: Id = @fromBackingInt(@intCast(self.entries.items.len));
            try self.entries.append(self.arena, value);
            gop.value_ptr.* = id;
            return id;
        }

        pub fn get(self: *const @This(), id: Id) T {
            return self.entries.items[@backingInt(id)];
        }

        pub fn lookup(self: *const @This(), value: T) ?Id {
            return self.ids.getContext(value, .{});
        }

        pub fn len(self: *const @This()) usize {
            return self.entries.items.len;
        }
    };
}

const std = @import("std");
const Allocator = std.mem.Allocator;
