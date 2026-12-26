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
`-Dlevel=default` keeps the template's generic runtime scan/registration and test
wiring; `-Dlevel=minimal` keeps bindgen/codegen/gen and the bundle install only
and omits `src/godot/tests/` and `src/godot/tests.zig`. Both levels omit the
package example `example/` (it is outside the copied trees): generated projects
start from the template's own
`src/entrypoint.zig`, and the default copy's single scan writes
`src/runtime_classes.gen.zig` (empty until classes are added).

The copy contains the durable trees (`build/`, `gd_interface/`, `generator/`)
and the core tree under `src/godot/` (this checkout's `src/` is written to
`src/godot/`), plus new root files (`README.md`,
`build.zig`, `build.zig.zon`, the template's `src/entrypoint.zig`, `.gitignore`,
`.gitattributes`) with their own package name, fingerprint, and entry symbol.
The copy's `.gitignore` is the template's own, written for the `src/godot` layout.
The generator writes no `.gdextension`: the generated `build.zig` renders and
installs the descriptor at build time through `godot_build.addBundle`. Generated
bindings, codegen, and the package example `example/` are not copied;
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
`zig-out/zigodot_example.gdextension` and `zig-out/bin/zigodot_example.dll`
(or `zig-out/lib/libzigodot_example.so`/`.dylib`). Other build options are in
[build.md](build.md#options).

If the generator cannot run, edit the checkout in place: rename `.name` in
`build.zig.zon` with the fingerprint `zig build` suggests, rename the entry
symbol in `example/entrypoint.zig` and `.entry_symbol` in `build.zig`, drop or
replace the package example under `example/`, point the two scan
configurations at your own modules, and install with
`zig build --prefix <bundle-root>`.

The tree separates generated ABI bindings, generated codegen, and the
hand-written layer, and a project can keep the full stack, the hand-written layer
without `Registry`, or only the raw bindings. Generated subtrees are never
edited; you own `build.zig`, the generator, and the remaining hand-written
files. Layer rules and dependency direction are in
[architecture.md](architecture.md#dependency-direction).

## Optional pieces

The template self-tests are starting points, not requirements; the package
example under `example/` is repository-only and is never copied into
generated projects.

- To keep the default template but drop the self-tests, remove the
  `build/tests.zig` import and its test steps, `-Dgodot_bin`, `src/godot/tests/`,
  `src/godot/bindings/tests.zig` with its `bindings.zig` hook, and `godot-test/`.
  Keep `src/godot/bindings/lazy.zig` (generated bindings import it) and
  `build/godot.zig` (`addBundle` is the bundle install path). See
  [build.md](build.md#tests).
- Generated bindings and codegen trees are ignored and never edited; a root
  checkout's `zig build` generates cached staged trees on demand, while
  `zig build gen` writes the source-tree outputs. The repository's package
  example imports the gitignored scan namespaces, so a fresh checkout runs
  `zig build scan` (or `zig build gen`) once before `zig build`. A generated
  project copy runs `zig build gen` first; both template levels omit the package
  example, and the default copy's one generic scan writes
  `src/runtime_classes.gen.zig` (empty until classes are added), while
  `minimal` has no scan. Or commit one verified tree and regenerate on Godot
  upgrades. See
  [build.md](build.md#generated-output-policy-for-a-template-copy).

## Tests

```powershell
zig build scan
zig build
zig build test
```

`zig build` generates cached bindgen/codegen stages on demand and installs the
bundle; run `zig build scan` (or `zig build gen`) once on a fresh checkout for
the package example's class namespaces. `zig build gen` remains available
for source-tree generation and the two example class-file scans.
`zig build test` runs `test-godot` (hand-written tests plus generated-module
analysis) and `test-bindings`. Optional live tests need a 4.8 executable:
`zig build test-godot-live -Dgodot_bin=/path/to/godot`; cross-target binaries
are analyzed but run only when the host can execute them. See
[build.md](build.md#tests) and [build.md](build.md#live-godot-tests).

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
to the version you ship. The bundled JSON is Godot 4.8 stable (4.8.0) while the
runtime ABI is developed and tested against Godot 4.7 through 4.8 (the policy
accepts that range and warns outside it), so 4.8-only APIs require a 4.8
runtime. See
[build.md](build.md#godot-version-updates).

## Using only raw bindings

The raw ABI layer does not import `godot.zig`, `dispatcher.zig`,
`lifecycle.zig`, or the codegen tree. See
[bindings-only.md](bindings-only.md) for a minimal entry point and the
dispatcher and allocator caveats.

## Class-file scanning

An advanced pattern-scanning example in this repository checkout runs two
optional class-file scans in `zig build gen`; `zig build scan` runs them alone.
The scanner accepts glob patterns and ignores, so a project can extend it with
its own patterns: one scan collects runtime classes while excluding
editor/plugin naming, and a second selects editor helpers and plugins by
file-name pattern. Both write file-stem aliases for source files containing
`pub const Extends =`:

- Runtime scan writes `example/runtime.gen.zig`: patterns `**/*.zig`;
  ignores `**/*.gen.zig`, `*Editor*.zig`, `*Plugin.zig`.
- Editor scan writes `example/editor.gen.zig`: patterns `*Editor*.zig` and
  `*Plugin*.zig` over `example/`; ignores `**/*.gen.zig`.

The split is file-name based, not directory based: editor-only package example
classes live in the flat `example/` directory alongside the runtime classes.

`example/entrypoint.zig` registers them separately: `example_runtime` through
`addClasses`, `example_editor` helper classes through `addEditorClasses`, and
its editor plugin through `addEditorPluginClasses`. In the generated project's
generic scan, the `godot/**` ignore exists because codegen classes also declare
`Extends`; this checkout's example scans are rooted at `example/`, outside the
core tree. The scans are package example
wiring in `build.zig`; class naming, `ClassOptions.depth`, and group registration
are in [registration.md](registration.md#scanned-class-groups).

Generated projects never copy `example/`: the default template configures
one generic runtime scan writing `src/runtime_classes.gen.zig` over the
generated project's `src/` (ignoring `godot/**` and `**/*.gen.zig`); the module
is empty until the project adds classes. The minimal template has no scan.

When calling `class_files.scanAndGenerate` from another package, pass
`.dependency = <zigodot dependency>` so the helper resolves `zlob` and the
scanner source from the package (the package publishes `zlob` as
`dep.module("zlob")`); `null` only works in a root build that has the package's
build helpers (this checkout or a generated copy). See
[Using as a package dependency](build.md#using-as-a-package-dependency).

## Limits worth knowing

- Only the optional live tests run the extension in Godot; inspector rendering
  and hot reload still need a manual editor run.
- Extension-to-extension class inheritance is rejected for registered classes.
- A failed `InitCallback` has limited cleanup with documented leaks; see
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

- [build.md](build.md) - steps, build options, using the package as a
  dependency (`godot`, `godot-bindings`, and the published `zlob` module), the
  `addBundle` bundle and descriptor install layout (Zig's standard `--prefix`),
  generated-output and test layout (including the `test-compile-errors`
  probes), the optional live Godot tests, Godot version updates, and the
  `zig build template` project-generation step.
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
