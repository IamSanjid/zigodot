// @expect Callable .cleanup must be a non-generic function taking ('*callable.MemberContext(*callable_member_bad_hook.MemberTarget)') and returning 'void'; found: 'fn (*callable_member_bad_hook.MemberTarget) void'.
//! Probe: a member callable cleanup hook that receives the target instead of the
//! boxed MemberContext.

const MemberTarget = struct {
    count: u32 = 0,
};

fn punch(self: *MemberTarget) void {
    self.count += 1;
}

fn cleanup(target: *MemberTarget) void {
    target.count = 0;
}

test "probe" {
    var target = MemberTarget{};
    _ = godot.builtins.Callable.fromMemberMethod(
        std.testing.allocator,
        &target,
        punch,
        .{ .cleanup = cleanup },
    ) catch {};
}

const std = @import("std");

const godot = @import("godot");
