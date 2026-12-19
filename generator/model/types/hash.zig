//! Shared string hashing and equality for interner keys.

pub fn hashString(hasher: *std.hash.Wyhash, text: []const u8) void {
    const length: u64 = text.len;
    hasher.update(std.mem.asBytes(&length));
    hasher.update(text);
}

pub fn hashOptionalString(hasher: *std.hash.Wyhash, text: ?[]const u8) void {
    if (text) |value| {
        hasher.update(&.{1});
        hashString(hasher, value);
    } else {
        hasher.update(&.{0});
    }
}

pub fn eqlOptionalString(a: ?[]const u8, b: ?[]const u8) bool {
    const left = a orelse return b == null;
    const right = b orelse return false;
    return std.mem.eql(u8, left, right);
}

const std = @import("std");
