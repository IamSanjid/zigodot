# Registration

Registration is an optional convenience layer. The low-level pieces are usable
without `Registry`.

## Public surface

The facade exposes the registration layer as a module plus a convenience type:

```zig
godot.registration.Registry
godot.registration.ClassOptions
godot.registration.EditorClassOptions
godot.registration.ClassRegistration
godot.registration.PostRegistrationCallback
godot.registration.instance
godot.registration.notification
godot.registration.Notification
godot.registration.property
godot.registration.virtuals
godot.registration.methods
godot.registration.classdb

godot.registration.CreateInstance
godot.registration.RecreateInstance
godot.registration.FreeInstance

godot.Registry // == godot.registration.Registry
```

The `registration/*.zig` helpers work without `Registry` but belong to this
template's hand-written layer and codegen stack; the layer is not a
standalone package. `Registry` adds grouping and lifecycle convenience.

## Class data vs class options

```zig
pub const ClassOptions = struct { // comptime
    auto_onready: bool = false,
    auto_property_cleanup: bool = false,
    is_exposed: bool = true,
    is_runtime: bool = true,
    icon_path: ?[:0]const u8 = null,
    is_virtual: bool = false,
    is_abstract: bool = false,
    depth: u8 = 2,
};

pub const EditorClassOptions = struct { // comptime; addEditorClasses/addEditorPluginClasses
    auto_onready: bool = false,
    auto_property_cleanup: bool = false,
    is_exposed: bool = true,
    icon_path: ?[:0]const u8 = null,
    is_virtual: bool = false,
    depth: u8 = 2,
};

pub const ClassRegistration = struct { // runtime, heap-stored per addClasses call
    instance_allocator: Allocator,
    gpa: ?Allocator = null,
    register_at_level: interface.InitializationLevel = .scene,
};
```

- `ClassOptions` is comptime: it selects callback shape (`auto_onready`,
  `auto_property_cleanup`), the class mode (`is_virtual`, `is_abstract`),
  supplies the per-group `ClassCreationInfo6` flags (`is_exposed`,
  `is_runtime`, `icon_path`), and controls namespace traversal (`depth`).
  Editor-only classes use `EditorClassOptions` and the `addEditorClasses` /
  `addEditorPluginClasses` entry points instead; see
  [Editor-only classes](#editor-only-classes).
- `ClassRegistration` is the runtime value stored through `class_userdata`;
  `instance_allocator` creates and frees the user instance. `gpa` is passed to
  `InitCallback` and `DeinitCallback`, falling back to `instance_allocator` when
  null. `OnReady` initialization receives owner/base, not an allocator.
- `auto_property_cleanup` is compile-time free-time policy and off by default.
  `Registry` passes it to `FreeInstance(T, Base, auto_property_cleanup)`. When
  true, the free-instance callback runs `annotations.deinitPropertyFields` on
  the class's `Property` fields after `DeinitCallback`; property fields are
  user-managed without it. Standalone users pass the boolean directly to
  `FreeInstance`, or call the helper from their own free callback. The failed
  `InitCallback` path below gets its own best-effort cleanup regardless of this
  flag.
- `is_exposed = false` hides the class from ClassDB/editor class listings.
- `is_runtime = true` (default) registers a runtime class: the editor builds a
  placeholder from the native base instead of the extension instance, so
  extension code does not run there. Set it to false for tool classes that must
  run in the editor; runtime builds always use the real class.
- `icon_path` is an editor-only `res://` icon path; `Registry` keeps its
  process-lifetime `String` and never frees it.
- `is_virtual = true` hides the class from editor creation dialogs, the resource
  picker, and docs while keeping it instantiable: it installs every callback. It
  requires `is_exposed = true`, because `ClassDB::is_virtual()` reports
  `can_instantiate(class) && is_virtual`; the combination is a compile error.
  See [classdb.md](classdb.md).
- `is_abstract = true` is the no-instance class mode: `Registry` installs no
  creation, recreation, free, notification, or virtual callback and sets
  `ClassCreationInfo6.is_abstract`, so ClassDB reports the class as
  non-instantiable. Only static methods, signals, and integer constants may be
  registered; `Property`/`OnReady`/`Base`/`PropertyGroups` declarations,
  instance callbacks, `Override`s, and non-static methods are compile errors.
  Because `ClassOptions` applies to a whole `addClasses` call, an abstract class
  needs its own group. It cannot combine with `is_virtual`, `auto_onready`, or
  `auto_property_cleanup`; see
  [classdb.md](classdb.md#d6-is_virtual-is-a-tooling-flag-only-is_abstract-removes-instances).
- Editor-only classes are a separate mode, not a `ClassOptions` flag; see
  [Editor-only classes](#editor-only-classes) and
  [Editor plugins](#editor-plugins).
- `depth` controls namespace traversal: `1` registers direct extension classes
  only; `2` (default) also descends one nested namespace level. Different groups
  can have different allocators and registration levels.

## Grouped registration

One call registers a group:

```zig
try registry.addClasses(
    .{ A, B, C },
    .{ .auto_onready = true },
    .{
        .instance_allocator = pool,
        .gpa = gpa,
        .register_at_level = .scene,
    },
);
```

One class is a one-element group:

```zig
try registry.addClasses(.{A}, .{}, .{ .instance_allocator = allocator });
```

`addClasses` allocates one `ClassRegistration` per call, shared by all classes
in it; use another call for another group.

The class name is `T.GodotClassName` when present, otherwise the short Zig type
name, so a file-root class uses its file stem. Two files with the same stem
collide at runtime, so give one an explicit `GodotClassName`. Duplicate names
are rejected. `addClasses` also accepts a namespace struct and registers the
extension classes it contains, expanding nested public namespaces up to
`ClassOptions.depth`.

`addClasses` returns errors such as `DuplicateClassName`; `addEditorClasses`
and `addEditorPluginClasses` return `InvalidEditorClassRegistrationLevel` and
`InvalidEditorPluginRegistrationLevel` when the group is not registered at the
`.editor` level. Report registration failure from the entry symbol and fail
extension startup.

## Scanned class groups

`build/class_files.zig` generates namespace modules from files containing
`pub const Extends =`:

```zig
try registry.addClasses(
    .{ @import("example.runtime.gen.zig") },
    .{ .auto_onready = true, .is_runtime = false },
    .{ .instance_allocator = allocator },
);
```

The package example runs two scans as an advanced pattern-scanning example: one
collects runtime classes while excluding editor/plugin naming, and one selects
the editor helpers and plugins by file-name pattern. `example_runtime`
registers through `addClasses`, `example_editor` registers helpers through
`addEditorClasses`, and the plugin through `addEditorPluginClasses`
([Editor-only classes](#editor-only-classes)).

Separate generated modules let groups use different `ClassOptions`, allocators,
or registration levels:

```zig
try registry.addClasses(
    .{ @import("game.gen.zig"), @import("editor.gen.zig") },
    .{ .is_runtime = false },
    .{ .instance_allocator = allocator },
);
```

Each module is a namespace of file-root classes; `addClasses` expands public
types up to `ClassOptions.depth` (default 2), reaching nested files such as
`test_node2.zig`. The scanner is example wiring; patterns and ignores are in
[README.md](README.md#class-file-scanning) and the build step in
[build.md](build.md).

## Extension-class parents

A registered extension class must directly extend an engine class. The Godot 4
extension API does not support extension-to-extension class inheritance, so
`Registry` rejects it with a compile error. `reflect` can still analyse an
extension-to-extension `Extends` chain, but it cannot be used as a registered
class parent yet.

## Registry is optional

A user who wants a different registration model can use the builders directly:
create-instance (`CreateInstance`), recreate-instance (`RecreateInstance`),
free-instance (`FreeInstance`), notification, and virtual lookup callbacks. They
can then call `classdb_register_extension_class6` themselves; `Registry` forces
no pooling, arena, or instance-creation policy.

A standalone create callback must follow the same
[creation order](#instance-lifecycle), including attaching the instance before
`.init` initializers and `InitCallback`, and the same
[failed-`InitCallback` cleanup](#instance-lifecycle) before detaching (partial
best-effort cleanup); `RecreateInstance` runs that same sequence when the engine
reloads the library. Generated classes expose `attachInstance(T, instance)`,
`asInstance(T)`, and `detachInstance(T)` for manual binding. All three must use
the same class and `T` (the extension's direct engine parent,
`EngineBaseType(T)`), because the binding token is per class and type;
`typeToken(T)` returns that token. Detach before destroying an attached
instance: the engine keeps the class's extension pointer, so the notification
and free callbacks and the property accessors then see a null instance. Do not
dispatch virtuals or methods on a detached instance: the virtual callback
assumes a live attached instance and has no null guard, and the method ptrcall
adapter dereferences the instance handle without one (the method `call_func`
path reports a call error instead, but validated calls use ptrcall). See
[Hot reload](#hot-reload). For free-time property cleanup, pass `true` to
`FreeInstance`, or call `annotations.deinitPropertyFields` from the free
callback directly.

Signals, integer constants, methods, and the property accessors/static property
entries are not part of `ClassCreationInfo6`. A class registered without
`Registry` still needs its class-level metadata written: call
`godot.registration.classdb.postRegistrationCallback(T)` with the same library
and class name immediately after `classdb_register_extension_class6`, at the
same level. Skipping it registers a class whose signals fail to connect, whose
constants do not exist, whose methods are unknown to the engine, and whose
`Property` fields have no engine property, with no compile error.

The preflight is compiled into the callback factory: while
`postRegistrationCallback(T)` is instantiated, `registration/member_names.zig`
checks property names and generated accessor names against methods, signals,
constants, and enums before any runtime registration. A class registered
without the callback bypasses that compile-time check as well as the family
registrations; there is no separate public entry point for the preflight alone.

## Where registration runs

- `godot.init` installs the initialize/deinitialize callbacks and creates the
  process-wide `Registry`.
- `godot.lifecycle.initialize` registers each ordinary class at its
  `ClassRegistration.register_at_level`. At the `.editor` level, and only inside
  an editor, it then registers `editor_classes` (no plugin dispatch) and
  `editor_plugin_classes` (registration followed by `editor_add_plugin`); see
  [Editor-only classes](#editor-only-classes) and
  [Editor plugins](#editor-plugins).
- `godot.lifecycle.deinitialize` unregisters ordinary classes for the current level and
  removes each handled list entry so the minimum-level fallback cannot
  unregister it twice. At the `.editor` level inside an editor it also removes
  each plugin (`editor_remove_plugin` before
  `classdb_unregister_extension_class`, so the plugin leaves the editor while
  its class still exists) and unregisters the editor-only helper classes; other
  levels stay in their lists. At the configured minimum level a fallback pops
  and unregisters ordinary classes left at or above it (for recovery or a
  skipped deinitialize level), frees the registry arena, and marks the registry
  uninitialized; it never touches the editor-only lists, whose entries are
  dropped with the arena. Tools-enabled binaries raise the editor level in game
  runs too, so both lifecycle calls check `Engine.is_editor_hint` before
  touching an editor-only list.
- Call `godot.registry().addClasses(...)` from the entry symbol after
  `godot.init` and before returning. Registration errors should fail the entry
  symbol.

## Editor-only classes

Not every editor-only class is a plugin. Dock `Control`s,
`EditorInspectorPlugin`, `EditorImportPlugin`, `EditorExportPlugin`, and gizmo
helpers exist only in the editor but must not be added as plugins.
`addEditorClasses` groups them:

```zig
try godot.registry().addEditorClasses(
    .{ example_editor.TestEditorOnly, example_editor.TestEditorDock, example_editor.TestInspectorPlugin },
    .{},
    .{
        .instance_allocator = godot.engine_allocator,
        .register_at_level = .editor,
    },
);
```

- It takes `EditorClassOptions` (no `is_runtime`/`is_abstract`) and appends each
  class to `Registry.editor_classes`; ordinary classes go only to
  `Registry.classes` and plugins only to `Registry.editor_plugin_classes`, so
  every class is in exactly one list.
- The group needs `register_at_level = .editor`; any other level is
  `InvalidEditorClassRegistrationLevel` (the method does not log, so the entry
  symbol reports it). `addClasses` is not an editor-only path: `ClassOptions`
  keeps the class in `classes` and registers it in game runs too.
- At the `.editor` level and only when `Engine.is_editor_hint` is true,
  `godot.lifecycle.initialize` registers the class and its post-registration metadata;
  `godot.lifecycle.deinitialize` unregisters it at the same level. No
  `editor_add_plugin`/`editor_remove_plugin` dispatch happens for it, and a
  game process never sees it.
- The examples are `src/example/TestEditorOnly.zig`
  (`example_editor.TestEditorOnly`: `Extends = Node`, a `Base` marker),
  `src/example/TestEditorDock.zig` (`example_editor.TestEditorDock`:
  `Extends = Control`; `InitCallback` sets the control name, and `_enter_tree`
  constructs a `Label` and hands it to the dock with `.take()`), and
  `src/example/TestInspectorPlugin.zig` (`example_editor.TestInspectorPlugin`:
  `Extends = EditorInspectorPlugin`; only `_canHandle` is declared, and it
  claims `TestNode`). `src/entrypoint.zig` registers all three in one group;
  `TestEditorPlugin` constructs and installs the dock and inspector helpers
  from its plugin lifecycle ([Editor plugins](#editor-plugins)).
- Helpers are never instantiated or added by the lifecycle: registration only puts
  the class in ClassDB. A plugin (or other editor code) constructs an instance
  and installs it. `add_control_to_dock` copies the dock tab title from the
  control's `name` when it runs, so set the name before that call
  (`InitCallback` is early enough).

Live coverage: the editor-mode fixture asserts `LiveEditorOnly`,
`LiveEditorDock`, and `LiveEditorInspector` are in ClassDB and that
`LiveEditorOnly` does not derive from `EditorPlugin`; it also constructs and
installs the dock and inspector helper through the plugin and removes and
releases both on exit. The game-process suite asserts the editor-only helper
classes and the plugin class are absent. The decision record is
[classdb.md D8](classdb.md#d8-editor-only-classes-use-two-editor-only-registry-lists).

## Editor plugins

An editor plugin is a registered class whose engine parent, `EditorPlugin`,
exists only in an editor process and only after the `.editor` initialization
level. `addEditorPluginClasses` groups them; the decision record is
[classdb.md D8](classdb.md#d8-editor-only-classes-use-two-editor-only-registry-lists).

```zig
try godot.registry().addEditorPluginClasses(
    .{example_editor.TestEditorPlugin},
    .{},
    .{
        .instance_allocator = godot.engine_allocator,
        .register_at_level = .editor,
    },
);
```

- The class is appended to `Registry.editor_plugin_classes`; the arena owns all
  three lists, the lifecycle appends nothing, and deinitializing removes handled
  entries.
- `addEditorPluginClasses` takes `EditorClassOptions`, forcing
  `is_runtime = false`/`is_abstract = false`, and rejects any
  `register_at_level != .editor` with `InvalidEditorPluginRegistrationLevel`:
  `EditorPlugin` does not exist before that level. The method does not log, so
  the entry symbol's registration error report covers it. The engine raises
  scene extensions first, then registers editor types and runs the editor-level
  extension pass (`main.cpp`), so scene level cannot see `EditorPlugin`.
- The group is a compile error unless `is_exposed = true` and every class
  inherits `EditorPlugin` through `Extends`/`Base`; the engine instantiates and
  adds a plugin by class name. The option set applies to the whole call, so a
  plugin class needs its own group.
- At the `.editor` level, `godot.lifecycle.initialize` registers ordinary classes, then
  editor-only helpers, then runs the plugin loop only when
  `Engine.is_editor_hint` is true; a tools-enabled binary raises the level in a
  game run, so the level alone is not proof of an editor process. Inside the
  editor it registers the class and its post-registration metadata, then
  dispatches `editor_add_plugin`, which the engine queues until its
  `EditorNode` exists.
- `godot.lifecycle.deinitialize` dispatches `editor_remove_plugin` *before*
  `classdb_unregister_extension_class`, so the plugin leaves the editor while
  its class still exists, then unregisters the editor-only helpers. The hint
  check gates the same path in game runs.
- No cache or mirrored state: the editor hint is re-queried on each lifecycle
  call and never cached, because a library/process is not assumed to stay in one
  mode. Hot reload recreates the plugin through the normal full registry
  deinitialization/initialization; there is no retained editor state.
- No entry-symbol guard is needed: `lifecycle.zig` owns the editor-hint skip. User
  code that needs editor detection can read the `Engine.is_editor_hint` binding
  (`godot.singletons.Engine.get().isEditorHint()`); the lifecycle's internal
  helper wraps exactly that binding.

`src/example/TestEditorPlugin.zig` is the minimal example
(`example_editor.TestEditorPlugin`: `Extends = EditorPlugin`, a `Base` marker,
`_enter_tree`/`_exit_tree` overrides, and no explicit `GodotClassName`, so the
class name falls back to the type name `TestEditorPlugin`) and
`src/entrypoint.zig` keeps its registration in a separate group at the
`.editor` level.

The example owns the editor helpers it installs: an `Owned(TestEditorDock)`
dock (a `Control`, so not `RefCounted`) and a `Ref(TestInspectorPlugin)`
inspector helper. `_enter_tree` constructs both with `godot.construct`, adds the
dock with `addControlToDock(.left_ul, dock.base.get(), .{})`, and installs the
inspector with `addInspectorPlugin(inspector.base.get())`. `_exit_tree` removes
the inspector and releases the `Ref`, then removes the dock with
`removeControlFromDocks` and deinits the `Owned` handle, so each helper is
released after its remove dispatch and while its class still exists.

Live coverage uses the fixture in the committed `godot-test/editor/` project:
`test-godot-live-editor` runs it in a headless editor and requires the
`EDITOR TESTS PASSED` stderr marker; the fixture asserts `LiveEditorPlugin`
registers and enters the tree, `EditorInterface` resolves, the editor-only
`LiveEditorOnly` helper is present without being an `EditorPlugin`, and the
plugin constructs and installs `LiveEditorDock` (checking the dock is parented
into the editor) and `LiveEditorInspector`. The separate game-process project
(`godot-test/runtime/`) asserts the plugin class and the editor-only helper
classes are absent there.

## Instance lifecycle

Creation order for a registered class:

1. Construct the engine base with `Base.construct()`, which returns the base's
   typed ownership handle (`Ref(Base)` for a `RefCounted` base, `Owned(Base)`
   otherwise; no implicit post-initialize).
2. Allocate the user instance with `instance_allocator`.
3. Initialize field defaults (`reflect.initFieldsDefault`).
4. Reset default-initialized annotation fields
   (`annotations.initAnnotFieldsDefault`): the `OnReady` wrappers go back to
   `value = null`. No user code runs and the base is not used.
5. Initialize the `Base` marker field (`annotations.initBase`).
6. Attach the extension instance to the engine base
   (`base.attachInstance(T, child)`). The extension pointer and instance binding
   are installed here; a failed creation detaches them again.
7. Run eager `Property` `.init` initializers
   (`annotations.initPropertyFields`), with the instance attached.
8. Call the optional `InitCallback`. If it returns an error, the failure path
   below runs.
9. Send the post-initialize notification only when `p_notify_postinitialize` is
   true.

Step 6's attach precedes the property-initializer loop, so engine calls made
from a `.init` initializer see the extension instance; the field-order contract
is in [properties.md](properties.md#creation-time-initializers).

If `InitCallback` returns an error, creation fails: the framework detaches the
engine instance, frees its instance binding, and destroys the Zig instance.
Creation additionally releases the engine base through the `Base.construct()`
typed handle's `deinit()`: that drops the creation reference for a `RefCounted`
base and destroys a non-`RefCounted` one.
[ownership.md](ownership.md#construction) records the handoff rule.

`DeinitCallback` does not run on this failure path, and full property cleanup is
unsafe: a field without a default or `.init` initializer is still undefined when
`InitCallback` returns an error, so walking every `Property` field would read
garbage. The framework instead runs a partial best-effort cleanup while the
instance is still attached: for each field that declares a custom `.init`
initializer and uses `.deinit = .best_effort`, it releases the value the
initializer stored. That is the full extent of the cleanup:

- `.init` values on fields whose cleanup is a custom `.deinit` hook
  (`fn (*Owner, *T) void`) leak: the hook is not run because the owner may be
  partially initialized and has no failed-creation contract;
- fields without a custom `.init` initializer are not touched: their value may
  still be `undefined`;
- values `InitCallback` created or assigned itself are not tracked and leak
  unless init code releases them; `InitCallback` owns its failure cleanup and
  must release everything it acquired before returning the error, except the
  `.init` values the framework released above.

Compile time cannot catch these gaps: declarations show which fields exist, not
which values were initialized or assigned before the error, so no compile-time
rule can prove a field holds a live value to release. User rule: release
everything `InitCallback` acquires with `errdefer` on every error return; for
an `.init` field that must be cleaned on failed creation, declare
`.deinit = .best_effort` (a custom `.deinit` hook's `.init` value leaks on this
path). Do not "fix" the gap with a blanket cleanup: revisit only with
initialized-field tracking that can prove a field holds a live value. Normal
free-time cleanup is unchanged (see the free-time steps below).

The lifecycle callbacks are declaration markers. `InitCallback`,
`DeinitCallback`, and `NotificationCallback` declare `marker.Kind.init_callback`,
`deinit_callback`, and `notification_callback`; discovery checks that kind and
still validates the callback signature. Identity rule:
[annotations.md](annotations.md#marker-identity).

Freeing:

1. Call the optional `DeinitCallback`.
2. When `FreeInstance` is built with `auto_property_cleanup = true`, call
   `annotations.deinitPropertyFields(T, instance)`: each field runs its declared
   `.deinit` mode (a custom `fn (*Owner, *T) void` hook, or `.best_effort` for
   value `deinit`, which releases `Ref`/wrapper references); a field with no
   `.deinit` mode is skipped; see
   [properties.md](properties.md#explicit-cleanup).
3. Destroy the user instance with `instance_allocator`.

`reflect.initFieldsDefault` only initializes fields that declare defaults.
Fields without defaults are the user's responsibility: provide a default,
initialize them with a `.init` initializer or in `InitCallback`, or accept that
they are undefined until set. There is no implicit empty default for owning
values: a `Property` `Ref` field declares `= .init(Ref(T).empty)` or another
owned value. The framework does not force a zero-initialization policy.

For a class extending `RefCounted`, `Base.construct()` returns an object with
refcount 1, which the engine create-instance contract expects. Do not call
`initRef` or `unreference` on a live extension object manually; the engine owns
the base once the create-instance callback returns and `free_instance` is its
destructor hook. A failed creation is the exception: the factory releases the
handle with `deinit()`, per [ownership.md](ownership.md#construction).
`initFieldsDefault` is a generic helper and remains public; it is not
annotation-specific.

Generated binding classes expose two raw constructors; the codegen class
wrappers (`godot.classes.*`) move the raw creation pointer into `Ref(Class)` or
`Owned(Class)` with no extra retain:

- `construct()` uses `classdb_construct_object3`: no implicit
  `NOTIFICATION_POSTINITIALIZE`, and a `RefCounted` class already has refcount 1.
- `constructLegacy()` uses `classdb_construct_object`: that interface sends
  `NOTIFICATION_POSTINITIALIZE` internally, and the generated helper additionally
  calls `init_ref` for `RefCounted`. It is omitted when the generator runs with
  `--strip-deprecation` because the underlying interface function is compiled
  out in that mode.

Registration uses `construct()` and sends post-initialize itself only when the
engine asks for it. The typed result is documented in
[ownership.md](ownership.md#construction).

## OnReady

At creation, `initAnnotFieldsDefault` only resets the `OnReady` wrapper to its
default (`value = null`); it does not resolve `.Node(path)` or call
`.Call(func, args)`. Actual values are resolved:

- automatically when `auto_onready = true`, the class extends `Node`, declares at
  least one `OnReady` field, and the class has a `Base` marker, on
  `post_enter_tree` while the node is not ready, or on
  `NOTIFICATION_EXTENSION_RELOADED` when the reloaded node is already inside the
  tree, or
- manually by calling `godot.annotations.initOnReadyFields(...)`.

Auto-OnReady is opt-in. A non-`Node` class that enables it with `OnReady` fields
is rejected with a compile error, because only `Node` sends the
`post_enter_tree` notification it waits for.

## Hot reload

Every instantiable class registered through `Registry` supports editor hot
reload: `Registry` installs a `recreate_instance_func` built by
`godot.registration.RecreateInstance`. The descriptor must set
`reloadable = true`; `build/godot.zig`'s `addBundle` does by default
(`BundleOptions.reloadable`, overridable in the root `build.zig`; a generated
project exposes `-Dreloadable`). Reloading exists only in editor builds, and the
engine disables it for an extension when a class with a creation callback has no
recreate callback. An abstract class installs neither callback, so it has no
instance to reload.

On reload the engine:

1. Stores the `PROPERTY_USAGE_STORAGE` values of every live instance, skipping
   values equal to a non-NIL class default and null objects without
   `PROPERTY_USAGE_STORE_IF_NULL`.
2. Unloads the old library: `godot.lifecycle.deinitialize` unregisters the classes, and
   for each live instance the engine calls our free-instance callback.
   `DeinitCallback` and opt-in property cleanup run there.
3. Loads the new library and re-runs initialization, so the classes are
   registered again, including their property accessor methods and static
   property entries.
4. Calls our recreate callback. It runs the same
   [creation sequence](#instance-lifecycle), minus `Base.construct` and the
   post-initialize notification, and installs the instance binding.
5. Restores the stored storage-usage values through the class's setter.
6. Sends `NOTIFICATION_EXTENSION_RELOADED`.

Consequences:

- `InitCallback` runs again on reload. It runs before the engine restores storage
  values, so it sees creation-time values, not saved ones.
- Only storage-usage properties are restored afterwards. Other properties and
  plain Zig fields reset to their creation-time values.
- Each reload leaks the previous class `GDType` in an engine-managed
  process-lifetime pool that GDExtension cannot free. Metadata memory grows with
  class count and reload count; restart the editor after long reload-heavy
  sessions if that matters.
- With auto-OnReady enabled, `OnReady` fields re-resolve on
  `NOTIFICATION_EXTENSION_RELOADED` for a node already inside the tree; with
  `auto_onready = false` they stay null unless a `NotificationCallback`
  resolves them ([OnReady](#onready)).
- If recreation fails, the engine reports the error and the object keeps its
  base without an extension instance; do not dispatch virtuals or methods on it
  afterwards. A virtual callback assumes a live instance and dereferences the
  attached pointer, and the method `ptrcall_func` adapter dereferences the
  instance handle, so calling either on a base with no instance is undefined
  behavior; the method `call_func` path is the only one that reports
  `instance_is_null` instead. The framework does not install a null-instance guard;
  treat such an instance as invalid in extension code.

## Properties

When a class declares `Property` fields, the per-class post-registration
callback registers their static ClassDB surface: one generated `get_<field>` /
`set_<field>` accessor method per field first, then the `PropertyGroups`
sections and static property entries in `property.layout(T)` order. The engine
resolves the accessor names when it registers each property and passes a fixed
index for an indexed property; a read-only field registers no setter. There is
no dynamic `ClassCreationInfo6` set/get/property-list property callback; the
only property callbacks are the optional inspector revert pair, selected by the
property backend's `revertCallbacks` from the creation info when a field
declares `.revert` ([properties.md](properties.md#revert-values)).

A set value is decoded with the owning intent (a converter's `.from_engine`
adopts the engine value), and a get value is copied into an owning Variant from
the field's borrowed value; both go through the internal conversion layer. A
revert value is copied the same way (borrowed, never released, so not an owned
temporary), and stored values are released through the field's declared cleanup
mode, delegating to the marker `.cleanup` hook for a converter
([conversion.md](conversion.md)).

Property options, backend dispatch, and cleanup rules are in
[properties.md](properties.md); registration owns the order and the
accessor-before-property constraint
([classdb.md](classdb.md#registration-pipeline)).

## Class-level metadata

Signals, integer constants, and methods are not `ClassCreationInfo6` callbacks.
They are registered per class, after the class itself. `Registry` stores an
optional `post_registration_callback` for each registered class and
`godot.lifecycle.initialize` runs it immediately after `classdb_register_extension_class6`,
for the same class and the same initialization level:

- a class's `annotations.Signal` declarations register through
  `classdb_register_extension_class_signal`; each argument's Variant type and
  engine class name are derived through the internal conversion layer
  (`Variant` registers as untyped `.nil`; see [conversion.md](conversion.md));
- a class's `annotations.Constants` markers register integer constants, enums,
  and bitpack flags through `classdb_register_extension_class_integer_constant`;
- a class's `annotations.Methods` containers register one
  `GDExtensionClassMethodInfo` per `Method` through
  `classdb_register_extension_class_method`, with both call adapters and the
  registered argument/return metadata
  ([classdb.md](classdb.md#d4-methods-are-declared-in-one-methods-container));
- a class that declares none of these stores a null callback and does no extra
  work.

The ordering is a contract owned by
[classdb.md](classdb.md#registration-pipeline): never defer this metadata to a
later initialization level or after another class derives from it.
`classdb_unregister_extension_class` drops the metadata with the class, so
`godot.lifecycle.deinitialize` needs no extra calls.

## Namespace detection

`isLikelyNamespace` is only a shape check: a zero-field, non-tuple struct. A
zero-field struct may still be a valid extension class, so registration checks
`reflect.isExtensionClass(Class)` first and only treats the struct as a namespace
when that check fails and `isLikelyNamespace` passes. Engine classes and other
types are rejected with a compile error.
