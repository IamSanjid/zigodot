//! Live test extension entry point.
//!
//! The `godot-test/runtime/` and `godot-test/editor/` projects load this
//! library as `test_extension_init`; `godot-test/runtime/run_tests.gd` then
//! reads the registered class metadata back through the engine ClassDB API.
//! This file only exports the entry symbol and registers fixture classes; class
//! declarations live in sibling `.zig` files.

export fn test_extension_init(
    get_proc_address: gdi.InterfaceGetProcAddress,
    library: gdi.ClassLibraryPtr,
    initialization: *gdi.Initialization,
) callconv(.c) bool {
    if (!godot.init(godot.engine_allocator, get_proc_address, library, initialization)) {
        std.log.err("live test extension: godot.init failed", .{});
        return false;
    }

    godot.registry().addClasses(
        .{
            live_callable.LiveCallable,
            live_methods.LiveMethods,
            live_node.LiveNode,
            live_owned_node.LiveOwnedNode,
            live_resource.LiveResource,
            live_typed_node.LiveTypedNode,
            live_virtual_borrow_effect.LiveVirtualBorrowEffect,
            live_virtual_take_effect.LiveVirtualTakeEffect,
        },
        .{},
        .{ .instance_allocator = godot.engine_allocator },
    ) catch |err| {
        std.log.err("live test extension: class registration failed: {t}", .{err});
        return false;
    };

    // `ClassOptions.is_abstract` applies to the whole `addClasses` group, so the
    // abstract fixture needs its own call. Runtime is explicit here because the
    // whole group shares these options.
    godot.registry().addClasses(
        .{live_abstract.LiveAbstract},
        .{ .is_abstract = true, .is_runtime = true },
        .{ .instance_allocator = godot.engine_allocator },
    ) catch |err| {
        std.log.err("live test extension: abstract class registration failed: {t}", .{err});
        return false;
    };

    // Editor-only fixtures: registered only inside the editor and at the
    // editor initialization level; no plugin add. A game process asserts they
    // are absent.
    godot.registry().addEditorClasses(
        .{
            live_editor_dock.LiveEditorDock,
            live_editor_inspector.LiveEditorInspector,
            live_editor_only.LiveEditorOnly,
        },
        .{},
        .{
            .instance_allocator = godot.engine_allocator,
            .register_at_level = .editor,
        },
    ) catch |err| {
        std.log.err("live test extension: editor-only class registration failed: {t}", .{err});
        return false;
    };

    // Editor plugin fixture: registered only inside the editor and at the
    // editor initialization level, because its `EditorPlugin` parent class
    // exists only after the engine initializes editor classes.
    godot.registry().addEditorPluginClasses(
        .{live_editor_plugin.LiveEditorPlugin},
        .{},
        .{
            .instance_allocator = godot.engine_allocator,
            .register_at_level = .editor,
        },
    ) catch |err| {
        std.log.err("live test extension: editor plugin registration failed: {t}", .{err});
        return false;
    };

    return true;
}

const std = @import("std");

const godot = @import("godot");
const gdi = godot.bindings.interface;

const live_abstract = @import("live_abstract.zig");
const live_callable = @import("live_callable.zig");
const live_editor_dock = @import("live_editor_dock.zig");
const live_editor_inspector = @import("live_editor_inspector.zig");
const live_editor_only = @import("live_editor_only.zig");
const live_editor_plugin = @import("live_editor_plugin.zig");
const live_methods = @import("live_methods.zig");
const live_node = @import("live_node.zig");
const live_owned_node = @import("live_owned_node.zig");
const live_resource = @import("live_resource.zig");
const live_typed_node = @import("live_typed_node.zig");
const live_virtual_borrow_effect = @import("live_virtual_borrow_effect.zig");
const live_virtual_take_effect = @import("live_virtual_take_effect.zig");
