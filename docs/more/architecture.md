# Architecture

The runtime separates generated ABI bindings, generated codegen types, and
hand-written policy: generated code carries engine ABI signatures, while
hand-written modules own lifecycle, ownership, conversion, and registration
decisions. Build wiring is in [build.md](build.md); naming rules in
[style.md](style.md); generator internals in
[generator.md](../../generator/docs/more/generator.md).

## Repository layout

```text
src/entrypoint.zig        entry point; replace with your extension
src/example/              example extension classes (scaffold)
src/example.runtime.gen.zig  generated runtime class namespace (ignored)
src/example.editor.gen.zig   generated editor class namespace (ignored)
src/godot/
  godot.zig               public facade imported as `godot`
  runtime.zig             process-wide dispatcher/registry state and engine lifecycle
  ownership.zig           Ref/Owned handles, retain/release, construction handoff
  construct.zig           typed construction; generated classes use its Construct alias
  collections.zig         typed Array/Dictionary builtin handles
  callable.zig            internal Callable implementation (closures, member methods)
  signal.zig              unified Signal descriptor, typed emit/connect, Connection
  call.zig                internal engine call adapters
  conversion.zig          internal declared-type conversion; read-only queries exported
  abi.zig                 dependency-free ptrcall slot layout and marshalling
  ptrcall.zig             object-slot rules shared by conversion and virtuals
  heap.zig                engine allocator
  naming.zig              engine name helpers
  bindings/               bindgen output plus hand-written bindings.zig/lazy.zig/tests.zig
  classes/                codegen class output
  builtins/               hand-written builtins plus generated builtins
  utility/                generated utility namespaces
  reflect/                type, hierarchy, and object helpers
  annotations/            opt-in markers
  registration/           optional Registry and lifecycle helpers
  tests.zig               normal test root; imports tests/all.zig
  tests/                  hand-written tests, compile probes, and the live fixture tree
    compile_errors/       probe roots pinned by test-compile-errors
    live/                 separate dynamic-library tree for test-godot-live
build/                    build helpers and template support
  godot.zig               addBundle and addRun helpers
  generator.zig           bindgen/codegen build wiring
  tests.zig               test actions and live fixture installs
  template.zig            template step wiring
  templates/              template assets (root files, levels, descriptor)
  tools/                  class-file scanner and template generator
generator/                host-side bindgen/codegen generator; per-backend plan/ projection and verification
  docs/more/              generator-internal design docs
gd_interface/             GDExtension header and JSON inputs
godot-test/               committed Godot 4.8 projects for test-godot-live
docs/more/                runtime, build, and style reference docs
```

Generated bindings, codegen output, and `*.gen.zig` namespace modules are build
artifacts. Never edit them; `zig build gen` recreates them. Everything else under
`src/godot/` is hand-written. The live tree under `src/godot/tests/live/` is a
separate dynamic-library source with its own entry point and editor-only
fixtures (plugin, dock `Control`, inspector plugin).

## Dependency direction

| Layer | May import | Notes |
|---|---|---|
| `bindings/` | `godot_interface` only | Raw ABI wrappers; no runtime or facade dependency. The hand-written `bindings/lazy.zig` owns atomic lazy caches for engine entry points; generated binding files import it relatively. |
| codegen output | `bindings`, `runtime.zig`, `reflect`, `ownership.zig`, `construct.zig`, `enums.zig`, `signal.zig`, and (generated `Callable` only) `callable.zig` | Generated dispatcher wrappers, typed classes, virtual metadata. Classes import `ownership.zig` for typed `constructLegacy` and `Ref`-typed engine results, `construct.zig` for the shared class-level `construct` alias, `enums.zig` for engine enum types, and `signal.zig` for engine-signal descriptors. Never imports `godot.zig`, annotations, or registration directly; the annotation marker leaves are reachable through `ownership.zig`/`signal.zig` (see below). |
| `runtime.zig` | `bindings`, codegen builtins/utility, `registration`, `reflect` | Process-wide dispatcher/registry state and engine lifecycle. |
| `abi.zig` | nothing | Dependency-free leaf: canonical scalar/builtin ptrcall slot layout and the read/write helpers. No import, no object or reference rules, no policy. |
| `ptrcall.zig` | `abi.zig`, `bindings`, codegen builtins, `reflect`, `runtime.zig` | Internal direct ptrcall slot rules: `RefCounted` reference slots (borrow on read, engine-owned storage on write), owned converter object-slot writes, extension base/instance resolution, canonical fallback. Shared by the conversion layer and virtual callbacks. |
| `conversion.zig` | `ptrcall.zig`, `bindings`, codegen builtins, `reflect`, `annotations/conversion.zig` | Declared-type layer: direct support and marker capability policy, decode intents (call-scoped view vs owned storage), copy vs transfer encoding, release through `.cleanup`, and borrowability. The facade exports only its read-only queries as `godot.conversion`; checks, decode/encode entry points, release, and marker internals stay internal. Surfaces and tests use it directly. |
| hand-written support | `runtime.zig`, `bindings`, `reflect` | `heap.zig`, annotations, registration helpers. |
| `ownership.zig` | codegen `classes`, `reflect`, `annotations/conversion.zig` | `Ref`/`Owned` handles for engine objects, low-level retain/release, and typed construction handoff. The `annotations/conversion.zig` import is only for the `Ref` conversion marker; no runtime or registration dependency. |
| `construct.zig` | codegen `builtins`/`classes`, `ownership.zig`, `reflect`, `runtime.zig` | Typed construction of registered engine and extension classes: `construct`/`constructRaw` (one post-initialize notification, typed `Ref`/`Owned` result) and the `Construct` zero-argument form. Generated class files import it for their class-level `construct` alias, so the generated classes <-> `construct.zig` -> `classes` edge is a deliberate file-level cycle like `ownership.zig`. The facade exports `godot.construct`; `constructRaw` stays internal. |
| `collections.zig` | codegen builtins, `conversion.zig`, `annotations/conversion.zig` | Typed builtin handles: borrowed views in call positions, owning handles in storage and result positions; declared conversion types re-exported by the facade. |
| `call.zig` | `bindings`, codegen builtins, `conversion.zig`, `reflect` | Internal engine call adapters: call-entry facts (argument ownership, receiver/argument slot offset and count), the shared call-argument surface checks (`ArgumentSurface` method or callable diagnostics; shared borrowed-argument and optional-object-pointer rules), the Variant `call_func` skeleton for methods and callables, and method `ptrcall_func` orchestration; low-level slot rules stay in `ptrcall.zig`. Internal; not facade-exported. |
| `callable.zig` | `runtime.zig`, `bindings`, codegen builtins/classes, `call.zig`, `annotations/method_result.zig`, `reflect` | Custom `Callable`s: one explicit-allocator heap box per closure or `MemberContext` target, the engine custom-callable shims, the shared result policy, and the callable argument checks. Internal only. |
| `signal.zig` | `bindings`, codegen builtins/classes, `conversion.zig`, `enums.zig`, `annotations/marker.zig` (identity leaf), `reflect`, `runtime.zig` | Shared signal core: the unified `Signal` descriptor (comptime engine name and declared args, marker identity, typed emit), the erased `Connection` handle, the typed connect forms with their compile-time checks, and the connect/`persist` flag policy. Hand-written policy; not facade-exported. Contract: [signals.md](signals.md). |
| `godot.zig` | `runtime.zig`, codegen modules, and the hand-written public modules | Facade only; nothing else imports it. Keeps user-facing runtime names flat; setup helpers stay under `godot.runtime`. |
| user entrypoint | `godot.zig`, or the raw `bindings` module | The bindings-only path skips the runtime and codegen layers. |
| `src/godot/tests/` | relative runtime modules, and `bindings` for generated-layer analysis | Hand-written tests compiled as part of the runtime module root (`src/godot/tests.zig`); mirror the module layout, never generated. |
| `src/godot/tests/live/` | public `godot` module | Separate dynamic-library fixture tree; models an external extension. |

`godot.zig` is a facade only: user code and normal tests import it; no runtime
module does, so the facade adds no cycle of its own. The conversion layer exports
only its read-only queries as `godot.conversion`; the crossing operations plus
the ptrcall layer behind them are implementation details (see
[Internal modules and test access](#internal-modules-and-test-access)).

Generated wrappers import `runtime.zig` directly as `runtime` for
`dispatcher()`/`dispatch()` and, for generated class helpers,
`runtime.reflect.inheritsFrom`. Generated class files also import the
hand-written `ownership.zig` and `signal.zig` as the table notes, and must not
depend on annotations or registration policy otherwise. `runtime.zig` owns the
dispatcher and registry state those wrappers call into, so generated output and
`runtime.zig` are mutually dependent by design.

The hand-written registration layer imports `runtime.zig` directly for
dispatcher access and imports `reflect`/`annotations` modules directly; it also
imports the internal conversion layer for property and signal metadata and value
conversion. `runtime.zig` imports registration for the `Registry` type and the
builtins/utility modules used by `richLogFn`. `heap.zig` dispatches through
`runtime.zig` while `runtime.richLogFn` allocates with `heap.engine_allocator`,
leaving one narrow `runtime.zig` <-> `heap.zig` cycle.

`abi.zig` imports nothing; `ptrcall.zig` is the only module that turns
`RefCounted`/extension object pointers into ABI slot reads and writes;
`conversion.zig` owns declared-type policy and delegates the direct ptr path to
`ptrcall.zig`. Adding `reflect` or `runtime` imports to `abi.zig` would break its
leaf role and pull policy into the layout helper.

These cycles are legal because no edge is needed to compute struct layout or
other comptime information; they are file-level import cycles only. Codegen <->
ownership: generated classes import `ownership.zig` for typed constructors and
`Ref`-typed results, while `ownership.zig` imports generated `classes` for
`RefCounted` class types. Codegen <-> signal core: generated class files import
`signal.zig` for engine-signal descriptors, while `signal.zig` imports generated
`classes` for `Object`/`ConnectOptions` and owner resolution. Codegen <->
`construct.zig` has the same shape: generated classes import it for the
`construct` alias, while `construct.zig` imports generated `classes` for the
post-initialize notification and `Object.destroy`. Keep these cycles file-level:
no lifecycle or connect policy in codegen, and `ownership.zig`, `construct.zig`,
or `signal.zig` must not import registration policy or annotation behavior. The
signal core imports the annotation marker-identity leaf (`annotations/marker.zig`)
only; marker identity is not annotation behavior. If the dispatcher cycle is
ever removed, split dispatcher access into a small `dispatch.zig`; do not move
lifecycle policy into generated code.

The generated `Callable` builtin is the one generated-builtin exception to the
policy-free rule: its codegen custom file emits only aliases
(`fromClosure`/`fromClosureWithObject`/`fromMemberMethod`/
`fromMemberMethodWithObject`/`MemberContext`) to the hand-written `callable.zig`,
which imports the builtins aggregate, forming another deliberate file-level
cycle. Keep that file alias-only: no implementation, option validation, or
conversion policy belongs in generated output, and no other generated builtin
may acquire a hand-written policy import. Generated class files follow the same
rule for engine signals: descriptors and the relative `signal.zig` import only.

No bindgen/codegen output imports annotations or registration directly. The only
annotation code reachable from generated classes is the `Ref` conversion marker
(via `ownership.zig`) and the marker-identity leaf (via `signal.zig`). Scanner
output imports user class files and is a separate generated artifact.

## Template ownership

The repository is a clone-first template, so keep these categories explicit:

| Category | Files | Copy behavior |
|---|---|---|
| durable support | `src/godot/` hand-written files, `build/` (helpers and template assets, including `build/templates/.gdextension`), `generator/`, `gd_interface/`, durable docs | Copied by `zig build template` (docs stay in the template repository). A generated copy renders its own descriptor from the copied `build/templates/.gdextension`; project generation writes no `.gdextension`. |
| example scaffold | `src/entrypoint.zig`, `src/example/`, the example scan wiring in `build.zig`, `src/example.runtime.gen.zig`, `src/example.editor.gen.zig` | `src/entrypoint.zig` is rewritten; `-Dlevel=default` keeps the scaffold, `-Dlevel=minimal` omits `src/example/` and the example wiring. |
| generated output | bindgen/codegen subtrees, `*.gen.zig` modules | Never edit; not copied, regenerate with `zig build gen` in the copy. |

Template text substitutes `${Name}`, `${NameIdent}`, `${Fingerprint}`, and
`${CurrentZigVersion}`, so every copy gets a fresh fingerprint, package name,
minimum Zig version, and `<ident>_init` entry symbol. The default and minimal
levels are this repository's scaffold policy in `build.zig` (`extra_ignores`);
`build/template.zig` only skips the root entrypoint. The after-cloning checklist
is in [build.md](build.md#project-generation) and the
[README](../../README.md).

## Build helpers

The build layer is host-side project code: the root `build.zig` plus the
helpers under `build/`. It is copied into template output and owns no runtime
policy.

| File | May import | Responsibility |
|---|---|---|
| `build.zig` (root) | the `build/` helpers, `generator/` | Project build graph: options, step names/dependencies, the dynamic library, `addBundle`, the example class-file scans, test steps, and the template step. Project code, not a reusable helper. |
| `build/generator.zig` | `std`, `generator/cli/api_options.zig`, `generator/model/build_configuration.zig` | Bindgen/codegen wiring: builds the host generator, runs bindgen/codegen, runs the generator tests and generated-tree manifest check, and builds the benchmark harness. |
| `build/class_files.zig` | `std` | Optional class-file scan: one generated class-namespace module per call, selected by `patterns` and `ignores` globs. |
| `build/tests.zig` | `std`, `build/godot.zig` | Builds the test actions: runtime/godot tests, bindings tests, compile-error probes, and the live fixture installs/runs. |
| `build/godot.zig` | `std` | Reusable GDExtension and Godot-process helpers: `addRun` (a Godot process step, `RunOrFail`) and `addBundle` (dynamic library install plus descriptor render/install). |
| `build/template.zig` | `std`, `build/tools/template_gen.zig` | Template step wiring: embeds the template assets and `.gitignore`/`.gitattributes`, builds the host generator, and forwards outdir/name/level/extra ignores. |
| `build/tools/template_gen.zig` | `std`, `builtin`, `casez`, `zlob`, generated `options`/`templates` modules | Host template generator: copies the durable subtrees under the ignore filter, writes the root project files, and substitutes placeholders. |
| `build/tools/class_files_scan_and_gen.zig` | `std`, `zlob` | Class-file scanner implementation used by `build/class_files.zig`. |

Descriptor ownership is one-way: `addBundle` renders
`build/templates/.gdextension` at configure time, substituting
`${EntrySymbol}`, `${CompatibilityMinimum}`, `${Reloadable}`, and
`${LibraryName}`, and installs it as `<LibraryName>.gdextension` at the
install-prefix root. The dynamic library uses the default `addInstallArtifact`
layout, `bin/` on Windows (DLL and PDB) and `lib/` otherwise (macOS, Linux,
wasm32). The descriptor is build output: the root `build.zig` and both template
`build.zig`s call `addBundle`, and the template helpers never write a
`.gdextension`. No project `-Dinstall_dir` exists; the bundle root is Zig's
standard `zig build --prefix`.

## Errors and allocation

- Annotation and virtual misuse fail at compile time where possible.
- `godot.init` returns false when dispatcher initialization fails.
- Registration errors such as `DuplicateClassName` should fail the entry symbol.
- A failed `InitCallback` detaches the instance, frees its binding, and destroys
  it; creation also releases the constructed base through its typed handle
  (`Ref`/`Owned` `deinit`). Full property cleanup and `DeinitCallback` do not
  run: a field without a default or `.init` may be undefined, so a blanket
  `deinitPropertyFields` is unsafe. Fields with a custom `.init` and
  `.deinit = .best_effort` get best-effort cleanup; custom hooks and init-owned
  values are left alone. Known leak limitation; see
  [registration.md](registration.md#instance-lifecycle).
- `godot.engine_allocator` is the engine-backed allocator.
- The `Registry` arena is allocated from the allocator passed to `godot.init`.
- Per-instance creation uses `ClassRegistration.instance_allocator`; callback
  allocation uses `gpa`, falling back to `instance_allocator`.
- Cached `String`/`StringName`/`NodePath` literals are process-lifetime and must
  never be destroyed. First initialization is thread-safe: one caller constructs
  the value while concurrent callers wait, and the construction must not re-enter
  the same cache.

## What is generated

`bindings/` is bindgen output apart from the hand-written `bindings.zig` entry
point and its `lazy.zig`/`tests.zig` support files. It contains raw ABI wrappers,
explicit `dispatcher: anytype` parameters, interface structs, builtin layouts,
and class methods. Generated binding files resolve engine entry points through
the hand-written `lazy.zig` and declare no mutable entry-point variables; their
`interface`/`lazy` imports are emitted only when needed.

`classes/`, `builtins/generated/`, `utility/`, `constants.zig`, `enums.zig`,
`native.zig`, and `singletons.zig` are codegen output. They add:

- implicit `runtime.dispatcher()` (imported from `runtime.zig`, not `godot.zig`)
- codegen-facing builtin types
- generated builtin `toBinding` / `fromBinding`
- typed `construct()`/`constructLegacy()` returning `ownership.Ref`/`Owned`, and
  `ownership.Ref(Class)` for `RefCounted` engine-method results
- a class-level `construct` alias from the hand-written `construct.zig` (the
  zero-argument `Construct(T)` form) for instantiable non-singleton classes
- class/virtual metadata
- `MemberFunctions` / `StaticFunctions` metadata

Codegen emits one `signal.Signal("<engine_name>", .{ ... })` descriptor per
engine class signal, inherited signals included. It is the same descriptor type
`godot.annotations.Signal` declares, so the generated side carries only the
engine name and resolved argument declarations (an engine `float` signal
argument is `f64`, not the ptrcall public `real_t`), and marker identity does not
register them because registration only scans extension classes. Canonical
contract: [signals.md#generated-engine-signals](signals.md#generated-engine-signals).

`src/*.gen.zig` class-file namespace modules come from the `scan` step inside
`zig build gen`; the example runs one scan for runtime classes and one for
editor helpers and plugins. Scanner output imports user class files, so it may
reference annotations and registration even though generator output does not.
Scan configuration: [README.md](README.md#class-file-scanning).

Codegen does not own registration, class-instance lifecycle, or property
registration.

## What is hand-written

- `runtime.zig` - process-wide dispatcher/registry state, engine
  initialize/deinitialize callbacks, `init`, and `richLogFn`.
- `godot.zig` - public facade re-exporting `runtime.zig`, the codegen type
  modules, and the hand-written user-facing modules; the entry point imports it
  as `godot`.
- `bindings/` hand-written files - `bindings.zig` is the module root and
  aggregator with one `test` hook importing `tests.zig`; `bindings/lazy.zig`
  owns the atomic engine-entry caches; `bindings/tests.zig` is the
  bindings-module test root. `lazy` is internal and imported relatively by
  generated binding files.
- `abi.zig` - canonical ptrcall slot widths and shared argument/return
  marshalling for scalars and builtins. It imports nothing and does not know
  about objects, references, or the conversion model.
- `ptrcall.zig` - direct ptrcall object-slot rules: `RefCounted` reference
  slots and extension base/instance resolution. A ptrcall `RefCounted` argument
  slot is borrowed engine-owned storage, and a return slot is engine-owned
  storage the write gives a new reference to. A `construct()` result is already
  referenced, so a plain raw fresh-object return would leak the creation
  reference; an owned converter object result is stored as a raw reference
  transfer instead. No Variant, marker, property, or signal logic.
- `ownership.zig` - object ownership: `godot.ownership.Ref(T)` is a shared
  reference-counted handle with a `.cleanup` release hook and no call-scoped
  view; `godot.ownership.Owned(T)` is an exclusive manual handle for
  non-`RefCounted` objects; low-level
  `retainRefCounted`/`releaseRefCounted`/`retainObjectReference` primitives sit
  underneath. `Ref` owns one reference, `Owned` destroys its object, raw pointers
  are borrowed, and typed `Class.construct()`/`constructLegacy()` results use
  these handles. It never imports `runtime.zig`, `registration`, or the facade.
  Contract:
  [ownership.md](ownership.md).
- `construct.zig` - typed construction of registered engine and extension
  classes: `construct(T)` builds through `classdb_construct_object3`, sends
  `NOTIFICATION_POSTINITIALIZE` once, and returns `Ref` for `RefCounted` or
  `Owned` otherwise; `constructRaw` leaves the post-initialize step to the
  caller; `Construct(T)` is the zero-argument form used as a class-level
  `construct` alias. Generated class files import it for that alias, and the
  facade exports only `godot.construct`. Handoff policy:
  [ownership.md](ownership.md).
- `collections.zig` - typed builtin handles over the engine `Array`/`Dictionary`
  builtins (`Array(T)`, `Dictionary(K, V)`) with element conversion through the
  internal conversion layer. Each wrapper is a declared conversion type with a
  borrowed call-position view and owning storage/result hooks, and its
  `Element`/`Key`/`Value` declarations feed the property hint resolver. A
  user-facing helper re-exported by the facade. See [collections.md](collections.md).
- `call.zig` - internal engine call adapters: call-entry facts
  (`ArgumentOwnership`, receiver/argument slot offset and count), the shared
  call-argument surface checks (`ArgumentSurface` method or callable
  diagnostics), the Variant `call_func` skeleton shared by methods and callables,
  and method `ptrcall_func` orchestration over the slot rules in `ptrcall.zig`.
  Not facade-exported.
- `callable.zig` - custom callables: `fromClosure`/`fromClosureWithObject` copy
  a context value into an explicit-allocator heap box;
  `fromMemberMethod`/`fromMemberMethodWithObject` box a `MemberContext` over a
  borrowed target. All forms use the engine `CallableCustom` callbacks and the
  shared result policy from `annotations/method_result.zig`. Object targets are
  borrowed; cleanup, identity, and `.is_valid` validity are opt-in. Internal
  only. See [callables.md](callables.md).
- `signal.zig` - shared signal core: the unified `Signal(signal_name,
  signal_args)` descriptor (comptime engine name and declared args, marker
  identity, typed emit) used by `godot.annotations.Signal` and generated class
  files, the erased `Connection` handle, and the typed connect forms with
  compile-time checks and connect/`persist` flag policy. `annotations/signal.zig`
  re-exports the descriptor and `Connection`, delegates connect to the core, and
  keeps discovery. See [signals.md#connection](signals.md#connection).
- `conversion.zig` - declared-type conversion layer: support and metadata
  queries, compile-time capability gates, decode intents (call-scoped view vs
  owned storage), copy vs transfer encoding, the `.cleanup` release path, the
  converter bridge, and borrowed-Variant helpers; the direct ptr path delegates
  to `ptrcall.zig`. It owns the `Conversion` marker policy (direct support wins
  over a marker; the marker module is `annotations/conversion.zig`), and the
  facade exports only its read-only queries as `godot.conversion`. It does not
  own property, signal, virtual, method, or callable policy; call-argument
  policy lives in `call.zig`, which asks conversion for `supportsCallScoped` and
  the decode facts.
- `tests/` - hand-written tests and compile-only checks that mirror the module
  layout. `src/godot/tests.zig` is the root used by `zig build test-godot` and
  imports `tests/all.zig`; `compile_errors/` holds probe roots pinned by
  `zig build test-compile-errors`; `live/` is a separate dynamic-library tree for
  `test-godot-live*` whose fixtures are described under
  [Repository layout](#repository-layout). `src/godot/bindings/tests.zig` is the
  separate bindings test root run by `zig build test-bindings`. The suites pin
  conversion, ptrcall slots, the Variant call adapter, virtual returns, callable
  shapes, and signal declaration, emit, and connect (including generated
  engine-signal descriptors), and import internal layers relatively.
- `reflect/` - type/object predicates, inheritance traversal, Base-marker
  discovery, function-shape helpers, field-default initialization, and
  `classNameOf`. Query-only; the conversion layer's engine-class-name query
  builds on it.
- `annotations/` - optional markers such as `Base`, `OnReady`, `Property`,
  `InitCallback`, `DeinitCallback`, `NotificationCallback`, the class-level
  `Signal`, `Method`/`Methods`, `Override`, `Constants`, and `PropertyGroups`,
  plus the type-attached `Conversion` marker and the `MethodResult` value
  wrapper. Every family declares `pub const marker = marker.Kind.<family>`;
  discovery checks the kind and then the family's shape. `Init` is not a marker.
- `registration/` - optional `Registry`, class creation, recreation, and free,
  notification, virtual-method registration, static property registration
  (accessors, groups, and property entries), method registration, and
  class-level ClassDB metadata, reusing the `call.zig` adapters and the
  `MethodResult` policy. `Registry` keeps ordinary classes, editor-only helpers,
  and editor plugins in separate lists; the runtime registers the editor-only
  lists only inside the editor at the `.editor` level.
- `heap.zig` - engine allocator. `builtins/` holds the hand-written builtins and
  their aggregate.

The layer root holds the facade and lifecycle files, the engine boundary
primitives (`abi.zig` layout leaf, `ptrcall.zig` object-slot rules,
`ownership.zig` handles), allocation (`heap.zig`), naming (`naming.zig`), the
internal conversion layer (`conversion.zig`), and the internal call adapters
(`call.zig`). The dependency direction is the table above; root placement is a
build and ownership pin, not an extra layer. `abi.zig` must stay import-free,
and `conversion.zig` keeps its operations internal even though many surfaces
import it; only its read-only queries are facade-exported. Shared call adapters
live in `call.zig` because registered methods, generated property accessors, and
callables build the same callbacks. Property hints are resolved in
`annotations/property_hint.zig`, and `registration/` builds the engine
`PropertyInfo` payload from those descriptors plus conversion metadata.

## Naming decisions

Project-wide naming, import-order, and formatting rules live in
[style.md](style.md). These are maintainer conventions for the durable runtime
and generator; game code may follow or replace them.

- `reflect`, not `reflection`: shorter and consistent with Zig's `meta` style.
- `annotations`, not `annot`: the abbreviation buys little and obscures the
  concept.
- `registration/`, not a `Registry/` implementation directory, because the
  helpers are usable without `Registry`.
- `Registry.zig` remains the central nominal type, while registration helpers
  live beside it under `registration/`.

## Facade and runtime state

`runtime.zig` owns all process-wide state: the dispatcher globals, the optional
`Registry` global, dispatcher/registry initialization, the engine
initialize/deinitialize callbacks (including the editor-only
register/unregister and plugin add/remove loops), `init`, and `richLogFn`. It
exposes `dispatch`, `dispatcher`, and `reflect`, which is the generated-code
import contract.

`godot.zig` is a thin public facade. It re-exports the user-facing runtime names
(`init`, `initialize`, `deinitialize`, `dispatch`, `registry`, `library`,
`richLogFn`, `engine_allocator`, `reflect`), the codegen type modules
(`classes`, `builtins`, `utility`, `constants`, `enums`, `native`,
`singletons`), the generated `bindings` module and `naming`, and the hand-written
modules (`annotations`, `ownership`, `construct`, `collections`, `abi`, and the
read-only `conversion` queries), and keeps `godot.richLogFn` for `std_options`.
Setup helpers needed only by the entry point or generated code
(`initializeDispatcher`, `initializeRegistry`, `dispatcher`, `DefaultDispatcher`,
`is_wasm`) stay under `godot.runtime.*`. Conversion operations, `ptrcall.zig`,
`call.zig`, `callable.zig`, `signal.zig`, and registration internals are
reachable through their owning surface; marker users reach the signal core
through `godot.annotations.Signal` and `godot.annotations.Connection`. Generated
code imports `runtime.zig` directly (plus `ownership.zig`, `construct.zig`, and
`signal.zig` as above), so the generated-to-hand-written dependency does not
pass through the facade.

## Lazy caches and threading

Engine entry points are resolved on first use and cached in
`src/godot/bindings/lazy.zig`, the hand-written atomic cache layer: class methods
use `lazy.MethodBind` (`classdb_get_method_bind`), builtin
methods/constructors/destructors/operators use
`lazy.BuiltinMethod`/`Constructor`/`Destructor`/`Operator`, utility functions use
`lazy.UtilityFunction`, and singleton accessors use `lazy.Singleton`
(`global_get_singleton`).

Each cache is a `std.atomic.Value` with an acquire fast path and a release
publication in a `noinline` cold lookup. Duplicate first-use lookups are allowed
and publish the same process-lifetime pointer. The high-level
`godot.singletons.*.get()` wrappers delegate to the same cache. Generated
binding files import `lazy.zig` directly and contain no mutable entry-point
variables.

`lazy` is internal: `bindings.zig` does not re-export it and it is not part of
`godot.bindings`; generated binding files reach it by relative import. Conditional
imports keep unused `interface`/`lazy` out of generated files. The comptime
`String`/`StringName`/`NodePath` literal caches in
[Errors and allocation](#errors-and-allocation) remain separately atomic, and the
bindings-only path is documented in [bindings-only.md](bindings-only.md#caveats).

## Internal modules and test access

- `conversion.zig`, `ptrcall.zig`, and the call adapters in `call.zig` are
  internal. Hand-written surfaces import them directly; `godot.conversion`
  re-exports only read-only queries, and the operations are not public facade
  surface.
- `signal.zig` is internal the same way: `annotations/signal.zig`, generated
  class files, and tests import it relatively; the facade exposes only the
  marker and its `Connection` re-export.
- `abi.zig` is a low-level export exception as `godot.abi` because it is a
  self-contained canonical layout primitive with no object/reference policy;
  `RefCounted` and extension slot rules belong to `ptrcall.zig`. The
  `godot.conversion` query facade is the other narrow exception and performs no
  conversion.
- Tests need direct coverage without exposing internals. Normal runtime tests are
  compiled as part of the runtime module root (`src/godot/tests.zig`) and import
  `godot.zig`, `conversion.zig`, and `ptrcall.zig` relatively; they do not
  import the `godot` module, and no test-only hook exists in the facade. The live
  fixture tree is compiled as a dynamic library like a user extension and
  imports the public `godot` module only.
- Runtime implementation modules stay test-free; only files under
  `src/godot/tests/` contain runtime test blocks. The bindings root
  `bindings/bindings.zig` carries one `test` hook importing `bindings/tests.zig`,
  run by `zig build test-bindings`.

## Design principles

- Do not force an "ABI" convention on user classes beyond the minimum needed to
  identify an engine class (`Extends`).
- Annotations are opt-in. A class with no annotations still registers.
- `Registry` is a convenience collector, not a requirement.
- Creation, recreation, free, notification, and virtual helpers are individually
  reusable.
- Generated code provides ABI signatures. Hand-written code decides lifecycle
  and policy.
- Avoid duplicate source-of-truth declarations. Hand-written builtins remain the
  type declaration; generated builtin files are function namespaces.
- Engine-facing surfaces share one internal conversion layer; a surface asks
  `conversion.zig` or `ptrcall.zig` instead of reimplementing a declared-type
  rule. The facade exposes only read-only queries as `godot.conversion`.
- The facade exports user surfaces, not implementation. Internal modules stay
  internal, and tests reach them through relative imports inside the runtime
  module. Canonical ABI layout stays in the dependency-free `abi.zig` leaf.
- Avoid per-virtual user wrappers. User classes declare normal Zig methods with
  generated virtual signatures; registration supplies the C callback.

## Example scaffold

`src/entrypoint.zig`, `src/example/`, and the generated `src/*.gen.zig` modules
are a working example, not durable runtime API. `zig build template` rewrites
the entry point; `-Dlevel=default` keeps the scaffold and its scan wiring,
`-Dlevel=minimal` omits them. Replace the example registration and scan paths
when starting from the default level. `godot.zig` must not acquire example-only
declarations; keep demo classes in `src/example/`.

`USAGE_SKETCH.md` is a historical design sketch, not current API. Use
[build.md](build.md) and [registration.md](registration.md) for the
implemented behavior.
