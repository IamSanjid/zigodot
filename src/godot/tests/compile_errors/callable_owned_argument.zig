// @expect owns decoded or engine storage and cannot be a callable handler argument. Callable handler arguments are call-scoped borrowed; use the borrowed direct type and wrap explicitly inside the handler.
//! Probe: an owning converter argument; closures take call-scoped borrowed arguments.

const Ping = struct {};

fn apply(self: *Ping, resource: godot.ownership.Ref(godot.classes.core.Resource)) void {
    _ = self;
    _ = resource;
}

test "probe" {
    _ = godot.builtins.Callable.fromClosure(std.testing.allocator, Ping{}, apply, .{}) catch {};
}

const std = @import("std");

const godot = @import("godot");
