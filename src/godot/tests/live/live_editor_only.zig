//! Editor-only live fixture.
//!
//! `LiveEditorOnly` is registered with `addEditorClasses` at the editor
//! initialization level, so the runtime registers it only inside the editor and
//! never dispatches `editor_add_plugin` for it. A game process never sees it;
//! the editor fixture (`live_editor_plugin.zig`) asserts it is present in
//! ClassDB and derives from `Node`, not `EditorPlugin`.

pub const LiveEditorOnly = struct {
    pub const Extends = godot.classes.core.Node;
    pub const GodotClassName = "LiveEditorOnly";

    base: godot.annotations.Base(Extends) = .{},
};

const godot = @import("godot");
