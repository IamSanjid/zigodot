// @expect ClassOptions.is_abstract cannot combine with auto_onready: an abstract class has no instance to initialize OnReady fields on.
//! Probe: an abstract class group cannot enable auto OnReady; it has no instance
//! lifecycle.

const Probe = struct {
    pub const Extends = godot.classes.core.Node;
};

fn probe(registry: *godot.Registry, class_registration: godot.registration.ClassRegistration) void {
    registry.addClasses(.{Probe}, .{
        .is_abstract = true,
        .auto_onready = true,
    }, class_registration) catch {};
}

test "abstract and auto OnReady class options" {
    _ = &probe;
}

const godot = @import("godot");
