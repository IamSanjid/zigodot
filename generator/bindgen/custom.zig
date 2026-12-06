pub const default_root = "generator/bindgen/custom";

pub const ExtensionSection = shared.ExtensionSection;
pub const Sections = shared.Sections;
pub const declaresAny = shared.declaresAny;
pub const writeRaw = text.writeRaw;
pub const writeIndented = text.writeIndented;

pub fn readForOutput(
    arena: Allocator,
    io: Io,
    root: []const u8,
    relative_path: []const u8,
) !?Sections {
    return shared.read(arena, io, root, relative_path);
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const text = @import("../emit/text.zig");
const shared = @import("../overlay/custom.zig");
