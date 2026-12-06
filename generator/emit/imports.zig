pub const NameSet = struct {
    names: [max_names][]const u8 = undefined,
    count: usize = 0,

    pub const max_names = 512;

    pub fn add(self: *NameSet, name: []const u8) !void {
        if (self.contains(name)) return;
        if (self.count == max_names) return error.TooManyImports;
        self.names[self.count] = name;
        self.count += 1;
    }

    pub fn contains(self: *const NameSet, name: []const u8) bool {
        return nameInList(self.items(), name);
    }

    pub fn items(self: *const NameSet) []const []const u8 {
        return self.names[0..self.count];
    }
};

pub fn contains(list: []const []const u8, name: []const u8) bool {
    return nameInList(list, name);
}

fn nameInList(list: []const []const u8, name: []const u8) bool {
    for (list) |existing| {
        if (std.mem.eql(u8, existing, name)) return true;
    }
    return false;
}

test "NameSet dedupes names and keeps insertion order" {
    var set: NameSet = .{};
    try set.add("b");
    try set.add("a");
    try set.add("b");

    try std.testing.expectEqual(@as(usize, 2), set.items().len);
    try std.testing.expectEqualStrings("b", set.items()[0]);
    try std.testing.expectEqualStrings("a", set.items()[1]);
    try std.testing.expect(set.contains("a"));
    try std.testing.expect(!set.contains("c"));
}

test "NameSet reports overflow" {
    var storage: [NameSet.max_names][4]u8 = undefined;
    var set: NameSet = .{};
    for (0..NameSet.max_names) |index| {
        try set.add(try std.fmt.bufPrint(&storage[index], "{d}", .{index}));
    }
    try std.testing.expectError(error.TooManyImports, set.add("overflow"));
}

test "contains checks arbitrary name lists" {
    const list = [_][]const u8{ "get_node", "set_name" };
    try std.testing.expect(contains(&list, "set_name"));
    try std.testing.expect(!contains(&list, "translate"));
}

const std = @import("std");
