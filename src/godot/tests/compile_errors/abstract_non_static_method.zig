// @expect Abstract class 'abstract_non_static_method.Probe' declares non-static method 'ping': an abstract class has no instance, so only static methods can be registered. Mark it '.is_static = true' or drop '.is_abstract'.
//! Probe: an abstract class rejects non-static methods because it has no
//! instance to dispatch them on.

const Probe = struct {
    pub const Extends = godot.classes.core.Node;

    pub const RegMethods = godot.annotations.Methods(.{
        godot.annotations.Method(.ping, .{}),
    });

    pub fn ping(self: *@This()) void {
        _ = self;
    }
};

fn probe(registry: *godot.Registry, class_registration: godot.registration.ClassRegistration) void {
    registry.addClasses(.{Probe}, .{ .is_abstract = true }, class_registration) catch {};
}

test "abstract class non-static method" {
    _ = &probe;
}

const godot = @import("godot");
