// @expect Callable .is_valid = .object_scoped is only allowed in fromMemberMethodWithObject; object liveness needs a bound object.
//! Probe: object-scoped validity on an object-less member callable.

const MemberTarget = struct {
    count: u32 = 0,
};

fn punch(self: *MemberTarget) void {
    self.count += 1;
}

test "probe" {
    var target = MemberTarget{};
    _ = godot.builtins.Callable.fromMemberMethod(
        std.testing.allocator,
        &target,
        punch,
        .{ .is_valid = .object_scoped },
    ) catch {};
}

const std = @import("std");

const godot = @import("godot");
