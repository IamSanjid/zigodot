# Project context

This repository is a template Godot GDExtension project written in Zig. It
combines generated GDExtension bindings and dispatch wrappers with a small
hand-written layer.

The template is a starting point. Projects clone or fork it and own the whole
tree. Generated code and hand-written policy stay separate, annotations are
opt-in, `Registry` is an optional convenience collector, and no allocation,
pooling, or instance-creation strategy is forced.

## Template model

Three kinds of files live here:

- Durable support code: the hand-written layer and its tests, generator,
  build helpers, and reference docs. Users should be able to keep these
  unchanged while they write their game.
- Package example: `example/entrypoint.zig`, `example/`, the two example
  scans in `build.zig` writing `example/runtime.gen.zig` and
  `example/editor.gen.zig`, and their registration. It is a working
  example for this package, not copied into generated projects: `zig build
  template` always excludes `example/` and writes the template's own
  `src/entrypoint.zig` in the generated project. Generated projects get the
  template's starting scaffold; the default template's single generic runtime scan writes
  `src/runtime_classes.gen.zig` (empty until classes are added), and
  `-Dlevel=minimal` keeps bindgen/codegen/gen and the bundle install only while
  `-Dlevel=default` also keeps the test wiring.
- Generated output: bindgen/codegen trees and scanned `*.gen.zig` modules.
  Never edit by hand; regenerate with the matching build step.

`zig build template` implements project generation. See
[docs/more/build.md](docs/more/build.md#project-generation) for the copy contract and
[README.md](README.md) for the after-cloning checklist. The generator writes
the root project files but no `.gdextension`: a copy's `build.zig`
calls `addBundle` to render the descriptor and attaches the returned step to
the install step; the bundle root is Zig's standard `--prefix`.

Users can keep the full hand-written layer, use it without `Registry`, or use
only the raw bindings layer ([docs/more/bindings-only.md](docs/more/bindings-only.md)).

## Goals

- GDExtension ABI correctness first.
- Stay clone-friendly: a project can own, edit, or remove every layer.
- Keep generated bindings, generated dispatch code, and hand-written policy
  separate.
- Do not force class registration, allocation, or instance lifetime through one
  API.
- Let users opt into automatic behavior with small annotations and helpers.
- Keep the common path small enough that users can replace parts themselves.

## Layers

Layer ownership and import direction are documented in
[docs/more/architecture.md](docs/more/architecture.md) and
[docs/more/build.md](docs/more/build.md). The invariant: generated code must not depend on
annotations or registration policy; generated class files may import the
hand-written `ownership.zig` for typed constructors and `Ref`-typed results (its
`annotations/conversion.zig` marker import is the only path to annotations),
`construct.zig` for the shared class-level `construct` alias, `enums.zig` for
engine enum types, and the hand-written `signal.zig` for shared `Signal`
descriptors and the instance-bound `signal` method (marker identity, typed emit,
and connect policy stay external); the generated `Callable` may alias the
internal hand-written `callable.zig` (alias-only, deliberate file-level cycle),
generated vararg wrappers may import the hand-written `variant_args.zig` (which
encodes their arguments and releases owned copies after the synchronous binding
call), and `godot.zig` is a facade only.

## Ownership invariant

The handle model is stated once in [docs/more/ownership.md](docs/more/ownership.md). The
rules that shape this code:

- `Ref(T)` is the shared `RefCounted` handle (`empty`, `init`, `clone`, `take`,
  `get`, `isNull`, `deinit`); `Owned(T)` is exclusive manual ownership for
  non-`RefCounted` objects; raw `?*T`/`*T` and `Base(T)` are borrowed.
- `Class.construct()`/`constructLegacy()` return the typed handle, taking over
  the raw creation pointer/reference. `Property` stores `Ref(T)`, never a raw
  `RefCounted` pointer; generated engine-method results use `Ref(T)`; their
  arguments stay raw and borrowed. Create-instance hands a successful base to the
  engine with `.take()` and releases a failed one with `.deinit()`.
- On init failure, creation and recreation detach and destroy the Zig instance,
  and creation also releases the base. The framework does not run
  `deinitPropertyFields` and `DeinitCallback` does not run: fields without a
  default or `.init` may still be undefined, so a blanket walk would read
  garbage. Instead it runs a best-effort cleanup of fields with a custom `.init`
  initializer and `.deinit = .best_effort` while the instance is still attached;
  custom hooks (`fn (*Owner, *T) void`) and fields without a custom initializer
  are untouched, and
  `InitCallback` owns everything it created (known leak limitation on the
  init-failure path; revisit only with initialized-field tracking).
- Virtual callback arguments are engine-defined: exact generated types, borrowed
  for the call. A plain return is encoded into the slot: object pointers are raw
  borrowed and the `RefCounted` return slot takes its own reference, while
  managed/packed/`Variant` results move into the slot (no copy, no release after
  the callback). A non-void return may instead be `MethodResult(T)` when
  `conversion.engineType(T)` equals the generated return and `T` supports
  ptrcall; `.take` transfers and `.borrow` copies/retains, and a raw
  object-pointer wrapper has only `.borrow`. Virtuals have no `.result` option.
  A plain raw object return cannot transfer a fresh object: `construct()` owns
  the creation reference and the slot write adds another, so
  `construct().take()` raw leaks it. Hand a fresh object over with
  `MethodResult(Ref(T))` `.take`, or return `.get()` of a stored handle. A
  `.borrow` result must reference storage the implementation releases; a
  temporary `.borrow` value leaks. Canonical:
  [docs/more/virtuals.md#result-ownership](docs/more/virtuals.md#result-ownership).
- Registered extension methods declare result ownership explicitly; the
  canonical policy is
  [docs/more/classdb.md#result-ownership](docs/more/classdb.md#result-ownership). Method
  and callable-handler arguments are call-scoped borrowed, and the call adapters
  in `call.zig` enforce that rule: direct types are accepted, a converter needs
  `.from_borrowed` (a call-scoped view) or must be a value converter, and an
  owning converter without a view is a compile error. `Ref(T)` deliberately has
  no view, so declare the borrowed raw pointer and wrap it with `Ref.init` inside
  the implementation. A typed container wrapper's view is accepted and must not
  be stored or deinitialized.
- Signal emit and connect require a mutable `*T` owner: both change engine object
  state, and the engine base is resolved through the const-correct
  `reflect.engineBasePointer` chain, so a `*const T` receiver is a compile error.
- Signal emit borrows a call-scoped `Variant` view for inline/plain values,
  managed inline builtins, `Variant`, and object pointers, `RefCounted` included;
  borrowed object views pin no reference, so the Zig caller must keep its own
  reference alive through the synchronous emit. Owning Variants (deinitialized
  after dispatch) exist only for engine-owned storage: heap builtins, packed
  arrays, and managed-engine converters. Borrowed views are never deinitialized
  or stored; deferred connections copy and retain their arguments.
- Consumers do not manage reference counts directly: properties use `.set`/
  `.deinit` modes, signals release only their owning temporaries.

## Layout

```text
example/entrypoint.zig    package example entry point; replace this
example/                  package example classes (runtime, editor helpers, plugins; not copied)
example/runtime.gen.zig   generated runtime class namespace (ignored)
example/editor.gen.zig    generated editor class namespace (ignored)
src/                      hand-written layer plus generated subtrees
  dispatcher.zig          process-wide default dispatcher: Default, default(), dispatch()
  lifecycle.zig           registry state and engine class-registration callbacks
  log.zig                 richLogFn for std_options
  godot.zig               public facade imported as `godot`
  abi.zig                 dependency-free canonical scalar/builtin ptrcall slot layout
  ptrcall.zig             internal direct ptrcall object-slot rules (RefCounted reference slots, extension base/instance)
  heap.zig                engine-backed allocator
  ownership.zig           Ref/Owned handles, typed-construct ownership, and engine-object retain/release primitives
  construct.zig           typed construction of engine and extension classes; generated classes use its Construct alias
  conversion.zig          declared-type facts/queries and crossing operations: support, engine/Variant type, class name, capability hooks (to_engine/take_to_engine/from_engine/from_borrowed/cleanup), decode intents, copy vs transfer encoding, and release; only its read-only queries are exported as godot.conversion
  collections.zig         typed Array/Dictionary builtin handles (borrowed views in calls, owning storage/results); declared conversion types
  callable.zig            internal Callable implementation (heap closures and member methods; aliased by the generated builtin)
  signal.zig              shared signal core: unified Signal descriptor, typed emit/connect, erased Connection, and the instance-bound signal handle (godot.signal)
  call.zig                internal engine call adapters: call-argument surface checks (method/callable diagnostics), argument ownership/slot facts, Variant call_func skeleton, method ptrcall orchestration
  variant_args.zig        vararg argument encoding for generated vararg wrappers (varArgs encoding and owned-entry release)
  reflect/                type, hierarchy, object, and function helpers
    reflect.zig
    hierarchy.zig
    meta.zig
    functions.zig
    base.zig
    objects.zig
    extension.zig
    defaults.zig
  annotations/            opt-in markers
    annotations.zig
    base.zig
    conversion.zig        Conversion marker: capability hooks for custom value types
    on_ready.zig
    property.zig
    property_hint.zig
    init.zig
    marker.zig            shared marker identity (Kind, kindOf, is)
    init_callback.zig
    deinit_callback.zig
    notification_callback.zig
    override.zig
    signal.zig
    methods.zig           Method/Methods markers, discovery, signature validation, result modes
    method_result.zig     MethodResult result wrapper and the shared method/callable result policy
    constants.zig
    internal/SafeGuard.zig
  registration/           optional lifecycle, virtual, property, and class-level registration
    registration.zig
    Registry.zig
    ClassRegistration.zig
    instance.zig
    notification.zig
    virtuals.zig
    member_names.zig      compile-time engine member-namespace preflight
    property.zig          generated accessors, static properties/groups
    classdb.zig
    methods.zig           method metadata, flags, and ClassDB registration; adapters in call.zig
  bindings/               bindgen output + hand-written bindings.zig/lazy.zig/tests.zig support
  classes/                codegen class output (generated)
  builtins/               hand-written and generated builtins
  utility/                generated utility wrappers
  constants.zig
  enums.zig
  native.zig
  singletons.zig
  naming.zig
  tests.zig               normal test root; imports tests/all.zig
  tests/                  hand-written tests and compile-only checks
    all.zig               test-list aggregator imported by tests.zig
    abi.zig               canonical slot-layout leaf
    call.zig              shared call adapter and call-argument surface checks (engine-free)
    callable.zig          callable analysis (closures, member methods) and ObjectRequired tests
    classes.zig           generated bindings/codegen analysis
    collections.zig       typed container wrappers, conversion, and hints (compile-only)
    conversion.zig        declared-type conversion contract, public query facade, and compile-only coverage
    variant_args.zig      vararg argument encoding contract and compile-only coverage
    ptrcall.zig           direct ptrcall slot rules (compile-only)
    ownership.zig         Ref/Owned handles, retain/release primitives, and compile-only contracts
    annotations/          tests mirroring the annotation modules
    builtins/             tests mirroring the builtin modules
    reflect/              tests mirroring the reflect modules
    registration/         tests mirroring the registration modules
    compile_errors/       standalone probe roots with pinned compile diagnostics
    live/                 separate dynamic-library tree for test-godot-live; not in the test root
      entrypoint.zig      entry symbol; registers fixture classes
      live_abstract.zig   LiveAbstract no-instance class fixture
      live_callable.zig   LiveCallable callable and typed-connect fixture class
      live_editor_only.zig LiveEditorOnly editor-only helper fixture class
      live_editor_dock.zig LiveEditorDock editor-only dock Control fixture class
      live_editor_inspector.zig LiveEditorInspector editor-only inspector plugin fixture class
      live_editor_plugin.zig LiveEditorPlugin editor-plugin fixture class
      live_methods.zig    LiveMethods engine-method fixture class
      live_node.zig       LiveNode fixture class
      live_owned_node.zig LiveOwnedNode Owned-handle and indexed-property fixture class
      live_resource.zig   LiveResource object-element fixture class
      live_typed_node.zig LiveTypedNode typed-container and Ref-property fixture class
      live_virtual_borrow_effect.zig LiveVirtualBorrowEffect borrow-tag fixture class
      live_virtual_take_effect.zig   LiveVirtualTakeEffect take-tag fixture class
build/                    build helpers, example scan wiring, and template support
  godot.zig               reusable GDExtension bundle (addBundle) and Godot run (addRun) helper
  generator.zig           bindgen/codegen wiring (`gen` runs both concurrently; `codegen` alone does not run bindgen), generator tests, tree check
  tests.zig               test actions: layer tests, compile probes, live Godot fixture
  class_files.zig
  dependency.zig          shared zlob/tool asset resolution for helpers called from another package
  template.zig            template step wiring; embeds the copied root files
  templates/              template assets: README.md, .gitignore, .gdextension,
                          default/{build.zig,entrypoint.zig}, minimal/{build.zig,entrypoint.zig};
                          .gdextension is embedded by build/godot.zig for descriptor rendering
  tools/class_files_scan_and_gen.zig
  tools/template_gen.zig  template generator executable
generator/                host-side bindgen/codegen generator; each backend has a plan/{build,verify}/ directory, shared records in model/plan.zig
  docs/more/              generator-internal design docs
docs/more/                runtime, build, and style reference docs
gd_interface/             GDExtension header and JSON inputs
godot-test/               committed minimal Godot 4.8 projects for test-godot-live
  runtime/                standalone game-process project
    project.godot         test project settings
    run_tests.gd          headless SceneTree runner; exit code is the result
    tests/                GDScript assertion suites
      test_case.gd        shared failures/check/suite-name base
      abstract.gd         abstract class: non-instantiable static surface
      callable.gd         closure/member callables and typed signal connect
      classdb.gd          registration, signals, constants
      collections.gd      typed container metadata, typing, and round-trips
      methods.gd          method metadata, both call paths, results, error reports
      ownership.gd        Owned deinit/take, storage-only destroyed id, and indexed property accessor paths
      properties.gd       property metadata and value round-trips
      signals.gd          signal emit delivery, including borrowed arguments
      virtuals.gd         MethodResult take/borrow tags through AudioEffect._instantiate
    test_extension.gdextension  checked-in descriptor; entry symbol test_extension_init
    lib/                  gitignored; receives the built test extension and PDB
  editor/                 standalone editor-mode project
    project.godot         test project settings
    test_extension.gdextension  checked-in descriptor; entry symbol test_extension_init
    README.md             editor-step note; assertions run from the Zig fixture
    lib/                  gitignored; receives the built test extension and PDB
```

`reflect` contains hand-written, query-only reflection helpers (`classNameOf` is
the final object-pointer name lookup used by the conversion layer's
engine-class-name query). `annotations` contains opt-in markers.
`registration` contains optional lifecycle, virtual dispatch,
property registration, and class-level ClassDB metadata. `conversion.zig` is the
declared-type layer behind every engine-facing surface: direct support and
metadata queries, the compile-time capability checks, the decode intents
(call-scoped `from_borrowed` view vs owned `from_engine` storage), copy vs
transfer encoding, the `.cleanup` release path, the converter bridge, and
borrowed-Variant helpers; its direct ptr path delegates to `ptrcall.zig`. It owns
the `Conversion` marker support policy; the marker itself is
`annotations/conversion.zig`, exported as `godot.annotations.Conversion`.
Property registration, virtual callbacks, signal registration/emit, method
validation/registration/adapters, the typed container wrappers, and callable
handler/method arguments and results use it. The facade exposes only its read-only queries
as `godot.conversion`; the checks, decode/encode entry points, release path, and
marker internals stay internal, and normal hand-written tests import the module
relatively. Call-argument policy is not here: the call adapters in `call.zig`
own the method/callable argument checks and diagnostics.
`collections.zig` is the typed container module: `Array(T)` and
`Dictionary(K, V)` each hold one engine handle, convert elements through the
internal conversion layer, and set the engine typing metadata once with
`setTypedAs` when the container is created. Each wrapper is also a declared
conversion type: a
`Conversion` marker maps it to the engine `builtins.Array`/`builtins.Dictionary`
on both the Variant and ptrcall paths, with a call-scoped `.from_borrowed` view
for arguments and owning `.from_engine`/`.cleanup`/`.take_to_engine` hooks for
storage and results. Its public `Element`/`Key`/`Value`
declarations are read by `annotations/property_hint.zig` to derive container
hints. Public surface: `init`/`deinit`/`fromEngine`/`toOwnedEngine`/`clone` plus the
per-kind accessors. `fromEngine` takes over an owned handle; the conversion
adapter's `from_engine` adopts the decoded engine container handle with no extra
reference, so a decoded wrapper owns one handle its consumer must release and
`cleanup` releases it; `take_to_engine` moves the handle out for a transferred
method result; the borrowed `to_engine` returns a view of the wrapper's handle,
the borrowed `from_borrowed` view aliases it for a call, and `toOwnedEngine` returns
another owned handle to the same container.
`callable.zig` is the internal custom-callable module: `fromClosure`/
`fromClosureWithObject` copy one context value into an explicit-allocator heap
box, and `fromMemberMethod`/`fromMemberMethodWithObject` box a
`MemberContext(TargetPtr)` over a borrowed target and invoke that target's method
as the engine call. All forms adapt the payload as the engine `CallableCustom`
callbacks. The engine-facing result follows the shared
`annotations/method_result.zig` policy, handler/method arguments use the call
adapters' call-argument checks (the shared rule with the callable diagnostic),
and object targets are runtime, borrowed engine pointers that only set the
engine's `object_id` (`get_object`/connections). Member option hooks are typed
against the boxed `MemberContext`, whose `.instance` field is the borrowed
target. The member constructors take normal positional parameters
(`allocator`, `target`, comptime `method`, and the object form's positional
`object`) plus exactly the `fromClosure` options; object binding is the separate
`fromMemberMethodWithObject` form, not an options field. Validity is separate
and opt-in through `.is_valid`: `.object_scoped`
for a bound object (object forms only; a `null` target is
`error.ObjectRequired`), or a `fn (*const Ctx) bool` hook (no automatic object
check), with no hook leaving `is_valid_func` null. `.cleanup`, custom
`.hash`/`.equal` identity, and a debug `.name` are opt-in; no automatic context
cleanup and no `.less` option. The module is not facade-exported; the generated
`godot.builtins.Callable` re-exports the four constructors and `MemberContext` as
thin aliases through `generator/codegen/custom/builtins/callable.zig`
(alias-only, deliberate generated-builtins <-> policy file-level cycle). The
closure and member paths share one box/creation path and one
receiver-parameterized `call_func`; option/result metadata and the function-shape
check are shared, while public names, diagnostics, and ABI are unchanged. Signal
connect is the shared hand-written core in `signal.zig`: the typed forms use
these constructors and every form returns the erased `Connection` handle (one
non-generic `plain`/`reference` union with private metadata and a `released`
gate on `reference`; public `disconnect`/`deinit`/`detach`/`callable`/
`signalName`/`ownerId`/`isConnected`), with the connect flag policy and the one
`Signal(signal_name, signal_args)` descriptor that both `annotations.Signal`
and codegen-generated engine-class descriptors instantiate. The same module owns
the instance-bound handle: `signal(owner, .Sig)` returns `SignalInstance(T, sig)`,
the descriptor's emit and connect forms with the owner bound. It is facade-exported
as `godot.signal`, and generated class files expose it as a `signal` method that
calls `signal_mod.signal(self, .Sig)`.
`annotations/signal.zig` re-exports the descriptor and `Connection` and keeps
discovery (`findSignals`). Generated engine signals are not registered by
discovery (it only scans extension classes); Godot registers and emits its own.
Canonical: [docs/more/signals.md#connect](docs/more/signals.md#connect) and
[docs/more/signals.md#connection](docs/more/signals.md#connection).
`ownership.zig` is the engine-object ownership module: the
`godot.ownership.Ref(T)` shared reference-counted handle (`empty`, `init` retains,
`clone` takes another reference, `take` moves the reference out, `get` borrows,
`isNull`, `deinit` releases) and the `godot.ownership.Owned(T)` exclusive manual
handle for non-`RefCounted` objects (`empty`, `get`, `take`, `isNull`, `deinit`
destroys through `Object.destroy`), plus the low-level
`retainRefCounted`/`releaseRefCounted`/`retainObjectReference` primitives.
`retainObjectReference` takes `*classes.core.RefCounted`; non-`RefCounted`
pointers are rejected there rather than risking a refcount on an untracked
object. `Ref` is a declared conversion type whose marker declares
`cleanup` and no `from_borrowed`; `Owned` is not a conversion type, and is only
for unparented objects that nothing else owns. `Class.construct()`/`constructLegacy()`
return the typed handle; raw object pointers are borrowed. The module imports
`reflect` and codegen `classes`, plus `annotations/conversion.zig` only for the
`Ref` conversion marker; it has no `dispatcher.zig` or `registration` dependency.
The contract is in [docs/more/ownership.md](docs/more/ownership.md).
`construct.zig` is the typed construction entry point shared by generated
classes and extension classes: `construct(T)` builds through
`classdb_construct_object3`, sends `NOTIFICATION_POSTINITIALIZE` once, and
returns the typed handle (`Ref` for `RefCounted`, `Owned` otherwise);
`constructRaw` leaves the post-initialize step to the caller; and `Construct(T)`
is the zero-argument function form used as the class-level
`pub const construct` alias by generated classes and `godot.annotations.Construct`.
The facade exports `godot.construct`; `constructRaw` stays internal. It imports
codegen `builtins`/`classes`, `ownership.zig`, `reflect`, and `dispatcher.zig`.
The underlying Variant declared-type operations
stay on `Variant`: `initDeclared`/`asDeclared` for values and `typeFor` for the
Variant type. The borrowed form is `Variant.borrow`/`canBorrow`, returning a non-owning
`Variant.Borrowed` view (`inner`, `get`, `getPtrConst`; never deinit or store);
the internal conversion layer composes the declared-type operations for
engine-facing surfaces and writes its raw call-scoped Variant with
`Variant.borrow(...).get()`. The raw bindings have a separate
`bindings.builtins.Variant.borrow(dispatcher, T, value)` helper that returns a
raw binding Variant. Direct ptrcall object-slot rules live in `ptrcall.zig`,
not in `abi.zig`.
`initFieldsDefault` belongs to `reflect/defaults.zig`; annotation field setup
belongs to `annotations.initAnnotFieldsDefault`, which only resets wrapper
defaults and leaves `OnReady` values unresolved. Property `.init` values are
creation-time initializers run by `annotations.initPropertyFields` after the
instance is attached.

`annotations` is a facade; its flat exports are the declaration and lifecycle
API. The `property` and `constants` submodules hold the implementation and
introspection behind them: `godot.annotations.property` exposes
`descriptors`, `layout`, `PropertyDescriptor`, `PropertyValueType`,
getter/setter/deinit introspection (a custom `.deinit` hook is
`fn (*Owner, *T) void`, and `deinitFn` resolves it), the explicit ownership
helpers (`requiresExplicitOwnership`, `setBestEffort`, `deinitBestEffort`), field
discovery, the revert helpers (`RevertMode`, `RevertField`, `findRevertFields`,
`hasCustomRevert`, `revertFn`, `revertValue`), and cleanup
internals; `godot.annotations.constants` exposes the
`Constants` internals and type-hint helpers (`typeHint`, `findEnumName`) that
derive inspector hints from a Zig value type, with same-class `Constants`
labels applied to the hint string. The
flat exports
(`Property`, `PropertyGroups`, `Constants`, `ConstantEntry`, `findConstants`,
`Signal`, `findSignals`, `Method`, `Methods`, `findMethods`,
`initPropertyFields`, `deinitPropertyFields`, ...) remain the declaration and
lifecycle API that user classes and registration call. `marker`
(`marker.Kind`, `kindOf`, `is`) is also exported for marker-identity checks.
Every annotation family declares `pub const marker = marker.Kind.<family>`: the
field wrappers `Base`/`OnReady`/`Property`, the declaration/type markers
`InitCallback`/`DeinitCallback`/`NotificationCallback`/`Signal`/`Method`/
`Methods`/`Constants`/`PropertyGroups`/`Override`/`Conversion`, and the
`MethodResult` value wrapper (`method_result` kind, used by method, virtual, and
callable validation rather than discovery). Discovery checks the kind and the family's
structural
shape. `Init` is not a marker; Base
discovery stays structural in `reflect/base.zig` so it can run without
annotations.

## Bootstrap

The example entry point is [example/entrypoint.zig](example/entrypoint.zig). It exports
`zigodot_init`, checks the Godot version, calls `godot.init`, registers the
generated runtime namespace (`example_runtime`), registers the example
editor-only helper classes (`addEditorClasses`: `TestEditorOnly`,
`TestEditorDock`, `TestInspectorPlugin`) and editor plugin
(`addEditorPluginClasses`: `TestEditorPlugin`, all read from `example_editor`)
in separate groups at the `.editor` level, and returns the engine
initialization callbacks.
The exported symbol must match the descriptor's `entry_symbol`, which
`build/godot.zig`'s `addBundle` renders into the installed `.gdextension`.

`godot.init` is the process bootstrap: it initializes the default dispatcher
(`dispatcher.initializeDefault`), creates the process-wide `Registry` arena
(`lifecycle.initializeRegistry`), sets the minimum initialization level from the
build option, and installs the lifecycle initialize/deinitialize callbacks.
`godot.registry()` is valid only after `godot.init`.

## Generated class namespaces

An advanced pattern-scanning example runs two scans that write the modules this
checkout's `example/entrypoint.zig` imports: one collects runtime classes while
excluding editor/plugin naming, and a second selects editor helpers and plugins
by file-name pattern from the flat `example/`.

- Runtime scan: `example/runtime.gen.zig`, for package example extension
  runtime classes, ignoring `*Editor*.zig` and `*Plugin.zig`.
- Editor scan: `example/editor.gen.zig`, for package example editor-only
  helper classes and editor plugins, matching `*Editor*.zig` and
  `*Plugin*.zig`.

`example/entrypoint.zig` registers the runtime-class module through `addClasses`, the
editor helpers through `addEditorClasses`, and the editor plugin through
`addEditorPluginClasses`. Both modules are gitignored build artifacts. Patterns,
ignores, naming, and group registration are in
[docs/more/README.md](docs/more/README.md#class-file-scanning) and
[docs/more/registration.md](docs/more/registration.md#scanned-class-groups).
Generated projects instead omit the package example and use the template's own
generic runtime scan writing `src/runtime_classes.gen.zig` (default level only).

## Public surface

```zig
const godot = @import("godot");

godot.dispatch(.get_godot_version2, .{&version});
godot.engine_allocator
godot.registry()
godot.construct(T)                // typed Ref/Owned construction, post-initialize sent
godot.signal(owner, .SignalName)  // instance-bound handle; emit/connect omit the owner

godot.dispatcher.default()        // process-wide dispatcher behind godot.dispatch
godot.log.richLogFn               // std_options.logFn
godot.log.print/printRich/printErr/printVerbose  // formatted engine-console lines
godot.variant_args.toVariantBorrowed(value)      // borrowed Variant view for utility.general.print*

godot.bindings                    // generated bindings module
godot.naming

godot.classes.core.Node
godot.classes.core.Node.attachInstance(T, instance) // per engine class
godot.classes.core.Node.detachInstance(T)
godot.classes.core.Node.asInstance(T)
godot.classes.core.Node.typeToken(T)
godot.builtins.Variant
godot.utility.general

godot.reflect.isExtensionClass(T)
godot.reflect.objectTarget(T)
godot.reflect.classNameOf(T)
godot.reflect.isNodeClass(T)
godot.reflect.isResourceClass(T)
godot.reflect.EngineBaseType(T)
godot.reflect.initFieldsDefault(T, child)

godot.abi.readArgument(T, ptr)
godot.abi.writeReturn(T, ptr, value)

// Read-only declared-type queries (comptime); conversion operations stay internal.
godot.conversion.Path
godot.conversion.Support
godot.conversion.support(T)
godot.conversion.engineType(T)
godot.conversion.variantType(T)
godot.conversion.engineClassName(T)
godot.conversion.canBorrowVariant(T)
godot.conversion.requiresOwnership(T)
godot.conversion.canReleaseValue(T)
godot.conversion.supportsCallScoped(T)
// No decode/encode/check/release conversion API; ptrcall object-slot rules stay
// internal. Normal tests import conversion.zig/ptrcall.zig relatively inside
// the hand-written test module; the live fixture uses the public facade.

godot.collections.Array(T)
godot.collections.Array(T).Element
godot.collections.Dictionary(K, V)
godot.collections.Dictionary(K, V).Key
godot.collections.Dictionary(K, V).Value

// Generated Callable constructors; the implementation is internal callable.zig.
godot.builtins.Callable.fromClosure(allocator, context, handler, .{ ... })
godot.builtins.Callable.fromClosureWithObject(allocator, context, handler, object, .{ ... })
godot.builtins.Callable.fromMemberMethod(allocator, target, method, .{ ... })
godot.builtins.Callable.fromMemberMethodWithObject(allocator, target, method, object, .{ ... })
godot.builtins.Callable.MemberContext(*T)
// options: .result, .cleanup, .hash, .equal, .name, .is_valid;
// result follows MethodResult.

godot.ownership.Ref(T)
godot.ownership.Ref(T).init(borrowed)
godot.ownership.Ref(T).clone()
godot.ownership.Ref(T).take()
godot.ownership.Ref(T).deinit()
godot.ownership.Ref(T).get()
godot.ownership.Ref(T).empty
godot.ownership.Ref(T).isNull()
godot.ownership.Owned(T)
godot.ownership.Owned(T).take()
godot.ownership.Owned(T).deinit()
godot.ownership.Owned(T).get()
godot.ownership.Owned(T).empty
godot.ownership.Owned(T).isNull()

godot.classes.core.Resource.construct()  // Ref(Class) for RefCounted classes
godot.classes.core.Node.construct()      // Owned(Class) otherwise

godot.ownership.retainRefCounted(T, value)
godot.ownership.releaseRefCounted(T, value)
godot.ownership.retainObjectReference(ref_counted) // takes *classes.core.RefCounted
godot.builtins.isManaged(T)

// Generated container methods (call them on an Array/Dictionary value).
godot.builtins.Array.setTyped(T, script)
godot.builtins.Array.setTypedAs(variant_type, class_name, script)
godot.builtins.Dictionary.setTyped(K, V, key_script, value_script)
godot.builtins.Dictionary.setTypedAs(key_type, key_class_name, key_script, value_type, value_class_name, value_script)

godot.builtins.Variant.borrow(T, value)
godot.builtins.Variant.canBorrow(T)
godot.builtins.Variant.Borrowed.inner
godot.builtins.Variant.Borrowed.get()
godot.builtins.Variant.Borrowed.getPtrConst()
godot.builtins.Variant.init(T, value)
godot.builtins.Variant.as(T)
godot.builtins.Variant.objectInstance()
godot.builtins.Variant.isNullObject()
godot.builtins.Variant.typeFor(T)
godot.builtins.Variant.initDeclared(T, value)
godot.builtins.Variant.asDeclared(T)
godot.builtins.Variant.clone()

godot.annotations.Conversion(.{ .engine = ..., .to_engine = ..., .take_to_engine = ..., .from_engine = ..., .from_borrowed = ..., .cleanup = ... })
godot.annotations.marker.Kind
godot.annotations.marker.kindOf(T)
godot.annotations.marker.is(T, .property)
godot.annotations.OnReady(...)
godot.annotations.Property(T, .{ .usage = ..., .read_only = true, .index = 3, .type = .object })
godot.annotations.PropertyGroups(.{ ... })
godot.enums.PropertyUsageFlags.exported
godot.annotations.Init(T, func, args)
godot.annotations.Property(T, options).Init(func, args)
godot.annotations.initPropertyFields(T, Base, owner, base)
godot.annotations.property.descriptors(T)
godot.annotations.property.layout(T)
godot.annotations.property.PropertyDescriptor
godot.annotations.property.accessorName(accessor, field_name)
godot.annotations.property.getFieldValue(T, field_name, owner)
godot.annotations.property.setFieldValue(T, field_name, owner, value)
godot.annotations.property.findRevertFields(T)
godot.annotations.property.revertValue(T, field_name, owner)
godot.annotations.property.requiresExplicitOwnership(T)
godot.annotations.property.setBestEffort(T, &field, value)
godot.annotations.property.deinitBestEffort(T, &field)
godot.annotations.deinitPropertyFields(T, instance)
godot.annotations.Base(Extends)
godot.annotations.Construct(T)    // zero-arg fn form for a class-level `pub const construct`
godot.annotations.Override("_get_cursor_shape", fn)
godot.annotations.Signal("health_changed", .{ .{ "health", i32 }, .{ "duration", Duration } })
godot.annotations.Signal(...).emit(owner, values)
godot.annotations.Signal(...).ConnectOptions
godot.annotations.Signal(...).connect(owner, callable, connect_options)
godot.annotations.Signal(...).connectOwned(owner, callable, connect_options)
godot.annotations.Signal(...).connectClosure(owner, allocator, closure_options, connect_options)
godot.annotations.Signal(...).connectMemberFunction(owner, allocator, target, method, callable_options, connect_options)
godot.annotations.Signal(...).connectMemberFunctionWithObject(owner, allocator, target, method, object, callable_options, connect_options)
godot.annotations.Connection
godot.annotations.Connection.Plain
godot.annotations.Connection.Reference
godot.annotations.Connection.Reference.released
godot.annotations.Connection.signalName()
godot.annotations.Connection.ownerId()
godot.annotations.Connection.callable()
godot.annotations.Connection.isConnected()
godot.annotations.Connection.disconnect()
godot.annotations.Connection.detach()
godot.annotations.Connection.deinit()
godot.annotations.findSignals(T)
godot.annotations.Methods(.{ ... })
godot.annotations.Method(impl, options)
godot.annotations.MethodResult(T)
godot.annotations.findMethods(T)
godot.annotations.Constants(struct { ... }, .{ ... })
godot.annotations.findConstants(T)
godot.annotations.ConstantEntry
godot.annotations.constants.typeHint(T)

// Generated engine signals are the same Signal descriptor plus the shared instance-bound signal method.
godot.classes.core.Node.Renamed.connect(owner, callable, connect_options)
godot.classes.core.Node.Renamed.connectOwned(owner, callable, connect_options)
godot.classes.core.Node.Renamed.connectClosure(owner, allocator, closure_options, connect_options)
godot.classes.core.Node.Renamed.connectMemberFunction(owner, allocator, target, method, callable_options, connect_options)
godot.classes.core.Node.Renamed.connectMemberFunctionWithObject(owner, allocator, target, method, object, callable_options, connect_options)
godot.classes.core.Node.Renamed.emit(owner, values)
godot.classes.core.Node.Renamed.ConnectOptions
godot.classes.core.Node.signal(self, .Renamed)  // instance-bound handle

godot.registration.Registry
godot.Registry
godot.registration.ClassOptions
godot.registration.EditorClassOptions
godot.registration.ClassRegistration
godot.registration.CreateInstance
godot.registration.RecreateInstance
godot.registration.FreeInstance
godot.registration.virtuals
godot.registration.classdb
godot.registration.property
godot.registration.methods
godot.registration.Notification
godot.registration.notification
godot.registration.PostRegistrationCallback
```

## What Godot sees

A registered extension class receives:

- `create_instance_func`
- `recreate_instance_func`
- `free_instance_func`
- `notification_func`
- `get_virtual_func`
- `property_can_revert_func` / `property_get_revert_func` (only when a
  `Property` field declares `.revert`; inspector metadata, no reset)
- `ClassCreationInfo6` fields from `ClassOptions` (`is_virtual`, `is_exposed`,
  `is_runtime`, `icon_path`); editor-only groups use `EditorClassOptions`,
  which forces `is_runtime = false` and `is_abstract = false`
- no dynamic set/get/property-list property callbacks: `Property` fields
  register as static class-level metadata instead. Each field gets generated
  `get_<field>`/`set_<field>`
  accessor methods (visible, GDScript-callable class methods) before the static
  property entry (`..._property`, or `..._property_indexed` with `.index`);
  `annotations.PropertyGroups` sections register through the group/subgroup
  calls in `property.layout(T)` order. Property names and accessor names share
  the engine member namespace with methods/signals/constants; the class's own
  declarations are checked at compile time, inherited engine members only by the
  engine at registration. Hidden (usage 0) properties are still ClassDB members
  and appear in raw `Object.get_property_list()`; editor/serialization filter
  them. Property hints are type-derived (enum,
  bitfield, Node/Resource object pointer) or declared container metadata (a
  wrapper's `Element`/`Key`/`Value` declarations, or `Array` `.element` and
  `Dictionary` `.key`/`.value` options). An explicit option merges per side with
  the wrapper declarations; hints for converter element/side types resolve
  through their engine representation, so an enum/bitfield engine keeps the
  enum/flags hint string. A same-class `Constants` declaration adds the
  registered `class_name`, enum/bitfield usage bits, and its `.labels` text to
  the hint string.

An `is_abstract` class receives only the class flags: every instance callback
above stays null, `ClassCreationInfo6.is_abstract` is set, and ClassDB reports
the class as non-instantiable. Its post-registration callback registers only
static methods, signals, and integer constants.

Editor-only classes are registered only inside the editor and only at the
`.editor` initialization level, through two entry points: `addEditorClasses`
collects helpers in `Registry.editor_classes` (registered without a plugin
call) and `addEditorPluginClasses` collects plugins in
`Registry.editor_plugin_classes` (registered and added with
`editor_add_plugin`); ordinary classes stay in `classes`.
`godot.lifecycle.initialize` registers both lists only when the uncached
`Engine.is_editor_hint` check says the process is an editor, because a
tools-enabled binary raises the `.editor` level even in a game run.
`godot.lifecycle.deinitialize` dispatches `editor_remove_plugin` before unregistering each
plugin class, then unregisters the helper classes. The example plugin
(`TestEditorPlugin`) installs the `TestEditorDock` `Control` and the
`TestInspectorPlugin` `EditorInspectorPlugin` helper in `_enter_tree` and
removes and releases both in `_exit_tree`; the live editor fixture repeats the
same construct/install/remove/release pair.

Property metadata/list registration, set/get value conversion, signal argument
metadata and
encoding, and virtual argument/return slots go through the internal conversion
layer (direct ptrcall slots through `ptrcall.zig`, canonical layout through
`abi.zig`). The engine owns the static property entries; the registration call
only builds `PropertyInfo` payloads as stack temporaries. Container hints use
the engine container type-string format
(`<Variant type>/<hint>:<text>` per side, `;` between dictionary sides) and are
metadata only: the stored container keeps its own engine typing. The wrapper
declarations supply the same element/side types the explicit options take.
Contracts: [properties.md](docs/more/properties.md#property-groups),
[properties.md](docs/more/properties.md#property-hints), and
[collections.md](docs/more/collections.md#typing); signal metadata in
[signals.md](docs/more/signals.md#registration).

After the class itself, `Registry`'s per-class `post_registration_callback`
registers the class's integer constants (`Constants` markers), `Signal`
declarations, `Method`/`Methods` entries, generated property accessors, and
static property/group entries; it is null when the class declares none. That
callback is invoked by `godot.lifecycle.initialize`, never passed to the engine.
The order is fixed: constants, signals, methods, property accessors, groups and
properties ([docs/more/classdb.md](docs/more/classdb.md#registration-pipeline)). Signal
and method
argument names stay engine names, while each argument's `PropertyInfo` type and
class name come from the internal conversion layer (`Variant` registers as
untyped `.nil`; a `Variant` method argument/result also sets
`PROPERTY_USAGE_NIL_IS_VARIANT`). A method registers one
`GDExtensionClassMethodInfo` with both `call_func` and `ptrcall_func` and return
metadata from its resolved `Return` type; `validated_call_func` stays null
because a validated call falls back to ptrcall.
Property revert callbacks are the exception to that post-registration split:
they are instance callbacks in the class creation info, installed only when the
class declares a `.revert` field
([docs/more/properties.md](docs/more/properties.md#revert-values)).

Extension instance creation builds the base with `Base.construct()`, which
returns the base's typed handle (`Ref(Base)` for a `RefCounted` base,
`Owned(Base)` otherwise) from `classdb_construct_object3` (no implicit
post-initialize; RefCounted refcount 1). It sets field and annotation defaults
and the `Base` marker, attaches the Zig instance, runs `Property` `.init`
initializers and `InitCallback`, then sends `NOTIFICATION_POSTINITIALIZE` once
when the engine requests it. Creating a base and the engine's create-instance
contract agree on the RefCounted refcount, so the factory hands the base to the
engine with `.take()` on success and releases it with `.deinit()` on failure.
On an `InitCallback` error, creation and recreation detach and destroy the Zig
instance (creation also releases the base); the framework does not run
`deinitPropertyFields` and `DeinitCallback` does not run, because fields without
a default or `.init` may be undefined. It runs a partial best-effort cleanup of
fields with a custom `.init` initializer and `.deinit = .best_effort`; custom
hooks, fields without a custom initializer, and values owned by init code are
left alone. `InitCallback` owns its failure cleanup; `.init` values on a
custom-hook field remain a known leak, revisited only with initialized-field
tracking. After creation the engine owns the base and `free_instance` is its
destructor hook. Hot reload is supported for every class registered through
`Registry` via `recreate_instance_func`; it requires `reloadable = true` in the
descriptor (`addBundle`'s default) and is editor-only. See
[docs/more/registration.md](docs/more/registration.md#hot-reload).

`Property` options also include read-only dispatch (`.read_only`), explicit
ownership modes (`.set` and `.deinit` accept `.best_effort` or a function; a
custom `.deinit` is `fn (*Owner, *T) void`), eager creation-time values
(`.init`, assigned after the instance is attached and before `InitCallback`),
and the fixed engine index (`.index`, registering an indexed property whose
accessors take the index first). `.set`/`.deinit` choose the value lifetime
policy, while `.init` is not
`OnReady`-coupled and does not change that policy. Each field's mode-dependent
`Property.deinit` method is the per-field cleanup route (custom: owner argument,
`.best_effort`: no arguments, `.none`: no-op call); `deinitPropertyFields` is the
all-fields walk.

Virtual overrides, instance construction, recreation and freeing,
notifications, static property registration (generated accessors, groups, and
static property entries, with type-derived hints), signals, and integer
constants are wired
automatically from the markers. Signal emit borrows a call-scoped Variant view
for inline/plain values, managed inline builtins, `Variant`, and object pointers
(`RefCounted` included; the caller keeps its own reference alive through the
synchronous dispatch), and builds owning Variants (deinitialized after dispatch)
only for engine-owned storage: heap-backed builtins, packed arrays, and
managed-engine converters. The declared Zig values keep their own ownership.
Zig methods are registered as class-level metadata and callable from GDScript
through both call paths; their arguments are call-scoped borrowed (a converter
needs `.from_borrowed` or must be a value converter; owning converters without a
view are rejected), and their results declare ownership explicitly with
the canonical policy in
[docs/more/classdb.md#result-ownership](docs/more/classdb.md#result-ownership). Virtual
overrides may state the same take/borrow choice with `MethodResult(T)`
([docs/more/virtuals.md#result-ownership](docs/more/virtuals.md#result-ownership)).
`is_abstract` is implemented as the no-instance class mode: the class installs
no instance callbacks, ClassDB reports it non-instantiable, and only static
methods, signals, and integer constants are registered (instance annotations and
non-static methods are compile errors). Class modes are in
[docs/more/classdb.md](docs/more/classdb.md). Property lifetime is
explicit per field:
`.set` and `.deinit` accept `.best_effort` or a function; a custom `.deinit`
hook is `fn (*Owner, *T) void`, and non-trivial value types
must declare `.deinit` and (unless read-only) `.set`. `RefCounted` storage uses
`godot.ownership.Ref(T)` (a raw pointer is rejected; `Owned` is not property
storage), and `.best_effort` releases through the conversion marker's
`.cleanup` hook (never a `deinit`-name guess). Free-time cleanup is
opt-in through `ClassOptions.auto_property_cleanup` or a manual
`annotations.deinitPropertyFields` call; a custom hook receives the owner and
`&field.value`. Rules:
[docs/more/properties.md](docs/more/properties.md#ownership-modes).

## Boundaries

- Bindgen owns `src/bindings` but never generates or overwrites the
  hand-written `bindings.zig`, `lazy.zig`, or `tests.zig` in that root. Codegen
  writes only its generated subtrees under `src`; it never writes
  `godot.zig`, `dispatcher.zig`, `lifecycle.zig`, or other hand-written files.
- The build helpers are host-side project code: `build/godot.zig` owns the
  reusable `addBundle` (dynamic library install plus descriptor rendering and
  installation from `build/templates/.gdextension`) and `addRun` helpers, and
  the root and template `build.zig`s are their consumers. `addBundle` installs
  the descriptor as `<descriptor_name>.gdextension` (`descriptor_name` defaults
  to the library name); `descriptor_dir = null` installs no descriptor, and
  `dest_dir = .disabled` installs neither library nor descriptor. The library
  defaults to `bin/` on Windows (with its PDB) or `lib/` otherwise, including
  macOS, Linux, and wasm32. `BundleOptions.dest_dir` and `descriptor_dir` are
  the programmatic install overrides, and `descriptor_name` sets the descriptor
  file stem; the prefix itself is Zig's standard `--prefix`. There is no
  `-Dinstall_dir` option. The template
  generator (`build/template.zig` plus `build/tools/template_gen.zig`) writes
  root project files only, never a `.gdextension`; the descriptor is build
  output.
- Package consumers resolve the `godot` and `godot-bindings` modules plus the
  published `zlob` module through the dependency handle.
  `class_files.scanAndGenerate` and `template.gen` take an optional
  `.dependency` for cross-package calls (null resolves in the calling root
  build, this checkout or a copy, and panics from another package);
  `template.gen` also resolves `casez` from the calling build.
- Generated bindings do not depend on annotations or registration.
- Engine entry points resolve lazily through the hand-written
  `src/bindings/lazy.zig`: atomic acquire/release caches for class method
  binds, builtin methods/constructors/destructors/operators, utility functions,
  and singletons. Generated binding files import the helper relatively and
  declare no mutable entry-point caches; duplicate first-use lookups are allowed.
  `lazy` is internal (not re-exported by `bindings.zig` or the facade), the
  generated `bindings/singletons.zig` aliases `lazy.Singleton`, and the
  high-level `godot.singletons.*` accessors delegate to the same cache instead of
  keeping a second global.
- Generated dispatch code imports `dispatcher.zig` and `reflect/reflect.zig`,
  never the `godot.zig` facade; generated class files also import the
  hand-written `ownership.zig` for typed
  constructors and `Ref`-typed engine results, `construct.zig` for the shared
  class-level `construct` alias, `enums.zig` for engine enum types, and
  `signal.zig` for the shared `Signal` descriptors and the instance-bound
  `signal` method the generated classes expose as `signal_mod.signal(self, .Sig)`
  (the generated descriptors carry only the engine name and resolved argument
  declarations; marker identity and typed emit come from the core). Generated
  vararg wrappers import the hand-written `variant_args.zig`, encode supported
  Zig values through `variant_args.varArgs`, bridge each encoded entry to
  `bindings.builtins.Variant`, and release owned copies after the synchronous
  binding call. The generated `Callable` builtin additionally imports the internal
  hand-written `callable.zig` for its five alias-only
  declarations; this is the one generated-builtin policy edge and a deliberate
  file-level cycle (generated builtins -> `callable.zig` -> builtins aggregate ->
  generated builtins). Generated output carries aliases and descriptor data
  only, never policy.
- Codegen does not generate `godot.zig`, `dispatcher.zig`, `lifecycle.zig`, or
  any other hand-written file.
- Hand-written unit tests live under `src/tests/`;
  `src/tests.zig` is the root that `zig build test-godot` builds and runs,
  importing `tests/all.zig`. Normal tests are compiled in the hand-written test
  module and use relative imports for both the facade and implementation
  modules; they do not import the `godot` module. `src/tests/live/` is a separate
  dynamic-library source tree for `test-godot-live`, uses the public `godot`
  module, and is not imported by the test root.
- The bindings module is a separate Zig module, so its hand-written tests have
  their own root at `src/bindings/tests.zig` (imported by the `test` hook
  in `src/bindings/bindings.zig`) and their own step,
  `zig build test-bindings`. `lazy.zig` stays implementation-only; its
  fake-dispatcher tests live in `tests.zig`.
- `zig build test` depends on `test-godot` and `test-bindings`; the project owns
  its test dependencies. `build/tests.zig` builds the test actions (`godotTests`,
  `bindingsTests`, `compileErrorProbes`, `liveTests`); `build.zig` owns the step
  names, descriptions, and dependencies, and never attaches the probe/live steps
  to `test`.
  `test-compile-errors` discovers probe roots by their first-line
  `// @expect ...` directive and compiles one per pinned diagnostic under
  `src/tests/compile_errors/` with `expect_errors`, so a removed or
  reworded diagnostic fails that step. Probes are excluded from the test root and
  never run. The `test-godot-live*` steps are opt-in,
  host-only (the target must match the build host), and use `-Dgodot_bin` when
  supplied (otherwise `addRun` searches PATH). `addRun` returns `RunOrFail`
  (`step()`/`runStep()`) and marks every Godot run `has_side_effects`, so a
  cached build still executes the live run. They build the live tree, install
  the built library only into each project's gitignored `lib/` directory, seed
  each ignored `godot-test/runtime/.godot/extension_list.cfg` and
  `godot-test/editor/.godot/extension_list.cfg`, and run each committed project
  headlessly: `test-godot-live-runtime` runs
  `godot --headless --path godot-test/runtime --script res://run_tests.gd`
  (game process) and `test-godot-live-editor` runs
  `godot --headless --editor --path godot-test/editor --quit-after 60` and
  requires the `EDITOR TESTS PASSED` stderr marker. The projects are independent
  (separate `project.godot` and `.godot/` caches, each run depending only on its
  own install), so `test-godot-live` attaches both runs directly and does not
  serialize them; the direct editor step is independent as well. The Godot
  process exit code is the step result. The game-process suites cover headless
  ClassDB registration metadata, both method call paths and result modes, virtual
  `_instantiate`, signal delivery, the abstract class, callables and the typed
  `Signal.connect` forms (including the persist, one-shot, and owned-release
  paths), generated engine-signal typed connect/emit, property/container
  round-trips, and the `Owned` paths, and assert the editor-only fixture classes
  are absent. The editor run covers the editor-only lifecycle (helper
  registration without a plugin add; plugin register, `editor_add_plugin`,
  entering the tree, constructing and installing the dock `Control` and the
  inspector plugin with the dock parented into the editor, removing and
  releasing both, then `editor_remove_plugin` before unregister). Canonical
  inventory:
  [docs/more/build.md#live-godot-tests](docs/more/build.md#live-godot-tests). They do not
  cover inspector property rendering, hot reload, or editor UI behavior.
- Annotations are optional. Missing annotations do not prevent registration.
- Every annotation family uses the same `marker.Kind` identity: field wrappers
  (Base/OnReady/Property), declaration or type markers (InitCallback,
  DeinitCallback, NotificationCallback, Signal, Method, Methods, Constants,
  PropertyGroups, Override, Conversion), and the `MethodResult` value wrapper
  (`method_result`, used by method, virtual, and callable validation). Discovery
  checks the kind and still
  applies the family's structural shape validation; the kind is identity, not
  payload validation.
  `Init` is not a marker, and Base discovery stays structural in
  `reflect/base.zig` so `Variant` and registration can run without annotations.
- `ownership.zig` defines the `Ref` shared handle (declared conversion type with
  a `.cleanup` release hook and no call-scoped view) and
  the `Owned` exclusive handle for unparented, non-`RefCounted` objects, plus the
  low-level retain/release primitives. Typed construct results, `Property`
  `.set`/`.deinit` modes, and generated engine-method returns use the handles
  instead of carrying their own reference-count policy. It imports `reflect` and
  codegen `classes`, plus `annotations/conversion.zig` only for the `Ref`
  conversion marker (a deliberate one-way dependency); no `dispatcher.zig` or
  `registration` import. The codegen <-> ownership cycle is intentional; see
  [docs/more/architecture.md](docs/more/architecture.md#dependency-direction).
- `conversion.zig` is the conversion layer for properties, signals, virtuals,
  methods, callable handlers/member methods, and typed container element conversion:
  declared-type support, engine/Variant type and class name, the capability hooks
  (`.to_engine`, `.take_to_engine`, `.from_engine`, `.from_borrowed`,
  `.cleanup`), the decode intents (call-scoped view vs owned storage), copy vs
  transfer encoding, and the release path live there, not in each surface. Its
  direct ptrcall path delegates to `ptrcall.zig`, which owns the `RefCounted`
  reference-slot and extension base/instance rules; `abi.zig` stays a
  dependency-free leaf for canonical scalar/builtin slot layout only. The facade
  exposes only `conversion.zig`'s read-only queries as `godot.conversion`; the
  operations and `ptrcall.zig` stay internal. Call-argument policy and its
  method/callable diagnostics live in the call adapters (`call.zig`), which ask
  conversion for `supportsCallScoped` and the decode. The type-attached
  `Conversion` marker extends support for a custom type; the declaration name is
  free. Converters have no chains, and a marker on an already directly supported
  type is ignored.
- Typed container handles are declared conversion types:
  `godot.collections.Array(T)`/`Dictionary(K, V)` hold one engine handle each,
  convert elements through the internal conversion layer, and carry a
  `Conversion` marker whose engine type is the container builtin, with a
  call-scoped `.from_borrowed` view for arguments and owning
  `.from_engine`/`.cleanup`/`.take_to_engine` hooks for storage and results.
  Properties
  store the wrapper itself and derive container hints from its
  `Element`/`Key`/`Value` declarations (`builtins.Array`/`Dictionary` storage
  instead uses `.element`/`.key`/`.value` options). Engine typing is set once on
  an empty, unshared container (`Array.setTyped`/`Array.setTypedAs`,
  `Dictionary.setTyped`/`Dictionary.setTypedAs`) and cannot change afterwards. A decoded
  wrapper owns one reference and the consumer must release it; a method argument
  is the call-scoped view and must not be stored or deinitialized.
  [docs/more/collections.md](docs/more/collections.md) owns the contract.
- Annotation implementation and introspection helpers live in the
  `annotations/property.zig` and `annotations/constants.zig` submodules; the flat
  `annotations` exports stay the declaration and lifecycle API user classes call.
- `Registry` is optional; its creation, recreation, free, notification, virtual,
  and property-revert builders are usable directly.
- No forced pooling or creation strategy. `ClassRegistration.instance_allocator` and
  `gpa` are inputs, not policy.
- No per-virtual user wrappers. User classes declare normal Zig methods matching
  the generated virtual signature.
- Virtual signatures stay engine-defined and owning wrappers cannot change them:
  parameters use the exact generated types, object pointers are raw borrowed, and
  builtins/`Variant` are borrowed by-value aliases. A plain return is encoded into
  the slot: a `RefCounted` object return is raw borrowed and the engine slot takes
  its own reference, while a managed/packed/`Variant` return moves into the slot.
  A fresh constructed object cannot be returned raw: `construct()` owns the
  creation reference and the slot adds another, so it leaks one reference. Hand a
  fresh object over with `MethodResult(Ref(T))` `.take`; a `.borrow` result must
  stay alive in the implementation (a temporary `.borrow` value leaks).
  [docs/more/virtuals.md#result-ownership](docs/more/virtuals.md#result-ownership).
- `is_virtual` is a tooling flag (editor/creation dialogs) with no callback
  behavior; `is_abstract` is the no-instance class mode, with no instance
  callbacks and a static-only surface. Both are implemented.
  [docs/more/classdb.md](docs/more/classdb.md#d6-is_virtual-is-a-tooling-flag-only-is_abstract-removes-instances)
  owns the distinction and the ordering.
- Editor-only classes are implemented with two registry lists and two entry
  points: `addEditorClasses`/`EditorClassOptions` records helpers in
  `Registry.editor_classes` (no plugin dispatch) and `addEditorPluginClasses`
  records plugins in `Registry.editor_plugin_classes` (registered and added
  with `editor_add_plugin`). Both force `is_runtime = false`/
  `is_abstract = false`, require the `.editor` level, and reject other levels
  with `InvalidEditorClassRegistrationLevel`/
  `InvalidEditorPluginRegistrationLevel`; the plugin form also requires
  `is_exposed = true` and an `EditorPlugin` parent. `lifecycle.zig`
  registers/unregisters them only in the editor, dispatches
  `editor_remove_plugin` before unregistering a plugin, and removes handled
  entries while deinitializing. The uncached `Engine.is_editor_hint` check keeps
  both lists untouched in a game run even when a tools-enabled binary raised the
  `.editor` level.
  [docs/more/classdb.md](docs/more/classdb.md#d8-editor-only-classes-use-two-editor-only-registry-lists)
  owns the contract.
- Callables are implemented: the generated
  `godot.builtins.Callable.fromClosure`/`fromClosureWithObject` (thin aliases of
  the internal hand-written `callable.zig`) copy one context value into an
  explicit-allocator heap box, and
  `fromMemberMethod`/`fromMemberMethodWithObject` box a `MemberContext` over a
  borrowed target and invoke that target's method. All forms validate the
  handler/method call-scoped borrowed arguments and shared-policy result;
  callables support borrowed object targets and opt-in `.cleanup`; validity is
  opt-in through `.is_valid` (object-scoped liveness for a bound object returned
  by the object forms, or a custom `fn (*const Ctx) bool` hook), and all forms
  support custom identity and a debug name. Member option hooks are typed against
  the boxed `MemberContext`; the member constructors take the allocator and the
  remaining arguments positionally, and their options are exactly the
  `fromClosure` options (object binding is the separate
  `fromMemberMethodWithObject` positional `object`). The live `LiveCallable`
  suite exercises the heap
  engine shims, including member callables, object binding, and custom validity.
  The closure and member construction paths share one box/creation path, one
  receiver-parameterized call adapter, and shared option/result metadata and
  function-shape checks; public names and diagnostics are unchanged.
  Typed signal connect is implemented in the shared `signal.zig` core for
  hand-written `Signal` markers and generated engine-class signals: the opaque
  borrowed `connect` and owning `connectOwned` forms, the compile-checked
  `connectClosure`/`connectMemberFunction`/`connectMemberFunctionWithObject`
  forms (allocator positional, link [docs/more/signals.md#connect](docs/more/signals.md#connect)
  for the closure options struct and member object path), and the erased
  `Connection` handle. Connect and emit use the generated static `StringName` cache, and the
  shared `openConnection` owns the `persist` hint warning policy. Codegen emits
  the same unified `Signal` descriptors (`signal_mod.Signal`) plus the shared
  instance-bound `signal` method, and imports the hand-written core, so
  generated descriptors carry marker identity and typed emit while generated
  output stays policy-free and discovery does not register them.
  Canonical: [docs/more/signals.md#connect](docs/more/signals.md#connect),
  [docs/more/signals.md#connection](docs/more/signals.md#connection). Methods are
  implemented end to end:
  declarations, discovery, signature
  validation, explicit result ownership, ClassDB registration, and both call
  adapters, with the live methods suite as engine coverage. Method arguments are
  call-scoped borrowed: direct types are accepted, a converter needs
  `.from_borrowed` (a view, e.g. a typed container argument) or must be a value
  converter, and owning converters without a view (such as `Ref(T)`) are
  compile errors. The adapters release nothing they decode; results follow the
  canonical policy in [docs/more/classdb.md#result-ownership](docs/more/classdb.md#result-ownership).
  Virtual overrides use engine-defined signatures: a plain value return is the
  implicit transfer, a plain raw object return is borrowed only (the slot takes
  its own reference), and a fresh object transfers with `MethodResult(Ref(T))`
  `.take`; a non-void result may be `MethodResult(T)` when the wrapper's engine
  type matches the generated return and supports ptrcall
  ([docs/more/virtuals.md#result-ownership](docs/more/virtuals.md#result-ownership));
  virtual parameters stay exact engine types, so a converter appears only as a
  matching `MethodResult` return payload.
- Each class-file scan writes only its configured `*.gen.zig` module and never
  edits files by hand. The default template has one generic runtime scan
  writing `src/runtime_classes.gen.zig` (empty until the project adds classes);
  this repository checkout's two package example scans are an advanced
  pattern-scanning example: one collects runtime classes while excluding
  editor/plugin naming, and one selects editor helpers and plugins by file-name
  pattern, writing `example/runtime.gen.zig` and
  `example/editor.gen.zig`. `zig build gen` (or `zig build scan`) generates
  the configured modules.
- Template generation is implemented by `zig build template`: it copies
  `build/`, `gd_interface/`, `generator/`, and the core tree (`src/` in a
  new-layout checkout lands at `src/godot/` in the generated project; a legacy
  `src/godot/` checkout is copied as-is); the package example `example/` is
  never copied. It then writes the root project files, including the selected
  template's own `src/entrypoint.zig` and `.gitignore` (`-Dlevel=minimal` omits
  the generated project's `src/godot/tests/` and `src/godot/tests.zig`), with a
  fresh name, fingerprint, and entry symbol. It writes no `.gdextension`: the copy's
  `build.zig` calls
  `addBundle` to render the descriptor and attaches the returned step to the
  install step, and the bundle root is chosen with Zig's `--prefix`. The
  contract is
  [docs/more/build.md](docs/more/build.md#project-generation); do not treat example
  wiring as durable API.

## Start here

1. [docs/more/build.md](docs/more/build.md) - build steps, options, the split live Godot tests,
   generated output, and the `zig build template` step.
2. [docs/more/bindings-only.md](docs/more/bindings-only.md) - raw bindings without the hand-written layer.
3. [docs/more/architecture.md](docs/more/architecture.md) - layer boundaries and file ownership.
4. [docs/more/reflect.md](docs/more/reflect.md) - reflection helpers and field defaults.
5. [docs/more/registration.md](docs/more/registration.md) - class registration, options, lifecycle.
6. [docs/more/annotations.md](docs/more/annotations.md) - opt-in marker behavior.
7. [docs/more/virtuals.md](docs/more/virtuals.md) - virtual metadata, ABI callbacks, and
   result ownership (`MethodResult` tags).
8. [docs/more/ownership.md](docs/more/ownership.md) - the `Ref`/`Owned`/borrowed ownership model, typed construction and create-instance handoff, and the retain/release primitives.
9. [docs/more/variants.md](docs/more/variants.md) - `Variant` ownership, `borrow`/`init`/`as`, transfer constructors, packed arrays, and type mapping.
10. [docs/more/conversion.md](docs/more/conversion.md) - the declared-type conversion model: direct support, `Conversion` capability hooks (`.to_engine`, `.take_to_engine`, `.from_engine`, `.from_borrowed`, `.cleanup`), borrowed engine forms, decode intents, copy vs transfer encoding, Variant vs ptrcall consequences, containers, and the read-only `godot.conversion` queries.
11. [docs/more/collections.md](docs/more/collections.md) - typed `Array(T)`/`Dictionary(K, V)` builtin handles, their declared conversion type, view vs owning intents, engine typing metadata, and ownership.
12. [docs/more/properties.md](docs/more/properties.md) - `Property` fields backed by static ClassDB registration, generated accessors, indexed properties, `PropertyGroups` sections with prefixes/depths, labeled enum/bitfield and type-derived/container hints, inspector revert values, usage flags, explicit ownership modes, and lifetime cleanup.
13. [docs/more/signals.md](docs/more/signals.md) - signal declarations, registration, typed emit, instance-bound `godot.signal` handles, argument conversion, typed connect for hand-written markers and generated engine signals, and the erased `Connection` handle.
14. [docs/more/callables.md](docs/more/callables.md) - generated `Callable` constructors for heap closures and member-method targets, handler/result/identity/ownership rules, object targets, validity, options, and hot reload.
15. [docs/more/classdb.md](docs/more/classdb.md) - class-level ClassDB surfaces, static property backend decision and registration pipeline, canonical method result-ownership policy, constants/labels/property-group/revert decisions, and class modes.
16. [docs/more/style.md](docs/more/style.md) - naming, bottom imports, formatting, test placement, and established exceptions.
