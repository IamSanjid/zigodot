// @expect Property<i32> .index must not be negative; omit the option for a non-indexed property
//! Probe: `.index` must be a non-negative integer literal.

const Probe = struct {
    value: godot.annotations.Property(i32, .{ .usage = .none, .index = -1 }) = .init(0),
};

comptime {
    _ = @FieldType(Probe, "value");
}

const godot = @import("godot");
