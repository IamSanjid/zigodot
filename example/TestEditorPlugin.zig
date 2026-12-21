//! Minimal editor plugin example: logs its tree lifecycle and adds a dock and
//! an inspector plugin. It is registered only inside the editor; see
//! `example/entrypoint.zig`.

pub const Extends = godot.classes.editor.EditorPlugin;

base: godot.annotations.Base(Extends) = .{},

dock: godot.ownership.Owned(TestEditorDock) = .empty,
inspector: godot.ownership.Ref(TestInspectorPlugin) = .empty,

pub const EnterTree = godot.annotations.Override("_enter_tree", enterTree);
pub const ExitTree = godot.annotations.Override("_exit_tree", exitTree);
pub const OnDeinit = godot.annotations.DeinitCallback(@This(), onDeinit);

fn enterTree(self: *@This()) void {
    std.log.info("editor plugin entered the tree: {*}", .{self});

    self.dock = godot.construct(TestEditorDock);
    const dock = self.dock.get() orelse {
        std.log.err("failed to construct the editor dock", .{});
        return;
    };
    self.base.get().addControlToDock(.left_ul, dock.base.get(), .{});

    self.inspector = godot.construct(TestInspectorPlugin);
    const inspector = self.inspector.get() orelse {
        std.log.err("failed to construct the inspector plugin", .{});
        return;
    };
    self.base.get().addInspectorPlugin(inspector.base.get());
}

fn exitTree(self: *@This()) void {
    if (self.inspector.get()) |inspector| {
        self.base.get().removeInspectorPlugin(inspector.base.get());
        self.inspector.deinit();
    }
    if (self.dock.get()) |dock| {
        self.base.get().removeControlFromDocks(dock.base.get());
        self.dock.deinit();
    }
    std.log.info("editor plugin exited the tree: {*}", .{self});
}

fn onDeinit(self: *@This()) void {
    self.inspector.deinit();
    if (self.dock.get()) |dock| {
        if (dock.base.get().upcast(godot.classes.core.Node).getParent() == null) {
            self.dock.deinit();
        }
    }
}

const std = @import("std");

const godot = @import("godot");

const TestEditorDock = @import("TestEditorDock.zig");
const TestInspectorPlugin = @import("TestInspectorPlugin.zig");
