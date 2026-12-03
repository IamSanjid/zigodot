// @expect Abstract class 'abstract_base_marker.Probe' declares Base marker field 'base': an abstract class has no instance, so a base marker is rejected. Remove the field or drop '.is_abstract'.
//! Probe: an abstract class rejects a `Base` marker field because it has no
//! instance to hold the parent pointer.

const Probe = struct {
    pub const Extends = godot.classes.core.Node;

    base: godot.annotations.Base(Extends) = .{},
};

fn probe(registry: *godot.Registry, class_registration: godot.registration.ClassRegistration) void {
    registry.addClasses(.{Probe}, .{ .is_abstract = true }, class_registration) catch {};
}

test "abstract class Base marker field" {
    _ = &probe;
}

const godot = @import("godot");
