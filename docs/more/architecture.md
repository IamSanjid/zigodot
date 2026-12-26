# Architecture

The project separates generated ABI bindings, generated codegen types, and
hand-written policy: generated code carries engine ABI signatures, while
hand-written modules own lifecycle, ownership, conversion, and registration
decisions. Build wiring is in [build.md](build.md); naming rules in
[style.md](style.md); generator internals in
[generator.md](../../generator/docs/more/generator.md).

## Repository layout

```text
src/                      core tree (written as src/godot/ in a template copy)
  godot.zig               public facade imported as `godot`
  dispatcher.zig          process-wide default dispatcher and dispatch helpers
  lifecycle.zig           registry state and engine class-registration callbacks
  log.zig                 rich log function for std_options
  ownership.zig           Ref/Owned handles, retain/release, construction handoff
  construct.zig           typed construction; generated classes use its Construct alias
  collections.zig         typed Array/Dictionary builtin handles
  callable.zig            internal Callable implementation (closures, member methods)
  signal.zig              signal core: Signal descriptor, emit/connect, Connection, instance handle
  call.zig                internal engine call adapters
  variant_args.zig        vararg argument encoding for generated vararg wrappers
  conversion.zig          internal declared-type conversion; read-only queries exported
  abi.zig                 dependency-free ptrcall slot layout and marshalling
  ptrcall.zig             object-slot rules shared by conversion and virtuals
  heap.zig                engine allocator
  naming.zig              engine name helpers
  bindings/               bindgen output plus hand-written bindings.zig/lazy.zig/tests.zig
  classes/                codegen class output
  builtins/               hand-written builtins plus generated builtins
  utility/                generated utility namespaces
  constants.zig           codegen output
  enums.zig
  native.zig
  singletons.zig
  reflect/                type, hierarchy, and object helpers
  annotations/            opt-in markers
  registration/           optional Registry and lifecycle helpers
  tests.zig               normal test root; imports tests/all.zig
  tests/                  hand-written tests, compile probes, and the live fixture tree
    annotations/          tests mirroring the annotation modules
    builtins/             tests mirroring the builtin modules
    reflect/              tests mirroring the reflect modules
    registration/         tests mirroring the registration modules
    compile_errors/       probe roots pinned by test-compile-errors
    live/                 separate dynamic-library tree for test-godot-live
example/                  package example classes (runtime, editor helpers, plugins; not copied)
  entrypoint.zig          entry point; replace with your extension
  runtime.gen.zig         generated runtime class namespace (ignored)
  editor.gen.zig          generated editor class namespace (ignored)
build/                    build helpers and template support
  godot.zig               addBundle and addRun helpers
  generator.zig           bindgen/codegen build wiring
  tests.zig               test actions and live fixture installs
  class_files.zig         optional class-file scan wiring
  dependency.zig          shared zlob/tool asset resolution for cross-package helpers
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
`src/` is hand-written. The live tree under `src/tests/live/` is a
separate dynamic-library source with its own entry point and editor-only
fixtures (plugin, dock `Control`, inspector plugin).

## Dependency direction

| Layer | May import | Notes |
|---|---|---|
| `bindings/` | `godot_interface` only | Raw ABI wrappers; no runtime or facade dependency. The hand-written `bindings/lazy.zig` owns atomic lazy caches for engine entry points; generated binding files import it relatively. |
| codegen output | `bindings`, `dispatcher.zig`, `reflect`, `ownership.zig`, `construct.zig`, `enums.zig`, `signal.zig`, `variant_args.zig`, and (generated `Callable` only) `callable.zig` | Generated dispatcher wrappers, typed classes, virtual metadata. Classes import `dispatcher.zig` for `default()`/`dispatch()` and `reflect/reflect.zig` for `inheritsFrom`/`className`; generated builtins and utility wrappers import `dispatcher.zig` the same way. Classes also import `ownership.zig` for typed `constructLegacy` and `Ref`-typed engine results, `construct.zig` for the shared class-level `construct` alias, `enums.zig` for engine enum types, and `signal.zig` for engine-signal descriptors and the shared instance-bound `signal` method. Generated vararg wrappers import `variant_args.zig`, encode supported Zig values through its `varArgs`, bridge each encoded entry to `bindings.builtins.Variant`, and release owned copies after the synchronous binding call. Never imports `godot.zig`, `lifecycle.zig`, annotations, or registration directly; the annotation marker leaves are reachable through `ownership.zig`/`signal.zig` (see below). |
| `dispatcher.zig` | `bindings` | Process-wide default dispatcher: the `Default` alias over `bindings.Dispatcher(&.{})`, first-call-wins `initializeDefault`, `default()`, `dispatch()`, and `isDefaultInitialized()`. Imports only the bindings module, so generated code can depend on it without a cycle. |
| `lifecycle.zig` | `bindings`, `build_options`, `dispatcher.zig`, `registration` | Process-wide registry global (`initializeRegistry`, `registry`) and the engine class-registration initialize/deinitialize callbacks, including the editor-only register/unregister and plugin add/remove loops. |
| `log.zig` | `builtins`, `dispatcher.zig`, `heap.zig`, `utility`, `variant_args.zig` | `richLogFn` for `std_options`: formats into a 2048-byte stack buffer (256 on wasm) with `engine_allocator` as the overflow fallback, prints with `printRich` once the dispatcher is initialized, and falls back to `std.log.defaultLog` before that or on failure. The print helpers format Godot values through `variant_args`. |
| `heap.zig` | `dispatcher.zig` | Engine-backed allocator: forwards `mem_alloc2`/`mem_realloc2`/`mem_free2` through the default dispatcher and pads aligned allocations. |
| `abi.zig` | nothing | Dependency-free leaf: canonical scalar/builtin ptrcall slot layout and the read/write helpers. No import, no object or reference rules, no policy. |
| `ptrcall.zig` | `abi.zig`, `bindings`, codegen builtins, `reflect`, `dispatcher.zig` | Internal direct ptrcall slot rules: `RefCounted` reference slots (borrow on read, engine-owned storage on write), owned converter object-slot writes, extension base/instance resolution, canonical fallback. Shared by the conversion layer and virtual callbacks. |
| `conversion.zig` | `ptrcall.zig`, `bindings`, codegen builtins, `reflect`, `annotations/conversion.zig` | Declared-type layer: direct support and marker capability policy, decode intents (call-scoped view vs owned storage), copy vs transfer encoding, release through `.cleanup`, and borrowability. The facade exports only its read-only queries as `godot.conversion`; checks, decode/encode entry points, release, and marker internals stay internal. Surfaces and tests use it directly. |
| hand-written support | `dispatcher.zig`, `bindings`, `reflect` | `annotations` markers and the `registration/` helpers. |
| `ownership.zig` | codegen `classes`, `reflect`, `annotations/conversion.zig` | `Ref`/`Owned` handles for engine objects, low-level retain/release, and typed construction handoff. The `annotations/conversion.zig` import is only for the `Ref` conversion marker; no runtime or registration dependency. |
| `construct.zig` | codegen `builtins`/`classes`, `ownership.zig`, `reflect`, `dispatcher.zig` | Typed construction of registered engine and extension classes: `construct`/`constructRaw` (one post-initialize notification, typed `Ref`/`Owned` result) and the `Construct` zero-argument form. Generated class files import it for their class-level `construct` alias, so the generated classes <-> `construct.zig` -> `classes` edge is a deliberate file-level cycle like `ownership.zig`. The facade exports `godot.construct`; `constructRaw` stays internal. |
| `collections.zig` | codegen builtins, `conversion.zig`, `annotations/conversion.zig` | Typed builtin handles: borrowed views in call positions, owning handles in storage and result positions; declared conversion types re-exported by the facade. |
| `call.zig` | `bindings`, codegen builtins, `conversion.zig`, `reflect` | Internal engine call adapters: call-entry facts (argument ownership, receiver/argument slot offset and count), the shared call-argument surface checks (`ArgumentSurface` method or callable diagnostics; shared borrowed-argument and optional-object-pointer rules), the Variant `call_func` skeleton for methods and callables, and method `ptrcall_func` orchestration; low-level slot rules stay in `ptrcall.zig`. Internal; not facade-exported. |
| `variant_args.zig` | `bindings`, codegen builtins, `conversion.zig`, `reflect` | Vararg argument encoding for generated vararg wrappers: `toVariantBorrowed` builds a borrowed Variant, `encodeVarArg` copies values that need owning storage, and `VarArgs`/`varArgs` encode one argument list and release its owned entries. Borrowed and owned classification comes from the Variant and conversion layers; the module owns no declared-type policy. |
| `callable.zig` | `dispatcher.zig`, `bindings`, codegen builtins/classes, `call.zig`, `annotations/method_result.zig`, `reflect` | Custom `Callable`s: one explicit-allocator heap box per closure or `MemberContext` target, the engine custom-callable shims, the shared result policy, and the callable argument checks. Internal only. |
| `signal.zig` | `bindings`, codegen builtins/classes, `conversion.zig`, `enums.zig`, `annotations/marker.zig` (identity leaf), `reflect`, `dispatcher.zig` | Shared signal core: the unified `Signal` descriptor (comptime engine name and declared args, marker identity, typed emit), the instance-bound `SignalInstance` handle created by `signal`, the erased `Connection` handle, the typed connect forms with their compile-time checks, and the connect/`persist` flag policy. Hand-written policy; `Signal`, `SignalInstance`, and `signal` are public surfaces of the module, and the facade exports the instance-bound constructor as `godot.signal`. Contract: [signals.md](signals.md). |
| `godot.zig` | `dispatcher.zig`, `lifecycle.zig`, `log.zig`, `heap.zig`, `reflect`, codegen modules, and the hand-written public modules | Facade only; no implementation module imports it. Keeps user-facing names flat and re-exports the modules themselves as `godot.dispatcher`, `godot.lifecycle`, `godot.log`, and so on. |
| user entrypoint | `godot.zig`, or the raw `bindings` module | The bindings-only path skips codegen and the hand-written modules. |
| `src/tests/` | the facade, relative hand-written modules, and `bindings` for generated-layer analysis | Hand-written tests compiled as part of the test module root (`src/tests.zig`); mirror the module layout, never generated. |
| `src/tests/live/` | public `godot` module | Separate dynamic-library fixture tree; models an external extension. |

`godot.zig` is a facade only: user code and normal tests import it; no
hand-written module does, so the facade adds no cycle of its own. The conversion
layer exports only its read-only queries as `godot.conversion`; the crossing
operations plus the ptrcall layer behind them are implementation details (see
[Internal modules and test access](#internal-modules-and-test-access)).

Generated wrappers import `dispatcher.zig` directly as `dispatcher` for
`default()`/`dispatch()` and, for generated class helpers and builtins,
`reflect/reflect.zig` as `reflect` for `inheritsFrom`/`className`. Generated
class files also import the hand-written `ownership.zig` and `signal.zig` as the
table notes, and generated vararg wrappers import `variant_args.zig`, which
encodes their arguments and releases owned copies after the synchronous binding
call. Generated output must not depend on annotations or registration policy
otherwise. `dispatcher.zig` imports only the `bindings` module, so the edge is
one-way: generated output depends on the hand-written dispatcher, and the
dispatcher never imports codegen.

The hand-written registration layer imports `dispatcher.zig` directly for
dispatcher access and imports `reflect`/`annotations` modules directly; it also
imports the internal conversion layer for property and signal metadata and value
conversion. `lifecycle.zig` imports registration for the `Registry` type and
`dispatcher.zig` for initialization and the initialize/deinitialize callbacks.
`heap.zig` imports `dispatcher.zig` to forward memory procs, and `log.zig`
imports `heap.zig` for `engine_allocator` plus `dispatcher.zig` for its
initialization guard. Every edge points one way, so the dispatcher, heap, and
lifecycle modules form no cycle.

`abi.zig` imports nothing; `ptrcall.zig` is the only module that turns
`RefCounted`/extension object pointers into ABI slot reads and writes;
`conversion.zig` owns declared-type policy and delegates the direct ptr path to
`ptrcall.zig`. Adding `reflect` or `dispatcher` imports to `abi.zig` would break
its leaf role and pull policy into the layout helper.

These cycles are legal because no edge is needed to compute struct layout or
other comptime information; they are file-level import cycles only. Codegen <->
ownership: generated classes import `ownership.zig` for typed constructors and
`Ref`-typed results, while `ownership.zig` imports generated `classes` for
`RefCounted` class types. Codegen <-> signal core: generated class files import
`signal.zig` for engine-signal descriptors and the shared `signal` method, while
`signal.zig` imports generated `classes` for `Object`/`ConnectOptions` and owner
resolution. Codegen <->
`construct.zig` has the same shape: generated classes import it for the
`construct` alias, while `construct.zig` imports generated `classes` for the
post-initialize notification and `Object.destroy`. Keep these cycles file-level:
no lifecycle or connect policy in codegen, and `ownership.zig`, `construct.zig`,
or `signal.zig` must not import registration policy or annotation behavior. The
signal core imports the annotation marker-identity leaf (`annotations/marker.zig`)
only; marker identity is not annotation behavior. The dispatcher and lifecycle
split keeps process policy out of that tangle: generated code imports
`dispatcher.zig`, never `lifecycle.zig`, and lifecycle policy stays in
`lifecycle.zig`.

The generated `Callable` builtin is the one generated-builtin exception to the
policy-free rule: its codegen custom file emits only aliases
(`fromClosure`/`fromClosureWithObject`/`fromMemberMethod`/
`fromMemberMethodWithObject`/`MemberContext`) to the hand-written `callable.zig`,
which imports the builtins aggregate, forming another deliberate file-level
cycle. Keep that file alias-only: no implementation, option validation, or
conversion policy belongs in generated output, and no other generated builtin
may acquire a hand-written policy import. Generated class files follow the same
rule for engine signals: descriptors, one shared `signal` method, and the
relative `signal.zig` import only.

No bindgen/codegen output imports annotations or registration directly. The only
annotation code reachable from generated classes is the `Ref` conversion marker
(via `ownership.zig`) and the marker-identity leaf (via `signal.zig`). Scanner
output imports user class files and is a separate generated artifact.

## Template ownership

The repository is a clone-first template, so keep these categories explicit:

| Category | Files | Copy behavior |
|---|---|---|
| durable support | `src/` hand-written core files (written as `src/godot/` in a new-layout copy; a legacy checkout's `src/godot/` is copied as-is), `build/` (helpers and template assets, including `build/templates/.gdextension` and `build/templates/.gitignore`, the template's own ignore file written to the copy), `generator/`, `gd_interface/`, durable docs | Copied by `zig build template` (docs stay in the template repository). The copy's `.gitignore` is the template's own, written for the `src/godot` layout. A generated copy renders its own descriptor from the copied `build/templates/.gdextension`; project generation writes no `.gdextension`. |
| package example | `example/entrypoint.zig`, `example/`, the example scan wiring in `build.zig`, `example/runtime.gen.zig`, `example/editor.gen.zig` | Never copied: `example/` is outside the copied trees at every level, and the generated project's `src/entrypoint.zig` is the template's own entrypoint. A generated project gets the template's starting scaffold; the default template's generic runtime scan writes `src/runtime_classes.gen.zig` (empty until classes are added), while `-Dlevel=minimal` keeps bindgen/codegen/gen and the bundle install only. |
| generated output | bindgen/codegen subtrees, `*.gen.zig` modules | Never edit; not copied, regenerate with `zig build gen` in the copy. |

Template text substitutes `${Name}`, `${NameIdent}`, `${Fingerprint}`, and
`${CurrentZigVersion}`, so every copy gets a fresh fingerprint, package name,
minimum Zig version, and `<ident>_init` entry symbol. The generic
`build/template.zig` helper copies `build/`, `gd_interface/`, `generator/`, and
the core tree (a new-layout checkout's `src/` is written to the copy as
`src/godot/`; a legacy checkout's `src/godot/` is copied as-is), and writes the
template's own `src/entrypoint.zig`; the package example `example/` is outside
the copied trees. The default and minimal template assets differ, and
`-Dlevel=minimal` additionally omits the generated project's `src/godot/tests/`
and `src/godot/tests.zig` through this repository's `build.zig` `extra_ignores`
(`src/tests/` and `src/tests.zig` on the source side). The after-cloning
checklist is in [build.md](build.md#project-generation) and the
[README](../../README.md).

## Build helpers

The build layer is host-side project code: the root `build.zig` plus the
helpers under `build/`. It is copied into template output and owns no runtime
policy.

| File | May import | Responsibility |
|---|---|---|
| `build.zig` (root) | the `build/` helpers, `generator/` | Project build graph: options, step names/dependencies, the dynamic library, `addBundle`, the example class-file scans, test steps, and the template step. Project code, not a reusable helper. |
| `build/generator.zig` | `std`, `generator/cli/api_options.zig`, `generator/model/build_configuration.zig` | Bindgen/codegen wiring: builds the host generator, runs bindgen/codegen, runs the generator tests and generated-tree manifest check. |
| `build/class_files.zig` | `std`, `build/dependency.zig` | Optional class-file scan: one generated class-namespace module per call, selected by `patterns` and `ignores` globs; resolves `zlob` and the scanner source through `build/dependency.zig` (optional `dependency` field). |
| `build/dependency.zig` | `std` | Shared asset resolution for build helpers called from another package: the `zlob` module and package-root file paths (`dep.path(sub_path)` or `b.path(sub_path)`). |
| `build/tests.zig` | `std`, `build/godot.zig` | Builds the test actions: the `test-godot` unit tests, `test-bindings`, compile-error probes, and the live fixture installs/runs. |
| `build/godot.zig` | `std` | Reusable GDExtension and Godot-process helpers: `addRun` (a Godot process step, `RunOrFail`) and `addBundle` (dynamic library install plus descriptor render/install). |
| `build/template.zig` | `std`, `build/dependency.zig`, `build/tools/template_gen.zig` | Template step wiring: embeds the template assets and `.gitignore`/`.gitattributes`, builds the host generator, resolves `zlob` and the generator source through `build/dependency.zig`, and forwards outdir/name/level/extra ignores. |
| `build/tools/template_gen.zig` | `std`, `builtin`, `casez`, `zlob`, generated `options`/`templates` modules | Host template generator: copies the durable subtrees under the ignore filter, writes the root project files, and substitutes placeholders. |
| `build/tools/class_files_scan_and_gen.zig` | `std`, `zlob` | Class-file scanner implementation used by `build/class_files.zig`. |

Descriptor ownership is one-way: `addBundle` renders
`build/templates/.gdextension` at configure time, substituting
`${EntrySymbol}`, `${CompatibilityMinimum}`, `${Reloadable}`,
`${LibraryName}`, and the `${BinDir}`/`${LibDir}` path prefixes. The descriptor
installs as `<descriptor_name>.gdextension`, with `descriptor_name` defaulting
to the library name, at `descriptor_dir` (the install-prefix root by default);
`${LibraryName}` and the `[libraries]` entries always reference the library.
`descriptor_dir = null` installs no descriptor. The dynamic library uses
`addInstallArtifact` with `BundleOptions.dest_dir`: `bin/` on Windows (DLL and
PDB) and `lib/` otherwise (macOS, Linux, wasm32) by default, while `.disabled`
installs neither library nor descriptor. `BundleOptions.dest_dir` and
`descriptor_dir` are the install overrides, and the rendered
`${BinDir}`/`${LibDir}` prefixes follow both destinations. The descriptor is
build output: the root `build.zig` and both template `build.zig`s call
`addBundle`, and the template helpers never write a `.gdextension`. No project
`-Dinstall_dir` exists; the bundle root is Zig's standard `zig build --prefix`.

## Errors and allocation

- Annotation and virtual misuse fail at compile time where possible.
- `godot.init` returns false when dispatcher initialization fails.
- Registration errors such as `DuplicateClassName` should fail the entry symbol.
- A failed `InitCallback` detaches the instance, frees its binding, and destroys
  it; creation also releases the constructed base through its typed handle
  (`Ref`/`Owned` `deinit`). Property cleanup is limited; see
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

- an implicit `dispatcher.default()` argument in every generated method and
  utility wrapper (imported from `dispatcher.zig`, not `godot.zig`)
- codegen-facing builtin types
- generated builtin `toBinding` / `fromBinding`
- vararg wrappers over binding calls: arguments are encoded through
  `variant_args.varArgs`, converted entry by entry to
  `bindings.builtins.Variant`, and the encoded owned copies are released after
  the synchronous binding call returns
- typed `construct()`/`constructLegacy()` returning `ownership.Ref`/`Owned`, and
  `ownership.Ref(Class)` for `RefCounted` engine-method results
- a class-level `construct` alias from the hand-written `construct.zig` (the
  zero-argument `Construct(T)` form) for instantiable non-singleton classes
- class/virtual metadata
- `MemberFunctions` / `StaticFunctions` metadata

Codegen emits one `signal_mod.Signal("<engine_name>", .{ ... })` descriptor per
own engine class signal and an `Extends.<Name>` alias for each inherited signal.
It is the same descriptor type
`godot.annotations.Signal` declares, so the generated descriptors carry only the
engine name and resolved argument declarations (an engine `float` signal
argument is `f64`, not the ptrcall public `real_t`), and marker identity does not
register them because registration only scans extension classes. Classes with
signals also expose one shared `signal` method: `self.signal(.Sig)` calls
`signal_mod.signal(self, .Sig)`, the instance-bound handle described in
[signals.md#instance-bound-handles](signals.md#instance-bound-handles). Canonical
contract: [signals.md#generated-engine-signals](signals.md#generated-engine-signals).

`example/*.gen.zig` class-file namespace modules come from the `scan` step
inside `zig build gen`. The package example shows an advanced pattern-scanning setup:
one scan collects runtime classes while ignoring editor/plugin naming
(`*Editor*.zig`, `*Plugin.zig`), and a second selects editor helpers and plugins
by file-name pattern (`*Editor*.zig`, `*Plugin*.zig`) from the
flat `example/`. The default template instead has one generic runtime scan
writing `src/runtime_classes.gen.zig` over the generated project's own `src/`
(excluding `godot/**` and `**/*.gen.zig`), with no package example classes
initially. Scanner output imports user class files, so it may
reference annotations and registration even though generator output does not.
Scan configuration: [README.md](README.md#class-file-scanning).

Codegen does not own registration, class-instance lifecycle, or property
registration.

## What is hand-written

- `dispatcher.zig` - process-wide default dispatcher: the `Default` type over
  `bindings.Dispatcher(&.{})`, first-call-wins initialization, `default()`,
  `dispatch()`, and `isDefaultInitialized()`.
- `lifecycle.zig` - process-wide registry state (`initializeRegistry`,
  `registry`) and the engine initialize/deinitialize class-registration
  callbacks.
- `log.zig` - `richLogFn` for `std_options`: a colored line formatted into a
  2048-byte stack buffer (256 on wasm) with `engine_allocator` as the overflow
  fallback and printed with `printRich`, with a `std.log.defaultLog` fallback
  before the dispatcher is initialized or on failure.
- `godot.zig` - public composition facade: re-exports the hand-written modules
  (including `dispatcher`, `lifecycle`, `log`, and `engine_allocator`), owns the
  process bootstrap `init`, and exposes the codegen type modules and the
  user-facing surfaces; the entry point imports it as `godot`.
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
  these handles. It never imports `dispatcher.zig`, `registration`, or the
  facade.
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
- `variant_args.zig` - borrow/copy encoding and owned-entry release for generated
  vararg wrappers. Its declaration docs own the accepted shapes and lifetime
  contract.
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
  files, the instance-bound `SignalInstance` handle created by `signal`, the
  erased `Connection` handle, and the typed connect forms with compile-time
  checks and connect/`persist` flag policy. `annotations/signal.zig` re-exports
  the descriptor and `Connection`, delegates connect to the core, and keeps
  discovery; the facade re-exports the instance-bound constructor as
  `godot.signal`. See
  [signals.md#instance-bound-handles](signals.md#instance-bound-handles) and
  [signals.md#connection](signals.md#connection).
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
  layout. `src/tests.zig` is the root used by `zig build test-godot` and
  imports `tests/all.zig`; `compile_errors/` holds probe roots pinned by
  `zig build test-compile-errors`; `live/` is a separate dynamic-library tree for
  `test-godot-live*` whose fixtures are described under
  [Repository layout](#repository-layout). `src/bindings/tests.zig` is the
  separate bindings test root run by `zig build test-bindings`. The suites pin
  conversion, ptrcall slots, the Variant call adapter, vararg encoding, virtual
  returns, callable shapes, and signal declaration, emit, and connect (including generated
  engine-signal descriptors), and import internal layers relatively.
- `reflect/` - type/object predicates, inheritance traversal, Base-marker
  discovery, function-shape helpers, field-default initialization, and
  `classNameOf`. Query-only; the conversion layer's engine-class-name query
  builds on it. The engine-pointer chain is const-correct by context:
  `basePointer`/`engineBasePointer`/`nonNullObjectPointer` take mutable views for
  operations that change engine state or ownership, and
  `basePointerConst`/`engineBasePointerConst`/`nonNullObjectPointerConst` are
  their read-only mirrors for const walkers. The mutable forms never recover
  mutability with a hidden `@constCast`; read-only views use the const forms, and
  ownership code at the engine boundary documents its single refcount cast.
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
  and editor plugins in separate lists; `lifecycle.zig` registers the editor-only
  lists only inside the editor at the `.editor` level.
- `heap.zig` - engine allocator; forwards `mem_alloc2`/`mem_realloc2`/
  `mem_free2` through `dispatcher.zig`. `builtins/` holds the hand-written
  builtins and their aggregate.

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
[style.md](style.md). These are maintainer conventions for the hand-written layer
and generator; game code may follow or replace them.

- `reflect`, not `reflection`: shorter and consistent with Zig's `meta` style.
- `annotations`, not `annot`: the abbreviation buys little and obscures the
  concept.
- `registration/`, not a `Registry/` implementation directory, because the
  helpers are usable without `Registry`.
- `Registry.zig` remains the central nominal type, while registration helpers
  live beside it under `registration/`.

## Facade and process state

Process-wide state is split by concern: `dispatcher.zig` owns the dispatcher
global (`Default`, `initializeDefault`, `default`, `dispatch`,
`isDefaultInitialized`), `lifecycle.zig` owns the optional `Registry` global and
the engine initialize/deinitialize callbacks (including the editor-only
register/unregister and plugin add/remove loops), `heap.zig` owns
`engine_allocator`, and `log.zig` owns `richLogFn`.

`godot.zig` is the public composition facade. It owns `init`: that function
initializes the default dispatcher and the lifecycle registry, then installs the
engine initialize/deinitialize callbacks. It re-exports the hand-written modules
(`dispatcher`, `lifecycle`, `log`, `heap`, `reflect`, and the rest), the codegen
type modules (`classes`, `builtins`, `utility`, `constants`, `enums`, `native`,
`singletons`), the generated `bindings` module and `naming`, and the hand-written
user-facing surfaces (`annotations`, `ownership`, `construct`, `collections`,
`abi`, the `signal` instance-bound constructor, and the read-only `conversion`
queries). It also keeps the flat entry-point names user code calls: `init`
(process bootstrap), `dispatch` (alias of `dispatcher.dispatch`),
`registry` (alias of `lifecycle.registry`), and `engine_allocator` (alias of
`heap.engine_allocator`). Setup helpers stay on their modules:
`godot.dispatcher.initializeDefault`/`godot.dispatcher.default` and
`godot.lifecycle.initializeRegistry`. `std_options` uses
`godot.log.richLogFn`. Conversion operations, `ptrcall.zig`, `call.zig`,
`callable.zig`, and registration internals are reachable through their owning
surface; marker users reach the `Signal` descriptor and `Connection` through
`godot.annotations`, and the instance-bound constructor through `godot.signal`.
Generated code imports `dispatcher.zig` and `reflect/reflect.zig` directly (plus
`ownership.zig`, `construct.zig`, and `signal.zig` as above), so the
generated-to-hand-written dependency does not pass through the facade.

## Logging

The entry point sets `std_options.logFn = godot.log.richLogFn`, so `std.log.*`
lines reach the engine console with a colored level label. `richLogFn` formats
the level, optional scope, and message into a 2048-byte stack buffer (256 on
wasm), with `engine_allocator` as the overflow fallback, then sends it through
`utility.general.printRich`. Before `dispatcher.initializeDefault` runs, or when
formatting or the engine call fails, it falls back to `std.log.defaultLog`.

## Lazy caches and threading

Engine entry points are resolved on first use and cached in
`src/bindings/lazy.zig`, the hand-written atomic cache layer: class methods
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
- `signal.zig` is not fully internal: `annotations/signal.zig`, generated class
  files, and tests import it relatively, while `signal.Signal`,
  `signal.SignalInstance`, and `signal.signal` are public surfaces and the
  facade exports the instance-bound constructor as `godot.signal`. Marker users
  reach `Signal` and `Connection` through `godot.annotations`.
- `abi.zig` is a low-level export exception as `godot.abi` because it is a
  self-contained canonical layout primitive with no object/reference policy;
  `RefCounted` and extension slot rules belong to `ptrcall.zig`. The
  `godot.conversion` query facade is the other narrow exception and performs no
  conversion.
- Tests need direct coverage without exposing internals. Normal hand-written
  tests are compiled as part of the test module root (`src/tests.zig`) and import
  `godot.zig`, `conversion.zig`, and `ptrcall.zig` relatively; they do not
  import the `godot` module, and no test-only hook exists in the facade. The live
  fixture tree is compiled as a dynamic library like a user extension and
  imports the public `godot` module only.
- Hand-written implementation modules stay test-free; only files under
  `src/tests/` contain test blocks. The bindings root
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
  internal, and tests reach them through relative imports inside the module
  tree. Canonical ABI layout stays in the dependency-free `abi.zig` leaf.
- Avoid per-virtual user wrappers. User classes declare normal Zig methods with
  generated virtual signatures; registration supplies the C callback.

## Package example scaffold

`example/entrypoint.zig`, `example/`, and the generated `example/*.gen.zig`
modules
are this package's working example and test fixture, not durable hand-written
API and not part of generated projects. `zig build template` never copies
`example/` (it is outside the copied trees), and the generated project's
`src/entrypoint.zig` is the template's own generic entrypoint. The default
template keeps its one generic
runtime scan writing `src/runtime_classes.gen.zig` and the test wiring;
`-Dlevel=minimal` keeps bindgen/codegen/gen and the bundle install only. Add
your own classes under the generated project's `src/` for the scan. `godot.zig`
must not acquire example-only declarations; keep demo classes in `example/`.

`USAGE_SKETCH.md` is a historical design sketch, not current API. Use
[build.md](build.md) and [registration.md](registration.md) for the
implemented behavior.
