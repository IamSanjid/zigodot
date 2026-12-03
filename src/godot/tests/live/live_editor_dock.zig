//! Editor dock live fixture.
//!
//! `LiveEditorDock` is a minimal `Control` registered with `addEditorClasses`
//! at the editor initialization level, so the runtime registers it in ClassDB
//! without a plugin dispatch. `live_editor_plugin.zig` constructs it, adds it
//! as a left dock, and removes and destroys it during teardown.

/// Control the editor plugin fixture adds as a dock.
pub const LiveEditorDock = struct {
    pub const Extends = godot.classes.core.Control;
    pub const GodotClassName = "LiveEditorDock";

    base: godot.annotations.Base(Extends) = .{},
};

const godot = @import("godot");
