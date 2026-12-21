// @expect declare a revert function instead
//! Probe: `.default` cannot materialize an owning value that needs cleanup.

const Probe = struct {
    value: godot.annotations.Property(godot.builtins.String, .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
        .revert = .default,
    }) = .init(undefined),
};

comptime {
    _ = @FieldType(Probe, "value");
}

const godot = @import("godot");
