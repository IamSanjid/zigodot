# zigodot: Godot 4 GDExtension template in Zig

This repository is a clone-first template: copy or fork it into your Godot
project and edit `build.zig`, the generator, and the hand-written runtime in
place. There is no `zig fetch` step, so the project owns its entire source
tree. The package seed is `zigodot` and the example export is `zigodot_init`;
`zig build template` rewrites both in the generated copy.

## Requirements

- Zig satisfying `minimum_zig_version` in `build.zig.zon`.
- Godot 4.7 or newer. The runtime ABI is developed and tested against 4.7; the
  bundled `extension_api.json` identifies itself as 4.8 beta2.
- The `build.zig.zon` dependencies (`translate-c`, `casez`, `zlob`), fetched by
  Zig from their URLs and hashes on first build. There are no submodules and no
  `vendor/` trees.
- A Godot 4.8 executable for the optional live steps (`test-godot-live*`),
  passed with `-Dgodot_bin` or found on PATH. The committed
  `godot-test/runtime/` and `godot-test/editor/` projects target 4.8.
- A Godot project that loads the built shared library through a `.gdextension`
  file.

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
[docs/build.md](docs/build.md#project-generation).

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
[docs/build.md](docs/build.md#options).

If the generator cannot run, edit the checkout in place: rename `.name` in
`build.zig.zon` with the fingerprint `zig build` suggests, and rename the entry
symbol in `src/entrypoint.zig` and `.entry_symbol` in `build.zig`. Point the
two scan configurations at your own modules, then install with
`zig build --prefix <bundle-root>`.

The tree separates generated ABI bindings, generated codegen, and the
hand-written runtime, and a project can keep the full stack, the runtime without
`Registry`, or only the raw bindings. Generated subtrees are never edited; you
own `build.zig`, the generator, and the remaining runtime files. Layer rules and
dependency direction are in
[docs/architecture.md](docs/architecture.md#dependency-direction).

## Optional pieces

The example scaffold and template self-tests are starting points, not
requirements.

- To keep the default scaffold but drop the self-tests, remove the
  `build/tests.zig` import and its test steps, `-Dgodot_bin`, `src/godot/tests/`,
  `src/godot/bindings/tests.zig` with its `bindings.zig` hook, and `godot-test/`.
  Keep `src/godot/bindings/lazy.zig` (generated bindings import it) and
  `build/godot.zig` (`addBundle` is the bundle install path). See
  [docs/build.md](docs/build.md#tests).
- Generated bindings and codegen trees are ignored and never edited; rebuild
  them with `zig build gen`. Keep them ignored and generate first, or commit one
  verified tree and regenerate on Godot upgrades. See
  [docs/build.md](docs/build.md#generated-output-policy-for-a-template-copy).

## Tests

```powershell
zig build gen
zig build
zig build test
```

`zig build gen` runs bindgen, codegen, and the two example class-file scans.
`zig build` needs that step on a fresh checkout and installs the bundle.
`zig build test` runs `test-godot` (runtime tests plus generated-module
analysis) and `test-bindings`. Optional live tests need a 4.8 executable:
`zig build test-godot-live -Dgodot_bin=/path/to/godot`; cross-target binaries
are analyzed but run only when the host can execute them. See
[docs/build.md](docs/build.md#tests) and
[docs/build.md](docs/build.md#live-godot-tests).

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
[docs/build.md](docs/build.md#godot-version-updates).

## Using only raw bindings

The raw ABI layer does not import `godot.zig` or `runtime.zig`. See
[docs/bindings-only.md](docs/bindings-only.md) for a minimal entry point and the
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
[docs/registration.md](docs/registration.md#scanned-class-groups).

## Limits worth knowing

- Only the optional live tests run the extension in Godot; inspector rendering
  and hot reload still need a manual editor run.
- Extension-to-extension class inheritance is rejected for registered classes.
- A failed `InitCallback` cleans up only framework-initialized values: fields
  with a custom `.init` and `.deinit = .best_effort` get best-effort cleanup,
  while custom hooks and values created by init code are left alone. See
  [docs/registration.md](docs/registration.md#instance-lifecycle).
- Generated output is configuration-specific. Keep one generated tree per
  target pointer width and precision, or regenerate when switching.

## Documentation

- [docs/README.md](docs/README.md) is the index by task; [CONTEXT.md](CONTEXT.md)
  holds the project map and decisions.
- [docs/architecture.md](docs/architecture.md) covers layer rules and repository
  layout; [docs/build.md](docs/build.md) covers build steps, options, tests, and
  Godot version updates.
- Classes and registration: [docs/registration.md](docs/registration.md),
  [docs/classdb.md](docs/classdb.md), [docs/annotations.md](docs/annotations.md),
  and [docs/properties.md](docs/properties.md).
- Values and calls: [docs/conversion.md](docs/conversion.md),
  [docs/ownership.md](docs/ownership.md), [docs/variants.md](docs/variants.md),
  [docs/collections.md](docs/collections.md),
  [docs/callables.md](docs/callables.md), [docs/signals.md](docs/signals.md),
  and [docs/virtuals.md](docs/virtuals.md).
- [docs/reflect.md](docs/reflect.md), [docs/style.md](docs/style.md),
  [docs/bindings-only.md](docs/bindings-only.md), and
  [generator/CONTEXT.md](generator/CONTEXT.md) cover reflection, style, raw
  bindings, and generator internals.
