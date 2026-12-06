pub fn emit(writer: *Io.Writer, handle: interface_plan.Handle) !void {
    try common.writeDeprecated(writer, handle.header.deprecated, 0, 3);
    try common.writeDesc(writer, handle.header.description, 0, 3);
    try writer.print("pub const {s} = gdi.{s};\n", .{ handle.zig_name, handle.header.name });
}

const std = @import("std");
const Io = std.Io;

const common = @import("common.zig");
const interface_plan = @import("interface_plan.zig");
