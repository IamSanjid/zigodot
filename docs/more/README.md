# Documentation map

Start with the repository [README](../../README.md) and [CONTEXT](../../CONTEXT.md),
then pick a page by task. The pages below describe the implemented hand-written
layer and build wiring: registration, properties and hints, methods and virtuals,
constants, abstract and editor-only classes, typed conversion and containers,
callables, and typed signal connect.

## Quick start

Generate a new project tree from this checkout. The generator writes a new
directory and never edits this repository:

```powershell
zig build template -Doutdir=/path/to/<godot-project>/zig -Dname=MyGame
```

`-Doutdir` is required and must be empty or nonexistent. `-Dname` defaults to
the outdir's directory name and becomes the package name and the snake_case
identifier used by the entry symbol, `.gdextension`, and shared library name.
`-Dlevel=default` keeps the example scaffold and test wiring; `-Dlevel=minimal`
omits `src/example/`, `src/godot/tests/`, and `src/godot/tests.zig`.

The copy contains the durable trees (`build/`, `gd_interface/`, `generator/`,
`src/`) and new root files (`README.md`, `build.zig`, `build.zig.zon`,
`src/entrypoint.zig`, `.gitignore`, `.gitattributes`) with their own package
name, fingerprint, and entry symbol. The generator writes no `.gdextension`:
the generated `build.zig` renders and installs the descriptor at build time
through `godot_build.addBundle`. Generated bindings and codegen are not copied;
run `zig build gen` in the new project. The full contract is
[build.md](build.md#project-generation).

Keep the Zig tree in `<godot-project>/zig/` and install the bundle outside it,
for example at `<godot-project>/extensions/<name>/`. Add a `.gdignore` inside
`zig/` so Godot does not import the Zig tree; the generator writes none.

In the generated project:

```powershell
zig build gen
zig build --prefix <godot-project>/extensions/<name>
```

`--prefix` is Zig's standard install prefix and the bundle root: `addBundle`
writes `<name>.gdextension` there and the library into `bin/` on Windows (DLL
with the PDB beside it) or `lib/` otherwise (macOS, Linux, wasm32). `<name>` is
the generated library name, and the descriptor's `[libraries]` paths are
relative to its own directory, so the bundle can be moved intact. This
repository builds the same way: the default prefix produces
`zig-out/zigodot.gdextension` and `zig-out/bin/zigodot.dll` (or
`zig-out/lib/libzigodot.so`/`.dylib`). Other build options are in
[build.md](build.md#options).

If the generator cannot run, edit the checkout in place: rename `.name` in
`build.zig.zon` with the fingerprint `zig build` suggests, and rename the entry
symbol in `src/entrypoint.zig` and `.entry_symbol` in `build.zig`. Point the
two scan configurations at your own modules, then install with
`zig build --prefix <bundle-root>`.

The tree separates generated ABI bindings, generated codegen, and the
hand-written layer, and a project can keep the full stack, the hand-written layer
without `Registry`, or only the raw bindings. Generated subtrees are never
edited; you own `build.zig`, the generator, and the remaining hand-written
files. Layer rules and dependency direction are in
[architecture.md](architecture.md#dependency-direction).

## Optional pieces

The example scaffold and template self-tests are starting points, not
requirements.

- To keep the default scaffold but drop the self-tests, remove the
  `build/tests.zig` import and its test steps, `-Dgodot_bin`, `src/godot/tests/`,
  `src/godot/bindings/tests.zig` with its `bindings.zig` hook, and `godot-test/`.
  Keep `src/godot/bindings/lazy.zig` (generated bindings import it) and
  `build/godot.zig` (`addBundle` is the bundle install path). See
  [build.md](build.md#tests).
- Generated bindings and codegen trees are ignored and never edited; rebuild
  them with `zig build gen`. Keep them ignored and generate first, or commit one
  verified tree and regenerate on Godot upgrades. See
  [build.md](build.md#generated-output-policy-for-a-template-copy).

## Tests

```powershell
zig build gen
zig build
zig build test
```

`zig build gen` runs bindgen, codegen, and the two example class-file scans.
`zig build` needs that step on a fresh checkout and installs the bundle.
`zig build test` runs `test-godot` (hand-written tests plus generated-module
analysis) and `test-bindings`. Optional live tests need a 4.8 executable:
`zig build test-godot-live -Dgodot_bin=/path/to/godot`; cross-target binaries
are analyzed but run only when the host can execute them. See
[build.md](build.md#tests) and
[build.md](build.md#live-godot-tests).

## Godot versions

The inputs in `gd_interface/` are ordinary files:

```text
gd_interface/gdextension_interface.h
gd_interface/gdextension_interface.json
gd_interface/extension_api.json
```

Replace all three from the same Godot version, then run `zig build gen` and the
tests. Generated output is not deleted automatically; remove the generated trees
first while keeping the hand-written `bindings.zig`, `lazy.zig`, `tests.zig`,
and builtin files. Set `compatibility_minimum` and the entrypoint version check
to the version you ship. The bundled JSON is 4.8 beta2 while the runtime ABI is
tested against 4.7+, so 4.8-only APIs require a 4.8 runtime. See
[build.md](build.md#godot-version-updates).

## Using only raw bindings

The raw ABI layer does not import `godot.zig`, `dispatcher.zig`,
`lifecycle.zig`, or the codegen tree. See
[bindings-only.md](bindings-only.md) for a minimal entry point and the
dispatcher and allocator caveats.

## Class-file scanning

Two optional class-file scans run in `zig build gen`; `zig build scan` runs
them alone. Both write file-stem aliases for `src` files containing
`pub const Extends =`:

- Runtime scan writes `src/example.runtime.gen.zig`: patterns `**/*.zig`;
  ignores `godot/**`, `**/*.gen.zig`, `*Editor*.zig`, `*Plugin.zig`.
- Editor scan writes `src/example.editor.gen.zig`: patterns
  `example/*Editor*.zig` and `example/*Plugin.zig`; ignores `godot/**` and
  `**/*.gen.zig`.

`src/entrypoint.zig` registers them separately: `example_runtime` through
`addClasses`, `example_editor` helper classes through `addEditorClasses`, and
its editor plugin through `addEditorPluginClasses`. The `godot/**` ignore exists
because codegen classes also declare `Extends`. The scans are example wiring in
`build.zig`; class naming, `ClassOptions.depth`, and group registration are in
[registration.md](registration.md#scanned-class-groups).

## Limits worth knowing

- Only the optional live tests run the extension in Godot; inspector rendering
  and hot reload still need a manual editor run.
- Extension-to-extension class inheritance is rejected for registered classes.
- A failed `InitCallback` cleans up only framework-initialized values: fields
  with a custom `.init` and `.deinit = .best_effort` get best-effort cleanup,
  while custom hooks and values created by init code are left alone. See
  [registration.md](registration.md#instance-lifecycle).
- Generated output is configuration-specific. Keep one generated tree per
  target pointer width and precision, or regenerate when switching.

## Documentation

- [README.md](README.md) is the index by task; [CONTEXT.md](../../CONTEXT.md)
  holds the project map and decisions.
- [architecture.md](architecture.md) covers layer rules and repository
  layout; [build.md](build.md) covers build steps, options, tests, and
  Godot version updates.
- Classes and registration: [registration.md](registration.md),
  [classdb.md](classdb.md), [annotations.md](annotations.md),
  and [properties.md](properties.md).
- Values and calls: [conversion.md](conversion.md),
  [ownership.md](ownership.md), [variants.md](variants.md),
  [collections.md](collections.md),
  [callables.md](callables.md), [signals.md](signals.md),
  and [virtuals.md](virtuals.md).
- [reflect.md](reflect.md), [style.md](style.md),
  [bindings-only.md](bindings-only.md), and
  [generator.md](../../generator/docs/more/generator.md) cover reflection, style, raw
  bindings, and generator internals.

## Building and template work

- [build.md](build.md) - steps, build options, the `addBundle` bundle and
  descriptor install layout (Zig's standard `--prefix`), generated-output and
  test layout (including the `test-compile-errors` probes), the optional live
  Godot tests, Godot version updates, and the `zig build template`
  project-generation step.
- [bindings-only.md](bindings-only.md) - using the raw ABI bindings without the
  hand-written layer.
- [architecture.md](architecture.md) - dependency direction, repository layout,
  ownership, layer boundaries, the public conversion query facade, the
  lazy-cache threading contract, and internal-module/test-access rules.

## Classes and registration

- [registration.md](registration.md) - `Registry`, class options (including
  editor-only and editor-plugin groups), lifecycle, and scanned class groups.
- [annotations.md](annotations.md) - opt-in class, field, type, and callback
  markers, the `MethodResult` wrapper, and the `property`/`constants`
  introspection submodules.
- [classdb.md](classdb.md) - class-level surfaces: signals, integer constants,
  methods (with the canonical result-ownership policy), property groups,
  inspector labels and revert callbacks, enum/bitfield hints, the two class
  modes (`is_virtual` as a tooling flag, `is_abstract` as the no-instance mode),
  and the two editor-only lists.
- [properties.md](properties.md) - `Property` fields backed by static ClassDB
  registration, generated accessors, indexed properties, ownership modes,
  property groups, enum/bitfield and container hints, wrapper-typed container
  properties, and cleanup.
- [virtuals.md](virtuals.md) - virtual metadata, callback behavior, and virtual
  result ownership.

## Values and calls

- [conversion.md](conversion.md) - the declared-type conversion model: direct
  support, `Conversion` marker capability hooks, borrowed engine forms, decode
  intents, copy vs transfer encoding, Variant vs ptrcall consequences, the
  read-only `godot.conversion` queries, and the call-surface argument rule.
- [ownership.md](ownership.md) - the `Ref`/`Owned`/borrowed ownership model,
  typed construction and create-instance handoff, and the retain/release
  primitives.
- [variants.md](variants.md) - `Variant` borrowed views, transfer constructors,
  conversion, and lifetime.
- [collections.md](collections.md) - typed `Array(T)`/`Dictionary(K, V)` builtin
  handles, their declared conversion type, view vs owning intents, ownership,
  and engine typing metadata.
- [callables.md](callables.md) - heap Zig closures and member-method targets
  created through the generated `Callable` constructors, handler/result rules,
  options, ownership, object targets, validity, and hot reload.
- [signals.md](signals.md) - signal declarations, registration, typed emit,
  instance-bound `godot.signal` handles, argument conversion, connect forms for
  hand-written markers and generated engine signals, and the erased `Connection`
  handle.

## Design and conventions

- [reflect.md](reflect.md) - reflection helpers and field defaults.
- [style.md](style.md) - project naming, comments, imports, formatting, the
  public-facade/internal-module rule, established exceptions, and test placement.

## Generator

Generator-internal documentation lives under
[generator/docs/more/](../../generator/docs/more/): start with
[generator.md](../../generator/docs/more/generator.md). The short overview is
[generator/README.md](../../generator/README.md). It is maintainer-facing;
users adapting a Godot version should use [build.md](build.md) first.
