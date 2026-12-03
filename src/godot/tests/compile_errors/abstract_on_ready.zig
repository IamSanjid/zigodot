// @expect Abstract class 'abstract_on_ready.Probe' declares OnReady field 'child': an abstract class has no instance, so OnReady fields are rejected. Remove the field or drop '.is_abstract'.
//! Probe: an abstract class rejects `OnReady` fields because it has no instance.

const Probe = struct {
    pub const Extends = godot.classes.core.Node;

    child: godot.annotations.OnReady(godot.classes.core.Node).Node("./Child"),
};

fn probe(registry: *godot.Registry, class_registration: godot.registration.ClassRegistration) void {
    registry.addClasses(.{Probe}, .{ .is_abstract = true }, class_registration) catch {};
}

test "abstract class OnReady field" {
    _ = &probe;
}

const godot = @import("godot");
