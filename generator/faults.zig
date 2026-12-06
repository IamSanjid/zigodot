pub const enabled = builtin.is_test;

pub var fail_after_render_units: ?usize = null;

pub var render_units: usize = 0;

pub fn reset() void {
    fail_after_render_units = null;
    render_units = 0;
}

pub fn afterRenderUnit() !void {
    if (!enabled) return;
    render_units += 1;
    if (fail_after_render_units) |limit| {
        if (render_units >= limit) return error.TestInjectedRenderFailure;
    }
}

test "render failure hook trips at the configured unit" {
    if (!enabled) return;
    reset();
    defer reset();

    fail_after_render_units = 2;
    try afterRenderUnit();
    try std.testing.expectError(error.TestInjectedRenderFailure, afterRenderUnit());
    try std.testing.expectEqual(@as(usize, 2), render_units);
}

const std = @import("std");
const builtin = @import("builtin");
