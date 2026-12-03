// @expect member function expected 2 argument(s), found 1
//! Probe: custom-setter `Property.set` takes the owner; calling it without the
//! owner is rejected by the setter signature.

const Probe = struct {
    value: godot.annotations.Property(u32, .{
        .usage = .none,
        .set = setValue,
    }) = .init(0),

    fn setValue(self: *@This(), stored: u32) void {
        self.value.value = stored;
    }
};

test "custom property set without owner" {
    var owner: Probe = .{};
    owner.value.set(1);
}

const godot = @import("godot");
