pub fn writeClassImportsTail(writer: *Io.Writer, planned: *const Class) !void {
    if (!std.mem.eql(u8, planned.zig_class_name, planned.name)) {
        try writer.print("const {s} = {s};\n", .{ planned.zig_class_name, planned.name });
    }

    for (planned.imports.entries) |entry| {
        if (std.mem.eql(u8, entry.name, planned.name)) continue;
        try writer.print("const {s} = @import(\"{s}\").{s};\n", .{ entry.zig_name, entry.path, entry.name });
    }
}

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
const Io = std.Io;

const plan_model = @import("../model/plan.zig");
const Class = plan_model.Class;
