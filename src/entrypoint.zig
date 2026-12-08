//! Example extension entry point.
//!
//! Replace `zigodot_init`, the version gate, class-scan imports, and the
//! example registration with your project values. Keep `entry_symbol` in the
//! Godot `.gdextension` file in sync with the exported function name.

pub const std_options: std.Options = .{
    .logFn = godot.log.richLogFn,
};

export fn zigodot_init(
    get_proc_address: gdi.InterfaceGetProcAddress,
    library: gdi.ClassLibraryPtr,
    initialization: *gdi.Initialization,
) callconv(.c) bool {
    if (!godot.init(godot.engine_allocator, get_proc_address, library, initialization)) return false;

    var godot_version: gdi.GodotVersion2 = .{};
    godot.dispatch(.get_godot_version2, .{&godot_version});
    if (godot_version.major != 4 or
        godot_version.minor < 7)
    {
        std.log.err("Godot 4.7 or newer is required (found {d}.{d}.{d}).", .{
            godot_version.major, godot_version.minor, godot_version.patch,
        });
        return false;
    }

    // Editor-only classes are excluded here: `ClassOptions` applies to the
    // whole call, so they use the editor-only APIs below.
    godot.registry().addClasses(
        .{example_runtime},
        .{
            .auto_onready = true,
            // Editor class: no runtime placeholder in the editor.
            .icon_path = "res://icon.svg",
            .is_runtime = false,
        },
        .{ .instance_allocator = godot.engine_allocator },
    ) catch |err| {
        std.log.err("class registration failed: {t}", .{err});
        return false;
    };

    // Editor-only helper classes: registered only inside the editor, with no
    // plugin add. The editor level is required for editor-only registration.
    // `TestEditorPlugin` creates these two and adds them to the editor.
    godot.registry().addEditorClasses(
        .{ example_editor.TestEditorOnly, example_editor.TestEditorDock, example_editor.TestInspectorPlugin },
        .{},
        .{
            .instance_allocator = godot.engine_allocator,
            .register_at_level = .editor,
        },
    ) catch |err| {
        std.log.err("editor-only class registration failed: {t}", .{err});
        return false;
    };

    // The runtime registers and adds this class only inside the editor, at the
    // level where its `EditorPlugin` parent class exists.
    godot.registry().addEditorPluginClasses(
        .{example_editor.TestEditorPlugin},
        .{},
        .{
            .instance_allocator = godot.engine_allocator,
            .register_at_level = .editor,
        },
    ) catch |err| {
        std.log.err("editor plugin registration failed: {t}", .{err});
        return false;
    };

    return true;
}

const std = @import("std");

const godot = @import("godot");
const gdi = godot.bindings.interface;

const example_runtime = @import("example.runtime.gen.zig");
const example_editor = @import("example.editor.gen.zig");
