pub const Sections = shared.Sections;
pub const Section = shared.Section;
pub const writeRaw = text.writeRaw;
pub const writeIndented = text.writeIndented;

pub fn read(arena: Allocator, io: Io, relative_path: []const u8) !?Sections {
    return shared.read(arena, io, "generator/codegen/custom", relative_path);
}

pub fn warnUnsupportedArtifacts(arena: Allocator, io: Io) !void {
    const relative_paths = [_][]const u8{
        "constants.zig",
        "enums.zig",
        "native.zig",
        "singletons.zig",
    };
    for (relative_paths) |relative_path| {
        const path = try std.fs.path.join(arena, &.{ "generator/codegen/custom", relative_path });
        _ = Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        diagnostics.warn(
            .overlay_not_handled,
            .{ .input = .generator, .path = path },
            "Custom overlay `{s}` is not handled yet; ignoring it.",
            .{path},
        );
    }
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const diagnostics = @import("../diagnostics.zig");
const text = @import("../emit/text.zig");
const shared = @import("../overlay/custom.zig");
