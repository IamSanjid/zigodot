//! Editor-mode live fixture.
//!
//! `LiveEditorPlugin` is registered with `addEditorPluginClasses` at the editor
//! initialization level, so the runtime registers it only inside the editor and
//! then adds it as a plugin. The game-process suite asserts the plugin class is
//! absent there; `test-godot-live-editor` runs the editor and requires the
//! `EDITOR TESTS PASSED` stderr marker this file prints from `_enter_tree`.
//!
//! The checks prove the plugin really entered the editor tree and can drive the
//! editor surfaces it needs: the editor hint is set, `EditorInterface` resolves,
//! the class is in ClassDB and derives from `EditorPlugin`, the editor-only
//! fixtures (`LiveEditorOnly`, `LiveEditorDock`, `LiveEditorInspector`) are
//! registered, and the plugin can construct and install both a dock `Control`
//! and an `EditorInspectorPlugin`, with the dock parented into the editor. A
//! failure prints its reason and quits with exit code 1.
//!
//! `EDITOR TESTS TEARDOWN PASSED` is informational: it shows the plugin removed
//! both fixtures before the runtime unregistered the class. Teardown ordering
//! is covered by the runtime code, so the build step does not require it.

pub const LiveEditorPlugin = struct {
    pub const Extends = godot.classes.editor.EditorPlugin;
    pub const GodotClassName = "LiveEditorPlugin";

    base: godot.annotations.Base(Extends) = .{},

    dock: godot.ownership.Owned(LiveEditorDock) = .empty,
    inspector: godot.ownership.Ref(LiveEditorInspector) = .empty,

    pub const EnterTree = godot.annotations.Override("_enter_tree", enterTree);
    pub const ExitTree = godot.annotations.Override("_exit_tree", exitTree);
    pub const OnDeinit = godot.annotations.DeinitCallback(@This(), onDeinit);

    fn enterTree(self: *@This()) void {
        if (!checkEditorSurface() or !setupEditorFixtures(self)) {
            quitEditor(self, 1);
            return;
        }

        // Plain stderr output: the build step matches this exact marker, so a
        // plugin that never enters the editor tree fails the run. The editor
        // stays up until `--quit-after` ends it, which keeps shutdown in a
        // steady state (quitting from inside plugin setup aborts the scan).
        std.debug.print("EDITOR TESTS PASSED\n", .{});
        std.log.info("live editor plugin entered the editor tree: {*}", .{self});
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
        std.log.info("live editor plugin left the editor tree: {*}", .{self});
        std.debug.print("EDITOR TESTS TEARDOWN PASSED\n", .{});
    }

    fn onDeinit(self: *@This()) void {
        self.inspector.deinit();
        if (self.dock.get()) |dock| {
            if (dock.base.get().upcast(godot.classes.core.Node).getParent() == null) {
                self.dock.deinit();
            }
        }
    }

    /// Every assertion runs only when this class is instantiated by the editor,
    /// so reaching the end proves the plugin lifecycle works end to end.
    fn checkEditorSurface() bool {
        const engine = godot.singletons.Engine.get();
        if (!engine.isEditorHint()) return fail("the process does not report the editor hint");

        const editor_interface_name = godot.builtins.StringName.fromComptimeLatin1("EditorInterface");
        if (!engine.hasSingleton(editor_interface_name)) return fail("the EditorInterface singleton is unreachable");
        // Reaching it through the generated wrapper also covers that path.
        _ = godot.singletons.EditorInterface.get();

        const classdb = godot.singletons.ClassDB.get();
        const class_name = godot.builtins.StringName.fromComptimeLatin1(GodotClassName);
        if (!classdb.classExists(class_name)) return fail("LiveEditorPlugin is not registered in ClassDB");

        const editor_plugin_name = godot.builtins.StringName.fromComptimeLatin1("EditorPlugin");
        if (!classdb.isParentClass(class_name, editor_plugin_name)) return fail("LiveEditorPlugin does not derive from EditorPlugin");

        // Editor-only helper classes register without a plugin add: present in
        // ClassDB, exposed, and derived from `Node`, not `EditorPlugin`.
        const editor_only_name = godot.builtins.StringName.fromComptimeLatin1("LiveEditorOnly");
        if (!classdb.classExists(editor_only_name)) return fail("LiveEditorOnly is not registered in ClassDB");
        if (classdb.isParentClass(editor_only_name, editor_plugin_name)) return fail("LiveEditorOnly must not derive from EditorPlugin");

        const dock_name = godot.builtins.StringName.fromComptimeLatin1("LiveEditorDock");
        if (!classdb.classExists(dock_name)) return fail("LiveEditorDock is not registered in ClassDB");

        const inspector_name = godot.builtins.StringName.fromComptimeLatin1("LiveEditorInspector");
        if (!classdb.classExists(inspector_name)) return fail("LiveEditorInspector is not registered in ClassDB");

        return true;
    }

    /// Constructs both editor fixtures and installs them through the plugin
    /// surfaces; the editor keeps running only when all of that succeeds.
    fn setupEditorFixtures(self: *@This()) bool {
        self.dock = godot.construct(LiveEditorDock);
        const dock = self.dock.get() orelse return fail("failed to construct LiveEditorDock");

        self.inspector = godot.construct(LiveEditorInspector);
        const inspector = self.inspector.get() orelse return fail("failed to construct LiveEditorInspector");

        self.base.get().addControlToDock(.left_ul, dock.base.get(), .{});
        self.base.get().addInspectorPlugin(inspector.base.get());

        if (dock.base.get().upcast(godot.classes.core.Node).getParent() == null) {
            return fail("the dock control was not parented into the editor");
        }

        return true;
    }

    fn fail(reason: []const u8) bool {
        std.debug.print("EDITOR TESTS FAILED: {s}\n", .{reason});
        return false;
    }

    /// Ends the editor on a failed check; the exit code is the failure signal.
    fn quitEditor(self: *@This(), exit_code: i32) void {
        const tree = self.base.get().upcast(godot.classes.core.Node).getTree() orelse {
            std.debug.print("EDITOR TESTS FAILED: the plugin is not inside a SceneTree\n", .{});
            return;
        };
        tree.quit(.{ .exit_code = exit_code });
    }
};

const std = @import("std");

const godot = @import("godot");

const LiveEditorDock = @import("live_editor_dock.zig").LiveEditorDock;
const LiveEditorInspector = @import("live_editor_inspector.zig").LiveEditorInspector;
