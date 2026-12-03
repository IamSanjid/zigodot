// @expect declares '.revert = .default', but the field has no comptime default value. Initialize it with '= .init(...)' or declare a revert function.
//! Probe: `.default` needs a comptime field default.

const Probe = struct {
    value: godot.annotations.Property(i32, .{
        .usage = .exported,
        .revert = .default,
    }),
};

comptime {
    _ = godot.annotations.property.descriptors(Probe);
}

const godot = @import("godot");
