// @expect Callable member target is const ('*const callable_member_receiver_mismatch.MemberTarget'), so the method receiver must be '*const callable_member_receiver_mismatch.MemberTarget'; found: *callable_member_receiver_mismatch.MemberTarget.
//! Probe: a const member callable target paired with a mutable method receiver.

const MemberTarget = struct {
    count: u32 = 0,
};

fn punch(self: *MemberTarget, value: i32) i32 {
    _ = value;
    self.count += 1;
    return @intCast(self.count);
}

test "probe" {
    const target = MemberTarget{};
    _ = godot.builtins.Callable.fromMemberMethod(
        std.testing.allocator,
        &target,
        punch,
        .{},
    ) catch {};
}

const std = @import("std");

const godot = @import("godot");
