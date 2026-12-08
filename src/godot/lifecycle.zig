var registry_instance: Registry = undefined;
var registry_initialized = false;

/// Initializes the process-wide registry arena. The first call wins; later calls
/// are no-ops and keep the original allocator.
pub fn initializeRegistry(allocator: std.mem.Allocator) void {
    if (registry_initialized) return;
    registry_instance = .{ .arena = .init(allocator) };
    registry_initialized = true;
}

pub inline fn registry() *Registry {
    assert(registry_initialized);
    return &registry_instance;
}

pub fn initialize(_: ?*anyopaque, p_level: interface.InitializationLevel) callconv(.c) void {
    const registry_state = registry();

    for (registry_state.classes.items) |class| {
        if (class.data.register_at_level != p_level) continue;
        registerClass(class);
    }

    // Editor-only classes register only inside the editor: helper classes
    // first, then editor plugins, which also get `editor_add_plugin`. The call
    // is safe during initialization because the editor queues it until its
    // EditorNode exists.
    if (p_level != .editor) return;
    if (!isEditor()) return;
    for (registry_state.editor_classes.items) |class| {
        registerClass(class);
    }
    for (registry_state.editor_plugin_classes.items) |class| {
        registerClass(class);
        dispatcher.dispatch(.editor_add_plugin, .{&class.class_name});
    }
}

pub fn deinitialize(_: ?*anyopaque, p_level: interface.InitializationLevel) callconv(.c) void {
    const min_init_level = @backingInt(build_options.minimum_initialization_level);
    if (@backingInt(p_level) < min_init_level) return;
    if (!registry_initialized) return;

    const registry_state = registry();

    // Remove each handled entry so the fallback below cannot unregister it a
    // second time if the engine skipped a level.
    var index: usize = 0;
    while (index < registry_state.classes.items.len) {
        const class = registry_state.classes.items[index];
        if (class.data.register_at_level != p_level) {
            index += 1;
            continue;
        }
        dispatcher.dispatch(
            .classdb_unregister_extension_class,
            .{ dispatcher.default().library, &class.class_name },
        );
        _ = registry_state.classes.orderedRemove(index);
    }

    // Editor-only classes leave ClassDB only where they were registered. A
    // plugin must leave the editor before its class leaves ClassDB.
    if (p_level == .editor and isEditor()) {
        index = 0;
        while (index < registry_state.editor_plugin_classes.items.len) {
            const class = registry_state.editor_plugin_classes.items[index];
            dispatcher.dispatch(.editor_remove_plugin, .{&class.class_name});
            dispatcher.dispatch(
                .classdb_unregister_extension_class,
                .{ dispatcher.default().library, &class.class_name },
            );
            _ = registry_state.editor_plugin_classes.orderedRemove(index);
        }
        index = 0;
        while (index < registry_state.editor_classes.items.len) {
            const class = registry_state.editor_classes.items[index];
            dispatcher.dispatch(
                .classdb_unregister_extension_class,
                .{ dispatcher.default().library, &class.class_name },
            );
            _ = registry_state.editor_classes.orderedRemove(index);
        }
    }

    if (@backingInt(p_level) == min_init_level) {
        // Editor-only classes were never registered in a game run, so the
        // fallback covers ordinary classes only.
        while (registry_state.classes.pop()) |class| {
            if (@backingInt(class.data.register_at_level) < min_init_level) continue;
            dispatcher.dispatch(
                .classdb_unregister_extension_class,
                .{ dispatcher.default().library, &class.class_name },
            );
        }
        registry_state.deinit();
        registry_initialized = false;
    }
}

fn registerClass(class: Registry.RegisteredClass) void {
    dispatcher.dispatch(.classdb_register_extension_class6, .{
        dispatcher.default().library,
        &class.class_name,
        &class.parent_class_name,
        &class.creation_info,
    });
    // Class-level metadata must follow its class immediately: signals and
    // integer constants can be bound only while the class type is mutable.
    // See docs/classdb.md.
    if (class.post_registration_callback) |post_registration| {
        post_registration(dispatcher.default().library, &class.class_name);
    }
}

/// True when the process runs inside the editor. A tools-enabled binary raises
/// the `.editor` initialization level even when it runs a project, so the
/// engine hint is required in addition to the level. Queried on demand and
/// never cached: a process is not assumed to stay in one mode. The low-level
/// binding avoids importing `singletons.zig`, which imports this file.
fn isEditor() bool {
    const engine = bindings.singletons.Engine.get(dispatcher.default());
    return engine.isEditorHint(dispatcher.default());
}

const std = @import("std");
const assert = std.debug.assert;

const bindings = @import("bindings");
const interface = bindings.interface;
const build_options = @import("build_options");

const dispatcher = @import("dispatcher.zig");

const registration = @import("registration/registration.zig");
const Registry = registration.Registry;
