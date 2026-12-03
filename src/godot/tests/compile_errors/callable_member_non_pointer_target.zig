// @expect Callable member target must be a single-item pointer to an instance ('*T' or '*const T'); found: 'callable_member_non_pointer_target.MemberTarget'.
//! Probe: a member callable target that is a value instead of a pointer.

const MemberTarget = struct {
    count: u32 = 0,
};

fn punch(self: *MemberTarget, value: i32) i32 {
    _ = value;
    self.count += 1;
    return @intCast(self.count);
}

test "probe" {
    _ = godot.builtins.Callable.fromMemberMethod(
        std.testing.allocator,
        MemberTarget{},
        punch,
        .{},
    ) catch {};
}

const std = @import("std");

const godot = @import("godot");
