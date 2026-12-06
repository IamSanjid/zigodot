pub fn writePrimitive(writer: *Io.Writer, member: builtin_member.Type) !bool {
    const zig = member.primitiveZig() orelse return false;
    try writer.writeAll(zig);
    return true;
}

test "writePrimitive renders only scalar member types" {
    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();

    for ([_]builtin_member.Type{ .f32, .f64, .i32, .i64, .boolean }) |member| {
        try std.testing.expect(try writePrimitive(&aw.writer, member));
    }
    try std.testing.expectEqualStrings("f32f64i32i64bool", aw.writer.buffered());

    try std.testing.expect(!try writePrimitive(&aw.writer, .{ .builtin = "Vector3" }));
    try std.testing.expectEqualStrings("f32f64i32i64bool", aw.writer.buffered());
}

const std = @import("std");
const Io = std.Io;

const builtin_member = @import("../model/builtin_member.zig");
