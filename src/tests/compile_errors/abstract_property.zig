// @expect Abstract class 'abstract_property.Probe' declares Property field 'health': an abstract class has no instance, so property fields are rejected. Remove the field or drop '.is_abstract'.
//! Probe: an abstract class rejects `Property` fields because it has no instance.

const Probe = struct {
    pub const Extends = godot.classes.core.Node;

    health: godot.annotations.Property(i32, .{ .usage = .exported }) = .init(1),
};

fn probe(registry: *godot.Registry, class_registration: godot.registration.ClassRegistration) void {
    registry.addClasses(.{Probe}, .{ .is_abstract = true }, class_registration) catch {};
}

test "abstract class property field" {
    _ = &probe;
}

const godot = @import("godot");
