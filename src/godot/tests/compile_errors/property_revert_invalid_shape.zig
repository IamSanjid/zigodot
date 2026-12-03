// @expect must accept exactly one owner parameter ('*const Owner'), found 2 parameters
//! Probe: a revert hook takes exactly the owner pointer.

const Probe = struct {
    value: godot.annotations.Property(i32, .{
        .usage = .exported,
        .revert = revertValue,
    }) = .init(0),

    fn revertValue(_: *const @This(), _: i32) i32 {
        return 0;
    }
};

comptime {
    _ = @FieldType(Probe, "value");
}

const godot = @import("godot");
