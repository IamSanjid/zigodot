// @expect Abstract class 'abstract_override.Probe' declares Override 'Ready': an abstract class has no instance, so instance annotations are rejected. Remove the declaration or drop '.is_abstract'.
//! Probe: an abstract class rejects `Override` declarations because it has no
//! instance whose virtuals could be dispatched.

const Probe = struct {
    pub const Extends = godot.classes.core.Node;

    pub const Ready = godot.annotations.Override("_ready", ready);

    fn ready(self: *@This()) void {
        _ = self;
    }
};

fn probe(registry: *godot.Registry, class_registration: godot.registration.ClassRegistration) void {
    registry.addClasses(.{Probe}, .{ .is_abstract = true }, class_registration) catch {};
}

test "abstract class virtual override" {
    _ = &probe;
}

const godot = @import("godot");
