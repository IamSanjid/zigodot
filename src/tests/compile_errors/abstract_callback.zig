// @expect Abstract class 'abstract_callback.Probe' declares InitCallback 'OnInit': an abstract class has no instance, so instance annotations are rejected. Remove the declaration or drop '.is_abstract'.
//! Probe: an abstract class rejects instance callback declarations because it
//! has no instance to call them on.

const Probe = struct {
    pub const Extends = godot.classes.core.Node;

    pub const OnInit = godot.annotations.InitCallback(@This(), onInit);

    fn onInit(self: *@This()) void {
        _ = self;
    }
};

fn probe(registry: *godot.Registry, class_registration: godot.registration.ClassRegistration) void {
    registry.addClasses(.{Probe}, .{ .is_abstract = true }, class_registration) catch {};
}

test "abstract class instance callback" {
    _ = &probe;
}

const godot = @import("godot");
