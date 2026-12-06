pub fn emit(
    writer: *Io.Writer,
    initialization: Options.MemberInitialization,
    structure: interface_plan.Structure,
) !void {
    try common.writeDeprecated(writer, structure.header.deprecated, 0, 3);
    try common.writeDesc(writer, structure.header.description, 0, 3);

    try writer.print("pub const {s} = extern struct {{\n", .{structure.zig_name});
    for (structure.members) |member| {
        try common.writeDesc(writer, member.description, 4, 3);
        try writer.writeAll("    ");
        try common.writeField(writer, member.name);
        try writer.writeAll(": ");
        try writer.writeAll(member.zig);

        switch (initialization) {
            .none => {},
            .undefined => try writer.writeAll(" = undefined"),
            .zero => try writer.print(" = @import(\"std\").mem.zeroes({s})", .{member.zig}),
        }

        try writer.writeAll(",\n");
    }
    try writer.writeAll("};\n");
}

test "struct member initialization follows the option" {
    const members = [_]interface_plan.Member{
        .{ .name = "count", .zig = "i32" },
        .{ .name = "info", .zig = "?*PropertyInfo" },
    };
    const structure: interface_plan.Structure = .{
        .header = .{ .name = "GDExtensionTest" },
        .zig_name = "Test",
        .members = &members,
    };

    const cases = [_]struct { mode: Options.MemberInitialization, expected: []const u8 }{
        .{
            .mode = .none,
            .expected =
            \\pub const Test = extern struct {
            \\    count: i32,
            \\    info: ?*PropertyInfo,
            \\};
            \\
            ,
        },
        .{
            .mode = .undefined,
            .expected =
            \\pub const Test = extern struct {
            \\    count: i32 = undefined,
            \\    info: ?*PropertyInfo = undefined,
            \\};
            \\
            ,
        },
        .{
            .mode = .zero,
            .expected =
            \\pub const Test = extern struct {
            \\    count: i32 = @import("std").mem.zeroes(i32),
            \\    info: ?*PropertyInfo = @import("std").mem.zeroes(?*PropertyInfo),
            \\};
            \\
            ,
        },
    };

    for (cases) |case| {
        var aw: Io.Writer.Allocating = .init(std.testing.allocator);
        defer aw.deinit();
        try emit(&aw.writer, case.mode, structure);
        try std.testing.expectEqualStrings(case.expected, aw.writer.buffered());
    }
}

const std = @import("std");
const Io = std.Io;

const Options = @import("Options.zig");
const common = @import("common.zig");
const interface_plan = @import("interface_plan.zig");
