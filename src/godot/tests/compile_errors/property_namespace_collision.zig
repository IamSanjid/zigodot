// @expect declares engine member name 'get_health' twice: the generated getter of field 'health' collides with method 'get_health'. Rename one of them.
//! Probe: a generated property accessor name collides with a user method name.

const Probe = struct {
    pub const RegMethods = godot.annotations.Methods(.{
        godot.annotations.Method(.getHealth, .{}),
    });

    health: godot.annotations.Property(i32, .{ .usage = .none }) = .init(0),

    pub fn getHealth(self: *@This()) void {
        _ = self;
    }
};

test "property accessor namespace collision" {
    _ = godot.registration.classdb.postRegistrationCallback(Probe);
}

const godot = @import("godot");
