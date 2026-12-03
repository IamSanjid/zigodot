// @expect Abstract class 'abstract_property_groups.Probe' declares a PropertyGroups marker: an abstract class has no instance or properties, so property groups are rejected. Remove the marker or drop '.is_abstract'.
//! Probe: an abstract class rejects a `PropertyGroups` marker because it has no
//! properties or instance.

const Probe = struct {
    pub const Extends = godot.classes.core.Node;

    pub const Groups = godot.annotations.PropertyGroups(.{
        .{ .name = "Stats", .fields = .{"health"} },
    });
};

fn probe(registry: *godot.Registry, class_registration: godot.registration.ClassRegistration) void {
    registry.addClasses(.{Probe}, .{ .is_abstract = true }, class_registration) catch {};
}

test "abstract class PropertyGroups marker" {
    _ = &probe;
}

const godot = @import("godot");
