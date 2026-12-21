// @expect ClassOptions.is_abstract cannot combine with auto_property_cleanup: an abstract class has no instance life cycle to clean up.
//! Probe: an abstract class group cannot enable auto property cleanup; it has no
//! instance lifecycle.

const Probe = struct {
    pub const Extends = godot.classes.core.Node;
};

fn probe(registry: *godot.Registry, class_registration: godot.registration.ClassRegistration) void {
    registry.addClasses(.{Probe}, .{
        .is_abstract = true,
        .auto_property_cleanup = true,
    }, class_registration) catch {};
}

test "abstract and auto property cleanup class options" {
    _ = &probe;
}

const godot = @import("godot");
