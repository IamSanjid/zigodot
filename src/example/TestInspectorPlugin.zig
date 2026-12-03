//! Editor inspector plugin example: claims the `TestNode` class only.

pub const Extends = godot.classes.editor.EditorInspectorPlugin;

base: godot.annotations.Base(Extends) = .{},

pub fn _canHandle(self: *const @This(), p_object: *godot.classes.core.Object) bool {
    _ = self;
    return p_object.isClass(.fromComptimeLatin1("TestNode"));
}

const godot = @import("godot");
