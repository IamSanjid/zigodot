// @expect *property_revert_owner_mutable.Probe
//! Probe: a revert hook receives the owner as `*const Owner`, never `*Owner`.

const Probe = struct {
    value: godot.annotations.Property(i32, .{
        .usage = .none,
        .revert = revertValue,
    }) = .init(0),

    fn revertValue(_: *@This()) i32 {
        return 0;
    }
};

comptime {
    _ = godot.annotations.property.descriptors(Probe);
}

const godot = @import("godot");
