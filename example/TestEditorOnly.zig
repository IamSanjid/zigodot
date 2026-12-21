//! Minimal editor-only example: a plain helper class registered by
//! `addEditorClasses`, so it exists only inside the editor and is never added
//! as a plugin. See `example/entrypoint.zig`.

pub const Extends = godot.classes.core.Node;

base: godot.annotations.Base(Extends) = .{},

const godot = @import("godot");
