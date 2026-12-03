//! `Registry` wiring and `ClassOptions` coverage, moved out of
//! `registration/Registry.zig`.
//!
//! `addClasses` allocates, builds engine `StringName`s, and dispatches ClassDB
//! registration, so the wiring function below is analyzed rather than executed;
//! the option and rejection checks run as ordinary unit tests.

const Fixture = struct {
    pub const Extends = classes.core.Node;
    base: annotations.Base(Extends) = .{},
    health: annotations.Property(i32, .{ .usage = .exported }) = .init(1),
};

/// A class whose only class-level metadata is a `Property` field: Registry wires
/// its post-registration callback; without `.revert` the creation info carries no
/// property callbacks.
const PropertyOnly = struct {
    pub const Extends = classes.core.Node;
    base: annotations.Base(Extends) = .{},
    value: annotations.Property(u32, .{ .usage = .exported }) = .init(0),
};

/// A class with a `.revert` field: Registry installs the revert callbacks in the
/// creation info; no other dynamic property callback is installed.
const RevertFixture = struct {
    pub const Extends = classes.core.Node;
    base: annotations.Base(Extends) = .{},
    health: annotations.Property(i32, .{
        .usage = .exported,
        .revert = .default,
    }) = .init(100),
};

/// Declares an `OnReady` field so the auto-OnReady notification branch is
/// analyzed as well.
const AutoOnReadyFixture = struct {
    pub const Extends = classes.core.Node;
    base: annotations.Base(Extends) = .{},
    child: annotations.OnReady(classes.core.Node).Node("./Child"),
};

/// Abstract mode: only the static surface remains, so registration builds no
/// instance, virtual, or notification callbacks while the post-registration
/// callback still registers the class's static methods, signals, and constants.
const AbstractFixture = struct {
    pub const Extends = classes.core.Node;

    pub const Pinged = annotations.Signal("pinged", .{});

    pub const ClassConstants = annotations.Constants(struct {
        pub const MAX_LEVEL = 10;
    }, .{});

    pub const RegMethods = annotations.Methods(.{
        annotations.Method(.ping, .{ .is_static = true }),
    });

    pub fn ping() void {}
};

/// Nested namespace fixture for the `ClassOptions.depth` expansion path.
const Namespace = struct {
    pub const First = Fixture;
    pub const Nested = struct {
        pub const Second = Fixture;
    };
};

/// Editor-only fixture: `addEditorClasses` requires the editor initialization
/// level and never adds a plugin.
const EditorOnlyFixture = struct {
    pub const Extends = classes.core.Node;
    base: annotations.Base(Extends) = .{},
};

/// Editor plugin fixture: `addEditorPluginClasses` requires an
/// `EditorPlugin` subclass and, at runtime, the editor initialization level.
const EditorPluginFixture = struct {
    pub const Extends = classes.editor.EditorPlugin;
    base: annotations.Base(Extends) = .{},
};

fn checkRegistryWiring(
    registry: *godot.Registry,
    class_registration: registration.ClassRegistration,
) void {
    // Default options: create/recreate/free/notification wiring for a plain
    // extension class; properties register statically in the post callback.
    registry.addClasses(.{Fixture}, .{}, class_registration) catch {};

    // A property-only class still gets a post-registration callback; without
    // `.revert` the creation info carries no property callbacks.
    registry.addClasses(.{PropertyOnly}, .{}, class_registration) catch {};

    // A class with a `.revert` field gets both revert callbacks installed; the
    // static accessors/property entries still register through the post callback.
    registry.addClasses(.{RevertFixture}, .{}, class_registration) catch {};

    // Every option that feeds the creation info: exposed/runtime flags, icon
    // path, virtual registration, auto OnReady, and property cleanup.
    registry.addClasses(.{AutoOnReadyFixture}, .{
        .auto_onready = true,
        .auto_property_cleanup = true,
        .icon_path = "res://icon.svg",
        .is_runtime = false,
        .is_virtual = true,
    }, class_registration) catch {};

    // Namespace expansion with depth > 1.
    registry.addClasses(.{Namespace}, .{ .depth = 3 }, class_registration) catch {};

    // Abstract mode: the creation info keeps only the class-level flags and no
    // instance callbacks; static metadata registers through the post callback.
    registry.addClasses(.{AbstractFixture}, .{ .is_abstract = true }, class_registration) catch {};

    // Editor-only group: the editor initialization level is required and the
    // runtime registers the class without a plugin add. Every
    // `EditorClassOptions` field feeds the creation info; `is_runtime` and
    // `is_abstract` are forced. This call is analyzed, never executed.
    registry.addEditorClasses(.{EditorOnlyFixture}, .{
        .auto_onready = true,
        .auto_property_cleanup = true,
        .is_exposed = true,
        .icon_path = "res://icon.svg",
        .is_virtual = true,
    }, .{
        .instance_allocator = class_registration.instance_allocator,
        .register_at_level = .editor,
    }) catch {};

    // Editor plugin group: the editor-only parent class requires the editor
    // initialization level; the runtime records the class for add/remove. This
    // call is analyzed, never executed.
    registry.addEditorPluginClasses(.{EditorPluginFixture}, .{}, .{
        .instance_allocator = class_registration.instance_allocator,
        .register_at_level = .editor,
    }) catch {};
}

test "ClassOptions and EditorClassOptions defaults stay documented" {
    const defaults: registration.ClassOptions = .{};
    try std.testing.expect(!defaults.auto_onready);
    try std.testing.expect(!defaults.auto_property_cleanup);
    try std.testing.expect(defaults.is_exposed);
    try std.testing.expect(defaults.is_runtime);
    try std.testing.expect(defaults.icon_path == null);
    try std.testing.expect(!defaults.is_virtual);
    try std.testing.expect(!defaults.is_abstract);
    try std.testing.expectEqual(@as(u8, 2), defaults.depth);
    try std.testing.expect(!@hasField(registration.ClassOptions, "editor_plugin"));

    // Editor-only classes have no `is_runtime`/`is_abstract`/`editor_plugin`
    // fields: those states are impossible for them.
    const editor_defaults: registration.EditorClassOptions = .{};
    try std.testing.expect(!editor_defaults.auto_onready);
    try std.testing.expect(!editor_defaults.auto_property_cleanup);
    try std.testing.expect(editor_defaults.is_exposed);
    try std.testing.expect(editor_defaults.icon_path == null);
    try std.testing.expect(!editor_defaults.is_virtual);
    try std.testing.expectEqual(@as(u8, 2), editor_defaults.depth);
    try std.testing.expect(!@hasField(registration.EditorClassOptions, "is_runtime"));
    try std.testing.expect(!@hasField(registration.EditorClassOptions, "is_abstract"));
    try std.testing.expect(!@hasField(registration.EditorClassOptions, "editor_plugin"));
}

test "Registry exposes the registration record and the three list APIs" {
    try std.testing.expect(@hasField(godot.Registry.RegisteredClass, "creation_info"));
    try std.testing.expect(@hasField(godot.Registry.RegisteredClass, "data"));
    try std.testing.expect(@hasField(godot.Registry.RegisteredClass, "post_registration_callback"));
    try std.testing.expect(@hasField(registration.ClassOptions, "is_abstract"));
    try std.testing.expect(@hasField(godot.Registry, "classes"));
    try std.testing.expect(@hasField(godot.Registry, "editor_classes"));
    try std.testing.expect(@hasField(godot.Registry, "editor_plugin_classes"));
    try std.testing.expect(@hasDecl(godot.Registry, "addClasses"));
    try std.testing.expect(@hasDecl(godot.Registry, "addEditorClasses"));
    try std.testing.expect(@hasDecl(godot.Registry, "addEditorPluginClasses"));
    try std.testing.expect(@hasDecl(godot.Registry, "deinit"));
}

test "Registry starts with three empty class lists" {
    var registry: godot.Registry = .{ .arena = .init(std.testing.allocator) };
    defer registry.deinit();

    try std.testing.expectEqual(0, registry.classes.items.len);
    try std.testing.expectEqual(0, registry.editor_classes.items.len);
    try std.testing.expectEqual(0, registry.editor_plugin_classes.items.len);
}

test "addEditorClasses rejects classes below the editor level" {
    var registry: godot.Registry = .{ .arena = .init(std.testing.allocator) };
    defer registry.deinit();

    try std.testing.expectError(
        error.InvalidEditorClassRegistrationLevel,
        registry.addEditorClasses(.{EditorOnlyFixture}, .{}, .{
            .instance_allocator = std.testing.allocator,
        }),
    );
    try std.testing.expectEqual(0, registry.classes.items.len);
    try std.testing.expectEqual(0, registry.editor_classes.items.len);
    try std.testing.expectEqual(0, registry.editor_plugin_classes.items.len);
}

test "addEditorPluginClasses rejects classes below the editor level" {
    var registry: godot.Registry = .{ .arena = .init(std.testing.allocator) };
    defer registry.deinit();

    try std.testing.expectError(
        error.InvalidEditorPluginRegistrationLevel,
        registry.addEditorPluginClasses(.{EditorPluginFixture}, .{}, .{
            .instance_allocator = std.testing.allocator,
        }),
    );
    try std.testing.expectEqual(0, registry.classes.items.len);
    try std.testing.expectEqual(0, registry.editor_classes.items.len);
    try std.testing.expectEqual(0, registry.editor_plugin_classes.items.len);
}

test "Registry wiring analyzes classes, namespaces, and options" {
    _ = &checkRegistryWiring;
}

const std = @import("std");

const godot = @import("../../godot.zig");
const annotations = godot.annotations;
const classes = godot.classes;
const registration = godot.registration;
