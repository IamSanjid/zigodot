//! Coverage for the generic `godot.reflect` meta helpers.

test "isOptionalSingleItemPointer accepts single-item pointer optionals only" {
    try std.testing.expect(reflect.isOptionalSingleItemPointer(?*u32));
    try std.testing.expect(reflect.isOptionalSingleItemPointer(?*const u32));
    try std.testing.expect(reflect.isOptionalSingleItemPointer(?*anyopaque));
    try std.testing.expect(!reflect.isOptionalSingleItemPointer(*u32));
    try std.testing.expect(!reflect.isOptionalSingleItemPointer(*const u32));
    try std.testing.expect(!reflect.isOptionalSingleItemPointer(u32));
    try std.testing.expect(!reflect.isOptionalSingleItemPointer(?u32));
    try std.testing.expect(!reflect.isOptionalSingleItemPointer(?[*]u32));
    try std.testing.expect(!reflect.isOptionalSingleItemPointer(?[*:0]u32));
    try std.testing.expect(!reflect.isOptionalSingleItemPointer(?[*c]u32));
    try std.testing.expect(!reflect.isOptionalSingleItemPointer(?[]u32));
}

const std = @import("std");

const godot = @import("../../godot.zig");
const reflect = godot.reflect;
