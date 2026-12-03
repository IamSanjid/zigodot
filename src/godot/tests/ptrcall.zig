//! Direct ptrcall slot primitives: type dispatch and slot width.
//!
//! Compile-only analysis covers the object and extension dispatch; the runtime
//! test only touches an integer slot, which needs no engine.

/// Extension class used to analyze engine-base resolution in ptrcall slots.
const ExtensionNode = struct {
    pub const Extends = godot.classes.core.Node;

    base: godot.annotations.Base(Extends) = .{},
};

fn analyzeDispatch() void {
    ptrcall.encodeDirectPtr(i32, undefined, null);
    _ = ptrcall.decodeDirectPtr(i32, null);
    ptrcall.encodeDirectPtr(?*godot.classes.core.Node, null, null);
    _ = ptrcall.decodeDirectPtr(*godot.classes.core.Node, null);
    ptrcall.encodeDirectPtr(?*godot.classes.core.RefCounted, null, null);
    _ = ptrcall.decodeDirectPtr(?*godot.classes.core.RefCounted, null);
    ptrcall.encodeDirectPtr(?*ExtensionNode, null, null);
    ptrcall.encodeDirectPtr(*ExtensionNode, undefined, null);
    _ = ptrcall.decodeDirectPtr(?*ExtensionNode, null);

    // Owned object references are adopted by the slot without ref_set_object;
    // extension classes resolve to their engine base.
    ptrcall.writeOwnedObject(?*godot.classes.core.Node, null, null);
    ptrcall.writeOwnedObject(*godot.classes.core.Node, undefined, null);
    ptrcall.writeOwnedObject(?*godot.classes.core.RefCounted, null, null);
    ptrcall.writeOwnedObject(?*ExtensionNode, null, null);
    ptrcall.writeOwnedObject(*ExtensionNode, undefined, null);
}

comptime {
    _ = &analyzeDispatch;
}

test "integer slot round-trips" {
    var slot: i64 = 0;
    ptrcall.encodeDirectPtr(i32, -3, @ptrCast(&slot));
    try std.testing.expectEqual(@as(i32, -3), ptrcall.decodeDirectPtr(i32, @ptrCast(&slot)));
}

test "writeOwnedObject writes a null optional object slot" {
    var slot: ?*godot.classes.core.Node = @as(*godot.classes.core.Node, undefined);
    ptrcall.writeOwnedObject(?*godot.classes.core.Node, null, @ptrCast(&slot));
    try std.testing.expect(slot == null);
}

test "null argument slots decode as nil Variant or null optional" {
    const nil = ptrcall.decodeDirectPtr(godot.builtins.Variant, null);
    try std.testing.expect(nil.tag == .nil);
    try std.testing.expect(ptrcall.decodeDirectPtr(?*godot.classes.core.Node, null) == null);
    try std.testing.expect(ptrcall.decodeDirectPtr(?*godot.classes.core.RefCounted, null) == null);
}

const std = @import("std");

const godot = @import("../godot.zig");
const ptrcall = @import("../ptrcall.zig");
