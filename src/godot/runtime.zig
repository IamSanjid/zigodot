//! Process-wide dispatcher/registry state and engine lifecycle callbacks.
//! Generated dispatch code imports this file; user code imports `godot.zig`.

var dispatcher_instance: DefaultDispatcher = undefined;
var dispatcher_initialized = false;
var registry_instance: Registry = undefined;
var registry_initialized = false;

/// Initializes the process-wide dispatcher. The first call wins; later calls are
/// no-ops and keep the original dispatcher and diagnostics.
pub fn initializeDispatcher(
    getProcAddress: std.meta.Child(interface.InterfaceGetProcAddress),
    p_library: interface.ClassLibraryPtr,
    diags: ?*DefaultDispatcher.Diagnostics,
) !void {
    if (dispatcher_initialized) {
        return;
    }
    dispatcher_instance = try .init(getProcAddress, p_library, diags);
    dispatcher_initialized = true;
}

/// Initializes the process-wide registry arena. The first call wins; later calls
/// are no-ops and keep the original allocator.
pub fn initializeRegistry(allocator: std.mem.Allocator) void {
    if (registry_initialized) return;
    registry_instance = .{ .arena = .init(allocator) };
    registry_initialized = true;
}

pub inline fn dispatcher() *const DefaultDispatcher {
    assert(dispatcher_initialized);
    return &dispatcher_instance;
}

pub inline fn registry() *Registry {
    assert(registry_initialized);
    return &registry_instance;
}

pub inline fn dispatch(
    comptime proc: interface.ProcsTag,
    args: DefaultDispatcher.ProcArgumentTypesAsTuple(proc),
) DefaultDispatcher.ProcReturnAddress(proc) {
    return dispatcher().dispatch(proc, args);
}

pub inline fn library() interface.ClassLibraryPtr {
    return dispatcher().library;
}

pub fn init(
    allocator: std.mem.Allocator,
    get_proc_address: interface.InterfaceGetProcAddress,
    p_library: interface.ClassLibraryPtr,
    initialization: *interface.Initialization,
) bool {
    var diags: DefaultDispatcher.Diagnostics = .{};
    initializeDispatcher(get_proc_address.?, p_library, &diags) catch |e| {
        std.log.err("Initializing dispatch failed, error: {}, {f}", .{ e, diags });
        return false;
    };
    initializeRegistry(allocator);

    const min_init_level = @backingInt(build_options.minimum_initialization_level);
    initialization.* = .{
        .minimum_initialization_level = @fromBackingInt(@intCast(min_init_level)),
        .userdata = null,
        .initialize = &initialize,
        .deinitialize = &deinitialize,
    };

    return true;
}

pub fn richLogFn(
    comptime level: std.log.Level,
    comptime scope: @EnumLiteral(),
    comptime format: []const u8,
    p_args: anytype,
) void {
    if (!dispatcher_initialized) {
        @branchHint(.unlikely);
        std.log.defaultLog(level, scope, format, p_args);
        return;
    }

    const fallibleLog = struct {
        fn f(args: anytype) !void {
            var buffer: [if (is_wasm) 256 else 2048]u8 = undefined;
            var bfa = std.heap.BufferFirstAllocator.init(&buffer, engine_allocator);
            var t: std.Io.Writer.Allocating = .init(bfa.allocator());
            defer t.deinit();

            const level_color = comptime switch (level) {
                .err => "red",
                .warn => "yellow",
                .info => "green",
                .debug => "magenta",
            };
            const level_format = comptime "[color=" ++ level_color ++ "][b]" ++ level.asText() ++ "[/b][/color]";
            _ = try t.writer.write(level_format);
            if (scope != .default) try t.writer.print("({t})", .{scope});
            try t.writer.writeAll(": ");
            // printRich appends \n
            try t.writer.print(format, args);

            var godot_string = try builtins.String.fromUtf8(t.written());
            defer godot_string.deinit();

            utility.general.printRich(builtins.Variant.borrow(builtins.String, &godot_string).get(), .{});
        }
    }.f;
    fallibleLog(p_args) catch {
        std.log.defaultLog(level, scope, format, p_args);
    };
}

pub fn initialize(_: ?*anyopaque, p_level: interface.InitializationLevel) callconv(.c) void {
    const registry_state = registry();

    for (registry_state.classes.items) |class| {
        if (class.data.register_at_level != p_level) continue;
        registerClass(class);
    }

    // Editor-only classes register only inside the editor: editor helper
    // classes first (no plugin call), then editor plugins, which are also
    // added. `editor_add_plugin` is safe during initialization: the editor
    // queues it until its EditorNode exists.
    if (p_level != .editor) return;
    if (!isEditor()) return;
    for (registry_state.editor_classes.items) |class| {
        registerClass(class);
    }
    for (registry_state.editor_plugin_classes.items) |class| {
        registerClass(class);
        dispatch(.editor_add_plugin, .{&class.class_name});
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
        dispatch(.classdb_unregister_extension_class, .{ library(), &class.class_name });
        _ = registry_state.classes.orderedRemove(index);
    }

    // Editor-only classes leave ClassDB only where they were registered. A
    // plugin must leave the editor before its class leaves ClassDB.
    if (p_level == .editor and isEditor()) {
        index = 0;
        while (index < registry_state.editor_plugin_classes.items.len) {
            const class = registry_state.editor_plugin_classes.items[index];
            dispatch(.editor_remove_plugin, .{&class.class_name});
            dispatch(.classdb_unregister_extension_class, .{ library(), &class.class_name });
            _ = registry_state.editor_plugin_classes.orderedRemove(index);
        }
        index = 0;
        while (index < registry_state.editor_classes.items.len) {
            const class = registry_state.editor_classes.items[index];
            dispatch(.classdb_unregister_extension_class, .{ library(), &class.class_name });
            _ = registry_state.editor_classes.orderedRemove(index);
        }
    }

    if (@backingInt(p_level) == min_init_level) {
        // Editor-only classes were never registered in a game run, so the
        // fallback covers ordinary classes only.
        while (registry_state.classes.pop()) |class| {
            if (@backingInt(class.data.register_at_level) < min_init_level) continue;
            dispatch(.classdb_unregister_extension_class, .{ library(), &class.class_name });
        }
        registry_state.deinit();
        registry_initialized = false;
    }
}

fn registerClass(class: Registry.RegisteredClass) void {
    dispatch(.classdb_register_extension_class6, .{
        library(),
        &class.class_name,
        &class.parent_class_name,
        &class.creation_info,
    });
    // Class-level metadata must follow its class immediately: signals and
    // integer constants can be bound only while the class type is mutable.
    // See docs/classdb.md.
    if (class.post_registration_callback) |post_registration| {
        post_registration(library(), &class.class_name);
    }
}

/// True when the process runs inside the editor. A tools-enabled binary raises
/// the `.editor` initialization level even when it runs a project, so the
/// engine hint is required in addition to the level. Queried on demand and
/// never cached: a process is not assumed to stay in one mode. The low-level
/// binding avoids importing `singletons.zig`, which imports this file.
fn isEditor() bool {
    const engine = bindings.singletons.Engine.get(dispatcher());
    return engine.isEditorHint(dispatcher());
}

const std = @import("std");
const assert = std.debug.assert;

const bindings = @import("bindings");
const interface = bindings.interface;
const build_options = @import("build_options");

const builtins = @import("builtins/builtins.zig");
const registration = @import("registration/registration.zig");
const Registry = registration.Registry;
const utility = @import("utility/utility.zig");

pub const DefaultDispatcher = bindings.Dispatcher(&.{});
pub const engine_allocator = @import("heap.zig").engine_allocator;
pub const is_wasm = @import("builtin").cpu.arch.isWasm();
pub const reflect = @import("reflect/reflect.zig");
