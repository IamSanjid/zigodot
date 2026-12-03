//! Editor dock example: a minimal `Control` dock added by `TestEditorPlugin`.

pub const Extends = godot.classes.core.Control;

base: godot.annotations.Base(Extends) = .{},

pub const OnInit = godot.annotations.InitCallback(@This(), onInit);
pub const EnterTree = godot.annotations.Override("_enter_tree", enterTree);

fn onInit(self: *@This()) void {
    // `EditorPlugin.add_control_to_dock` copies the tab title from the control's
    // name when it is added, so the name must exist before that call.
    self.base.get().setName(.fromComptimeLatin1("Example Dock"));
}

fn enterTree(self: *@This()) void {
    var label = godot.construct(godot.classes.core.Label);
    if (label.get() == null) {
        std.log.err("failed to construct the dock label", .{});
        return;
    }
    label.get().?.setText(.fromComptimeLatin1("Content of TestEditorDock."));
    // The dock takes over the label as its child; Node destroys children with it.
    self.base.get().addChild(@ptrCast(label.take().?), .{});
}

const std = @import("std");

const godot = @import("godot");
