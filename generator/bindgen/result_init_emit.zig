pub fn writeResultInitializer(
    writer: *Io.Writer,
    init: plan.ResultInit,
    zig_type: []const u8,
    dispatcher_expr: []const u8,
) !void {
    switch (init) {
        .undefined => try writer.writeAll("undefined"),
        .nil => try writer.print("{s}.nil", .{zig_type}),
        .init => try writer.print("{s}.init({s})", .{ zig_type, dispatcher_expr }),
    }
}

const std = @import("std");
const Io = std.Io;

const model = @import("../model.zig");
const plan = model.plan;
