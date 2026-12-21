//! Editor inspector plugin live fixture.
//!
//! `LiveEditorInspector` is a minimal `EditorInspectorPlugin` registered with
//! `addEditorClasses` at the editor initialization level. It declares only the
//! optional `_canHandle` virtual, which claims no object, so adding it to the
//! editor inspector has no effect. `live_editor_plugin.zig` constructs it,
//! registers it as an inspector plugin, and unregisters and releases it during
//! teardown.

/// Inspector plugin the editor plugin fixture registers and removes.
pub const LiveEditorInspector = struct {
    pub const Extends = godot.classes.editor.EditorInspectorPlugin;
    pub const GodotClassName = "LiveEditorInspector";

    base: godot.annotations.Base(Extends) = .{},

    pub fn _canHandle(self: *const @This(), p_object: *godot.classes.core.Object) bool {
        _ = self;
        _ = p_object;
        return false;
    }
};

const godot = @import("godot");
