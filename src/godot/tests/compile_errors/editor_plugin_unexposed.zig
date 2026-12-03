// @expect addEditorPluginClasses requires is_exposed = true: an editor plugin class must be exposed in ClassDB.
//! Probe: an editor plugin cannot be hidden from ClassDB, because the engine
//! instantiates and adds it by class name.

const Probe = struct {
    pub const Extends = godot.classes.editor.EditorPlugin;
    base: godot.annotations.Base(Extends) = .{},
};

fn probe(registry: *godot.Registry, class_registration: godot.registration.ClassRegistration) void {
    registry.addEditorPluginClasses(.{Probe}, .{ .is_exposed = false }, class_registration) catch {};
}

test "editor plugin class must be exposed" {
    _ = &probe;
}

const godot = @import("godot");
