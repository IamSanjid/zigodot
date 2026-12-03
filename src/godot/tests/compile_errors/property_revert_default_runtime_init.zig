// @expect Declare a revert function instead.
//! Probe: `.default` needs the comptime field default, so a runtime `.init`
//! initializer cannot be combined with it.

const Probe = struct {
    value: godot.annotations.Property(i32, .{
        .usage = .none,
        .revert = .default,
    }).Init(initialValue, .{}) = .init(0),

    fn initialValue() i32 {
        return 0;
    }
};

comptime {
    _ = @FieldType(Probe, "value");
}

const godot = @import("godot");
