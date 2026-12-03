// @expect ClassOptions.is_abstract cannot combine with is_virtual: ClassDB::is_virtual() checks can_instantiate(), which an abstract class never satisfies.
//! Probe: an abstract class group cannot also be virtual; `ClassDB::is_virtual()`
//! requires `can_instantiate()`, which an abstract class never satisfies.

const Probe = struct {
    pub const Extends = godot.classes.core.Node;
};

fn probe(registry: *godot.Registry, class_registration: godot.registration.ClassRegistration) void {
    registry.addClasses(.{Probe}, .{
        .is_abstract = true,
        .is_virtual = true,
    }, class_registration) catch {};
}

test "abstract and virtual class options" {
    _ = &probe;
}

const godot = @import("godot");
