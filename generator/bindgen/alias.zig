pub fn emit(writer: *Io.Writer, alias: interface_plan.Alias) !void {
    try common.writeDeprecated(writer, alias.header.deprecated, 0, 3);
    try common.writeDesc(writer, alias.header.description, 0, 3);
    try writer.print("pub const {s} = {s};\n", .{ alias.zig_name, alias.target });
}

test "aliases write the planned target and keep their metadata" {
    const cases = [_]struct { alias: interface_plan.Alias, expected: []const u8 }{
        .{
            .alias = .{
                .header = .{
                    .name = "GDExtensionClassCreationInfo5",
                },
                .zig_name = "ClassCreationInfo5",
                .target = "ClassCreationInfo4",
            },
            .expected = "pub const ClassCreationInfo5 = ClassCreationInfo4;\n",
        },
        .{
            .alias = .{
                .header = .{
                    .name = "GDExtensionBool",
                },
                .zig_name = "Bool",
                .target = "u8",
            },
            .expected = "pub const Bool = u8;\n",
        },
        .{
            .alias = .{
                .header = .{
                    .name = "GDExtensionCStr",
                },
                .zig_name = "CStr",
                .target = "[*c]const u8",
            },
            .expected = "pub const CStr = [*c]const u8;\n",
        },
        .{
            .alias = .{
                .header = .{
                    .name = "GDExtensionOldAlias",
                    .description = &.{"Use the new alias."},
                    .deprecated = .{ .since = "4.2", .replace_with = "NewAlias" },
                },
                .zig_name = "OldAlias",
                .target = "NewAlias",
            },
            .expected =
            \\/// Deprecated since 4.2, in favor of NewAlias.
            \\/// Use the new alias.
            \\pub const OldAlias = NewAlias;
            \\
            ,
        },
    };

    for (cases) |case| {
        var aw: Io.Writer.Allocating = .init(std.testing.allocator);
        defer aw.deinit();
        try emit(&aw.writer, case.alias);
        try std.testing.expectEqualStrings(case.expected, aw.writer.buffered());
    }
}

const std = @import("std");
const Io = std.Io;

const common = @import("common.zig");
const interface_plan = @import("interface_plan.zig");
