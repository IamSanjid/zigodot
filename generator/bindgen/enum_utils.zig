pub const extra_prefixes = [_][]const u8{ "ERROR_", "FLAGS_", "FLAG_", "INITIALIZATION_", "ERR_" };

pub fn variantName(name: []const u8, prefix_len: usize) []const u8 {
    var rest = name[prefix_len..];
    for (extra_prefixes) |prefix| {
        if (rest.len > prefix.len and std.mem.startsWith(u8, rest, prefix)) {
            rest = rest[prefix.len..];
            break;
        }
    }
    return rest;
}

const std = @import("std");
