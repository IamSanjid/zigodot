// @expect addEditorPluginClasses requires 'editor_plugin_wrong_base.Probe' to inherit from EditorPlugin through `Extends`/`Base`.
//! Probe: an editor plugin class must derive from the engine `EditorPlugin`
//! class through `Extends`/`Base`; a plain Node subclass is rejected.

const Probe = struct {
    pub const Extends = godot.classes.core.Node;
    base: godot.annotations.Base(Extends) = .{},
};

fn probe(registry: *godot.Registry, class_registration: godot.registration.ClassRegistration) void {
    registry.addEditorPluginClasses(.{Probe}, .{}, class_registration) catch {};
}

test "editor plugin class must inherit EditorPlugin" {
    _ = &probe;
}

const godot = @import("godot");
