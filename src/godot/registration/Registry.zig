//! Class registry: collects extension classes and registers them at the
//! configured engine initialization level.
//!
//! `Registry` is an optional convenience collector. The individual registration
//! helpers (`instance.zig`, `notification.zig`, `ClassRegistration.zig`) are
//! standalone and can be passed to `classdb_register_extension_class6` directly.

classes: std.ArrayList(RegisteredClass) = .empty,
/// Editor-only classes: `addEditorClasses` records a class here instead of in
/// `classes`. The runtime registers and unregisters these separately, and only
/// inside the editor; it removes each handled entry while deinitializing and
/// never appends. No plugin dispatch runs for them.
editor_classes: std.ArrayList(RegisteredClass) = .empty,
/// Editor-plugin classes: `addEditorPluginClasses` records a class here. The
/// runtime registers, adds, removes, and unregisters these separately, and only
/// inside the editor; it removes each handled entry while deinitializing and
/// never appends.
editor_plugin_classes: std.ArrayList(RegisteredClass) = .empty,
class_names: std.StringHashMapUnmanaged(void) = .empty,
arena: std.heap.ArenaAllocator,

const Registry = @This();

/// Compile-time options shared by every class in one `addClasses` group.
pub const ClassOptions = struct {
    /// When true, `OnReady` fields are initialized automatically on
    /// `NOTIFICATION_POST_ENTER_TREE` before the node is ready, or on
    /// `NOTIFICATION_EXTENSION_RELOADED` while it is inside the tree. The class
    /// must then declare a `Base` marker field; otherwise registration is a
    /// compile error.
    auto_onready: bool = false,
    /// When true, the free-instance callback runs
    /// `annotations.deinitPropertyFields` on the class's `Property` fields after
    /// the deinit callback. Off by default: property fields are user-managed.
    /// Passed to `FreeInstance` as a comptime parameter.
    auto_property_cleanup: bool = false,
    /// Expose the class in ClassDB and editor listings.
    is_exposed: bool = true,
    /// In the editor the engine builds a placeholder from the native base instead
    /// of the extension instance, so extension code does not run there.
    is_runtime: bool = true,
    /// Editor class icon path.
    icon_path: ?[:0]const u8 = null,
    /// Hides the class from editor creation dialogs, the resource picker, and
    /// docs while keeping it instantiable; requires `is_exposed = true` and
    /// changes no callback.
    is_virtual: bool = false,
    /// No-instance class mode: ClassDB reports the class as abstract and cannot
    /// instantiate it. Only static methods, signals, and integer constants
    /// remain valid; instance annotations are compile errors. Requires
    /// `is_virtual = false` and the default lifecycle options. See docs/classdb.md.
    is_abstract: bool = false,
    /// Namespace nesting depth to expand; 1 registers direct extension classes
    /// only, 2 also descends one namespace level.
    depth: u8 = 2,

    /// Maps the editor-only option surface to the internal one, forcing the states
    /// that editor-only registration makes impossible.
    pub fn fromEditorClassOptions(editor_options: EditorClassOptions) ClassOptions {
        return .{
            .auto_onready = editor_options.auto_onready,
            .auto_property_cleanup = editor_options.auto_property_cleanup,
            .is_exposed = editor_options.is_exposed,
            .is_runtime = false,
            .icon_path = editor_options.icon_path,
            .is_virtual = editor_options.is_virtual,
            .is_abstract = false,
            .depth = editor_options.depth,
        };
    }
};

/// Compile-time options shared by every class in one `addEditorClasses` or
/// `addEditorPluginClasses` group.
///
/// Editor-only registration forces `is_runtime = false` (the editor must use the
/// real extension instance) and `is_abstract = false` (the engine instantiates
/// the class to use it), so those states have no field here.
pub const EditorClassOptions = struct {
    /// See `ClassOptions.auto_onready`.
    auto_onready: bool = false,
    /// See `ClassOptions.auto_property_cleanup`.
    auto_property_cleanup: bool = false,
    /// Expose the class in ClassDB and editor listings.
    is_exposed: bool = true,
    /// Editor class icon path.
    icon_path: ?[:0]const u8 = null,
    /// See `ClassOptions.is_virtual`.
    is_virtual: bool = false,
    /// Namespace nesting depth to expand; see `ClassOptions.depth`.
    depth: u8 = 2,
};

/// The three registration lists. Every class goes to exactly one list, selected
/// by the public method that registered it; `RegisteredClass` carries no kind
/// flag.
const ClassKind = enum {
    /// `classes`: registered at the class's level in game and editor runs.
    normal,
    /// `editor_classes`: registered only inside the editor, no plugin dispatch.
    editor,
    /// `editor_plugin_classes`: registered and added/removed only inside the
    /// editor.
    editor_plugin,
};

pub const ClassRegistration = @import("ClassRegistration.zig");
pub const virtuals = @import("virtuals.zig");

pub const RegisteredClass = struct {
    creation_info: interface.ClassCreationInfo6,
    /// Heap-stored `ClassRegistration` shared by the `addClasses` call that
    /// registered this class. Passed to the engine as `class_userdata`.
    data: *ClassRegistration,
    class_name: builtins.StringName, // static, no need to free/deinit
    parent_class_name: builtins.StringName, // static, no need to free/deinit
    /// Null when the class declares no class-level metadata.
    post_registration_callback: ?classdb.PostRegistrationCallback,
};

pub fn deinit(self: *Registry) void {
    self.arena.deinit();
    self.* = undefined;
}

/// The group's `instance_allocator`/`gpa` must out-live all instances and callbacks.
/// All classes in one call share `class_options` and one heap-stored
/// `ClassRegistration`; use another call for a group with different options,
/// allocators, or registration level.
///
/// `p_classes` is a non-empty comptime tuple of extension-class struct types
/// (structs declaring `Extends`) and/or zero-field namespace struct types. A
/// namespace expands its public extension classes up to `class_options.depth`
/// levels (default 2). See docs/registration.md#grouped-registration.
pub fn addClasses(
    self: *Registry,
    comptime p_classes: anytype,
    comptime class_options: ClassOptions,
    data: ClassRegistration,
) !void {
    return self.addClassesTo(.normal, p_classes, class_options, data);
}

/// Groups `p_classes` into `editor_classes`: the runtime registers them only
/// inside the editor, at `data.register_at_level`, and never dispatches
/// `editor_add_plugin` for them. A game process never sees them.
///
/// Editor-only classes always use the real extension instance (`is_runtime =
/// false`) and are instantiable (`is_abstract = false`); `EditorClassOptions`
/// has no field for either state.
///
/// Returns `error.InvalidEditorClassRegistrationLevel` when
/// `data.register_at_level` is not `.editor`.
pub fn addEditorClasses(
    self: *Registry,
    comptime p_classes: anytype,
    comptime editor_options: EditorClassOptions,
    data: ClassRegistration,
) !void {
    return self.addClassesTo(.editor, p_classes, .fromEditorClassOptions(editor_options), data);
}

/// Groups `p_classes` into `editor_plugin_classes`: like `addEditorClasses`, but
/// the runtime also dispatches `editor_add_plugin` after registration and
/// `editor_remove_plugin` before unregistration.
///
/// The group must be exposed (`editor_options.is_exposed = true`) and every
/// class must inherit `EditorPlugin` through `Extends`/`Base`. See
/// docs/registration.md#editor-plugins.
///
/// Returns `error.InvalidEditorPluginRegistrationLevel` when
/// `data.register_at_level` is not `.editor`.
pub fn addEditorPluginClasses(
    self: *Registry,
    comptime p_classes: anytype,
    comptime editor_options: EditorClassOptions,
    data: ClassRegistration,
) !void {
    return self.addClassesTo(.editor_plugin, p_classes, .fromEditorClassOptions(editor_options), data);
}

/// Shared implementation of the three public methods: namespace expansion,
/// validation, and list selection by `kind`.
fn addClassesTo(
    self: *Registry,
    comptime kind: ClassKind,
    comptime p_classes: anytype,
    comptime class_options: ClassOptions,
    data: ClassRegistration,
) !void {
    const ClassesT = @TypeOf(p_classes);

    switch (kind) {
        .normal => {},
        .editor => if (data.register_at_level != .editor) return error.InvalidEditorClassRegistrationLevel,
        .editor_plugin => if (data.register_at_level != .editor) return error.InvalidEditorPluginRegistrationLevel,
    }

    comptime if (!reflect.isTuple(ClassesT))
        @compileError("Please provide a comptime tuple of structs/namespace eg. .{ Class1, Class2 }. Found: " ++ @typeName(ClassesT));
    comptime if (p_classes.len == 0)
        @compileError("Please provide at least one class or namespace.");
    comptime if (kind == .editor_plugin and !class_options.is_exposed)
        @compileError("addEditorPluginClasses requires is_exposed = true: " ++
            "an editor plugin class must be exposed in ClassDB.");

    const p_registration = try self.arena.allocator().create(ClassRegistration);
    p_registration.* = data;

    const IconPathStorage = struct {
        var value: builtins.String = undefined;
        var initialized: bool = false;
    };
    const icon_path: ?*const builtins.String = blk: {
        if (comptime class_options.icon_path) |path_str| {
            if (!IconPathStorage.initialized) {
                IconPathStorage.value = .fromComptimeLatin1(path_str);
                IconPathStorage.initialized = true;
            }
            break :blk &IconPathStorage.value;
        }
        break :blk null;
    };

    if (comptime class_options.depth == 0) @compileError("ClassOptions.depth must be at least 1.");
    comptime if (class_options.is_virtual and !class_options.is_exposed)
        @compileError("ClassOptions.is_virtual requires is_exposed = true: ClassDB::is_virtual() " ++
            "checks can_instantiate(), which requires an exposed class.");
    comptime if (class_options.is_abstract and class_options.is_virtual)
        @compileError("ClassOptions.is_abstract cannot combine with is_virtual: ClassDB::is_virtual() " ++
            "checks can_instantiate(), which an abstract class never satisfies.");
    comptime if (class_options.is_abstract and class_options.auto_onready)
        @compileError("ClassOptions.is_abstract cannot combine with auto_onready: " ++
            "an abstract class has no instance to initialize OnReady fields on.");
    comptime if (class_options.is_abstract and class_options.auto_property_cleanup)
        @compileError("ClassOptions.is_abstract cannot combine with auto_property_cleanup: " ++
            "an abstract class has no instance life cycle to clean up.");
    @setEvalBranchQuota(50000);
    inline for (0..p_classes.len) |i| {
        const Class = p_classes[i];
        comptime if (@TypeOf(Class) != type) @compileError(std.fmt.comptimePrint(
            "At {} found '{s}', expected a type.",
            .{ i, @typeName(Class) },
        ));

        // Extension classes are checked first. `isLikelyNamespace` is only a
        // shape check (zero-field struct), so a valid zero-field extension class
        // stays an extension class; only the remaining shape is a namespace.
        if (comptime reflect.isExtensionClass(Class)) {
            try self.addClass(Class, Class.Extends, kind, class_options, p_registration, icon_path);
        } else if (comptime reflect.isLikelyNamespace(Class)) {
            try self.addClassesFromNamespace(
                Class,
                kind,
                class_options,
                p_registration,
                icon_path,
                class_options.depth,
            );
        } else {
            @compileError("'" ++ @typeName(Class) ++ "' must be an extension class (a struct declaring `Extends`) or a namespace struct of extension classes.");
        }
    }
}

// Namespace form: expand public types up to `depth`.
fn addClassesFromNamespace(
    self: *Registry,
    comptime T: type,
    comptime kind: ClassKind,
    comptime class_options: ClassOptions,
    data: *ClassRegistration,
    icon_path: ?*const builtins.String,
    comptime depth: u8,
) !void {
    // `addClassesTo` only calls this for a type `reflect.isLikelyNamespace`
    // accepted, which already guarantees a zero-field struct.
    inline for (comptime std.meta.declarations(T)) |decl_name| {
        const Decl = @field(T, decl_name);
        if (comptime @TypeOf(Decl) != type) continue;
        if (comptime reflect.isExtensionClass(Decl)) {
            try self.addClass(Decl, Decl.Extends, kind, class_options, data, icon_path);
        } else if (comptime depth > 1 and reflect.isLikelyNamespace(Decl)) {
            try self.addClassesFromNamespace(Decl, kind, class_options, data, icon_path, depth - 1);
        }
    }
}

fn addClass(
    self: *Registry,
    comptime T: type,
    comptime Base: type,
    comptime kind: ClassKind,
    comptime class_options: ClassOptions,
    data: *ClassRegistration,
    icon_path: ?*const builtins.String,
) !void {
    const c_class_name = comptime reflect.className(T);
    if (comptime reflect.isExtensionClass(Base)) {
        @compileError("Cannot register '" ++ @typeName(T) ++ "': Godot 4 does not support inheriting from another extension class ('" ++
            @typeName(Base) ++ "'). Use an engine class as the direct parent.");
    }
    comptime if (kind == .editor_plugin and
        !reflect.inheritsFrom(T, classes_mod.editor.EditorPlugin))
        @compileError("addEditorPluginClasses requires '" ++ @typeName(T) ++
            "' to inherit from EditorPlugin through `Extends`/`Base`.");
    const entry = try self.class_names.getOrPut(self.arena.allocator(), c_class_name);
    if (entry.found_existing) {
        std.log.err(
            "Class name '{s}' is already registered by '{s}'. Set a distinct `pub const GodotClassName` on one class.",
            .{ c_class_name, @typeName(T) },
        );
        return error.DuplicateClassName;
    }

    const class_name: builtins.StringName = .fromComptimeLatin1(c_class_name);
    const parent_class_name: builtins.StringName = .fromType(Base);

    comptime if (class_options.is_abstract) validateAbstractClass(T);
    // The property backend selects the callback pair; Registry only composes it.
    const revert = comptime property.revertCallbacks(T);

    // An abstract class installs no instance, virtual, notification, or revert
    // callbacks, so the engine derives abstractness from the null creation
    // function.
    const class_creation_info: interface.ClassCreationInfo6 = if (comptime class_options.is_abstract)
        .{
            .is_abstract = true,
            .is_exposed = class_options.is_exposed,
            .is_runtime = class_options.is_runtime,
            .icon_path = icon_path,
            .class_userdata = data,
        }
    else
        .{
            .is_virtual = class_options.is_virtual,
            .is_exposed = class_options.is_exposed,
            .is_runtime = class_options.is_runtime,
            .icon_path = icon_path,
            .create_instance_func = CreateInstance(T, Base),
            .free_instance_func = FreeInstance(T, Base, class_options.auto_property_cleanup),
            .recreate_instance_func = RecreateInstance(T, Base),
            .get_virtual_func = if (comptime @hasDecl(Base, "Virtual"))
                virtuals.getVirtual(T, Base)
            else
                null,
            .notification_func = Notification(T, Base, class_options.auto_onready),
            .class_userdata = data,
            .property_can_revert_func = revert.can_revert,
            .property_get_revert_func = revert.get_revert,
        };

    const registered: RegisteredClass = .{
        .creation_info = class_creation_info,
        .data = data,
        .class_name = class_name,
        .parent_class_name = parent_class_name,
        .post_registration_callback = classdb.postRegistrationCallback(T),
    };
    const target_classes = switch (kind) {
        .normal => &self.classes,
        .editor => &self.editor_classes,
        .editor_plugin => &self.editor_plugin_classes,
    };
    const class_entry = try target_classes.addOne(self.arena.allocator());
    class_entry.* = registered;
}

/// Compile-checks that an abstract class declares only the static class surface:
/// static methods, signals, and integer constants. Instance annotations are
/// rejected because the class is never instantiated.
fn validateAbstractClass(comptime T: type) void {
    comptime {
        @setEvalBranchQuota(1_000_000);
        const property_fields = annotations.property.findPropertyFieldNames(T);
        if (property_fields.len != 0) @compileError(std.fmt.comptimePrint(
            "Abstract class '{s}' declares Property field '{s}': an abstract class has no instance, " ++
                "so property fields are rejected. Remove the field or drop '.is_abstract'.",
            .{ @typeName(T), property_fields[0] },
        ));

        const on_ready_fields = annotations.findOnReadyFieldNames(T);
        if (on_ready_fields.len != 0) @compileError(std.fmt.comptimePrint(
            "Abstract class '{s}' declares OnReady field '{s}': an abstract class has no instance, " ++
                "so OnReady fields are rejected. Remove the field or drop '.is_abstract'.",
            .{ @typeName(T), on_ready_fields[0] },
        ));

        const base_field = reflect.findBaseField(T);
        if (base_field) |field| @compileError(std.fmt.comptimePrint(
            "Abstract class '{s}' declares Base marker field '{s}': an abstract class has no instance, " ++
                "so a base marker is rejected. Remove the field or drop '.is_abstract'.",
            .{ @typeName(T), field.name },
        ));

        const property_groups = annotations.property.findPropertyGroups(T);
        if (property_groups.len != 0) @compileError(std.fmt.comptimePrint(
            "Abstract class '{s}' declares a PropertyGroups marker: an abstract class has no instance " ++
                "or properties, so property groups are rejected. Remove the marker or drop '.is_abstract'.",
            .{@typeName(T)},
        ));

        for (std.meta.declarations(T)) |decl_name| {
            const Decl = @field(T, decl_name);
            if (@TypeOf(Decl) != type) continue;
            const kind = annotations.marker.kindOf(Decl) orelse continue;
            const label: []const u8 = switch (kind) {
                .init_callback => "InitCallback",
                .deinit_callback => "DeinitCallback",
                .notification_callback => "NotificationCallback",
                .override => "Override",
                else => continue,
            };
            @compileError(std.fmt.comptimePrint(
                "Abstract class '{s}' declares {s} '{s}': an abstract class has no instance, " ++
                    "so instance annotations are rejected. Remove the declaration or drop '.is_abstract'.",
                .{ @typeName(T), label, decl_name },
            ));
        }

        for (annotations.findMethods(T)) |Entry| {
            if (Entry.is_static) continue;
            @compileError(std.fmt.comptimePrint(
                "Abstract class '{s}' declares non-static method '{s}': an abstract class has no instance, " ++
                    "so only static methods can be registered. Mark it '.is_static = true' or drop '.is_abstract'.",
                .{ @typeName(T), Entry.name },
            ));
        }
    }
}

const std = @import("std");

const bindings = @import("bindings");
const interface = bindings.interface;

const annotations = @import("../annotations/annotations.zig");
const builtins = @import("../builtins/builtins.zig");
const classes_mod = @import("../classes/classes.zig");
const reflect = @import("../reflect/reflect.zig");
const classdb = @import("classdb.zig");
const CreateInstance = @import("instance.zig").CreateInstance;
const FreeInstance = @import("instance.zig").FreeInstance;
const RecreateInstance = @import("instance.zig").RecreateInstance;
const Notification = @import("notification.zig").Notification;
const property = @import("property.zig");
