// @expect Callable object must be an engine object pointer, not extension class 'callable_object_extension.Extension' pointer '*callable_object_extension.Extension'; pass the extension's engine base pointer instead.
//! Probe: an extension-class pointer as the callable's target object.

const Extension = struct {
    pub const Extends = godot.classes.core.Node;
};

fn onPing(self: *u32) void {
    _ = self;
}

test "probe" {
    _ = godot.builtins.Callable.fromClosureWithObject(
        std.testing.allocator,
        @as(u32, 0),
        onPing,
        @as(*Extension, undefined),
        .{},
    ) catch {};
}

const std = @import("std");

const godot = @import("godot");
