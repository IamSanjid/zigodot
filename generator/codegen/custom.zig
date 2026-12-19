pub const default_root = "generator/codegen/custom";

pub const Sections = shared.Sections;
pub const Section = shared.Section;
pub const Cache = shared.Reader;
pub const read = shared.readWithCache;
pub const writeRaw = text.writeRaw;
pub const writeIndented = text.writeIndented;

pub fn warnUnsupportedArtifacts(arena: Allocator, io: Io, root: []const u8) !void {
    for (output.owned_files) |relative_path| {
        const path = try std.fs.path.join(arena, &.{ root, relative_path });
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
const emit = @import("../emit.zig");
const text = emit.text;
const overlay_mod = @import("../overlay.zig");
const shared = overlay_mod.custom;
const output = @import("output.zig");
