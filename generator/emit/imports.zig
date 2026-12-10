pub fn contains(list: []const []const u8, name: []const u8) bool {
    return nameInList(list, name);
}

fn nameInList(list: []const []const u8, name: []const u8) bool {
    for (list) |existing| {
        if (std.mem.eql(u8, existing, name)) return true;
    }
    return false;
}

test "contains checks arbitrary name lists" {
    const list = [_][]const u8{ "get_node", "set_name" };
    try std.testing.expect(contains(&list, "set_name"));
    try std.testing.expect(!contains(&list, "translate"));
}

const std = @import("std");
