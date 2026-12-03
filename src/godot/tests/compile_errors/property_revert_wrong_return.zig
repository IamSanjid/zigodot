// @expect Property<i32> .revert must return i32, found: u32
//! Probe: a revert hook returns the declared property value type.

const Probe = struct {
    value: godot.annotations.Property(i32, .{
        .usage = .none,
        .revert = revertValue,
    }) = .init(0),

    fn revertValue(_: *const @This()) u32 {
        return 0;
    }
};

comptime {
    _ = @FieldType(Probe, "value");
}

const godot = @import("godot");
