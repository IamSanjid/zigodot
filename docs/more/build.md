# Build and template wiring

`build.zig` serves both this project and consumers that depend on the package.
This page documents the contract for a cloned template, package dependency use,
and the `zig build template` project-generation step.

Generator internals are documented in
[generator.md](../../generator/docs/more/generator.md); this page covers the
build contract.

## Design rules

- Generation is replaceable and its output stays out of hand edits and the
  durable source layer. `zig build` generates cached bindgen/codegen trees on
  demand from the declared inputs and stages only durable files plus that
  generated output; `zig build gen` is the explicit source-tree route, writing
  the generated trees at the `-Dbindgen_output_dir`/`-Dcodegen_output_dir`
  output directories. Its generated-tree check validates the source tree, so a
  stale source tree does not gate package/module builds by design.
- The repository layer roots are fixed constants in `build.zig`: bindgen at
  `src/bindings` and codegen at `src`. Package/module builds stage
  durable files from those fixed roots and overlay each backend's generated
  output in the cache; the bindgen layer root is independent of the codegen
  root. `-Dbindgen_output_dir` and `-Dcodegen_output_dir` control only the
  manual `zig build bindgen`/`codegen`/`gen` source-tree route and never move
  the staged module layers or their tests.
- Module wiring lives in `build.zig`: it creates the `godot`, `bindings`,
  `naming`, and `build_options` modules from the staged bindgen/codegen
  `LazyPath`s and the repository layer roots, and owns every step. The cached
  route declares the generator runs with `output = .declared_dir`,
  `stdio = .silent`, stages durable files from the fixed layer roots plus the
  generated output, and builds `bindings` from the staged `bindings.zig` and
  `godot` from the staged `godot.zig`. `-Dbindgen_output_dir`/
  `-Dcodegen_output_dir` never move those staged modules or their tests.
- `build/generator.zig` covers only generator concerns: building the host
  generator, `runBindgen`/`runCodegen` in source-tree and declared-dir modes,
  content-tracked JSON/custom-root inputs, durable-only layer staging
  (`stageBindgenLayer`/`stageCodegenLayer`), generator tests, and the
  generated-tree check. Layer roots are package-relative `[]const u8` strings
  resolved against `b.root()`, and custom roots are fixed per backend
  (`generator/bindgen/custom`, `generator/codegen/custom`), also resolved
  against `b.root()`; `cwd` and JSON inputs are caller-supplied `LazyPath`s.
  It creates no project modules or named steps and publishes no handles.
- Repository-only steps stay behind root-package gates (`b.package.isRoot()`
  in `build.zig`): every package build registers the `godot` and
  `godot-bindings` modules with `b.addModule`, creates the private `naming` and
  `build_options` modules with `b.createModule`/`addOptions().createModule()`,
  publishes `zlob` on the package module table via
  `b.package.modules.put(b.graph.arena, "zlob", zlob)`, and sets up the
  generator/staging steps they depend on; repository builds additionally own
  the source-tree `bindgen`/`codegen`/`gen` runs and generated-tree check,
  `scan`, `template`, the example library/install, and the `test-*` steps.
  Generated projects and other consumers wire their own `build.zig` and call
  the exported helpers directly.
- A template copy includes the durable generator inputs and layer sources but
  not generated output; a generated project's `build.zig` uses the source-tree
  route, so `zig build gen` produces the sources in the copy. `build.zig.zon`
  dependencies are fetched by Zig, with no vendored dependencies or submodules.
- The extension bundle is build output, not template output: `addBundle` in
  `build/godot.zig` installs the library and renders/installs the `.gdextension`
  descriptor from `build/templates/.gdextension`; the template generator writes
  no descriptor.

## Steps

| Step | Writes | Notes |
|---|---|---|
| `zig build` | install prefix (`zig-out` by default) | Generates cached bindgen/codegen trees on demand from the declared inputs and stages them with durable layer files; no source-tree `zig build gen` is needed for bindings/codegen. The repository checkout's package example imports the two gitignored scan namespaces, so a fresh checkout runs `zig build scan` (or `zig build gen`) once before `zig build`. A generated project copy starts without generated output: run `zig build gen` first; the default template's single runtime scan writes `src/runtime_classes.gen.zig` (empty until classes are added), while `-Dlevel=minimal` has no scan or registration, and both levels omit the package example. Installs the extension bundle through `godot_build.addBundle` (the root `build.zig` attaches the returned step): `<prefix>/<library>.gdextension` at the prefix root plus the dynamic library in `<prefix>/bin` on Windows (DLL and PDB) or `<prefix>/lib` otherwise (macOS, Linux, wasm32). Pass Zig's standard `--prefix` to choose the bundle root. |
| `zig build template` | the `-Doutdir` tree | Generates a new project copy from this checkout: copies `build/`, `gd_interface/`, `generator/`, and the core tree (this checkout's `src/` is written as `src/godot/`; a legacy checkout's `src/godot/` is copied as-is), writes the root template files, the template's own `src/entrypoint.zig` and `.gitignore`, writes no `.gdextension`, and never copies generated output or the package example `example/`. See [Project generation](#project-generation). |
| `zig build gen` | bindgen + codegen output + configured class-file namespaces | Explicit source-tree generation route; uses `bindgen_output_dir`/`codegen_output_dir`. Also runs the post-generation check: the persisted ownership manifests must match the plans and the generated trees. |
| `zig build bindgen` | raw generated bindings | Manual source-tree bindgen only; uses `bindgen_output_dir`. |
| `zig build codegen` | codegen output | Manual source-tree codegen only (no bindgen); uses `codegen_output_dir`. `zig build gen` runs both backends. |
| `zig build scan` | configured class-file namespaces | The repository checkout's package example has two scans in `build.zig`; the default template has one generic runtime scan writing `src/runtime_classes.gen.zig`; `minimal` has none. Needed once on a fresh checkout or default copy before `zig build`. |
| `zig build test-gen` | generator test binary | Host-side generator tests. Pass `-Dtest-filter=<text>` to run matching tests only. |
| `zig build test-bindings` | bindings test binary | Hand-written bindings-layer tests: `src/bindings/tests.zig` is the test root (imported by the hand-written `bindings.zig` hook) and covers the atomic lazy entry-point helpers in `lazy.zig`. It builds the staged bindings module (cached bindgen output over durable layer files) without running source-tree generation. Kept separate from `test-godot` because the bindings module is a separate Zig module. The action is built by `build/tests.zig`. |
| `zig build test-godot` | test binary | Hand-written layer tests: builds and runs the staged `tests.zig` (the durable copy from `src`, which imports `tests/all.zig`) against the staged generated modules; no source-tree generation runs. The action is built by `build/tests.zig`. |
| `zig build test-compile-errors` | nothing (analysis only) | Compiles one probe root per pinned diagnostic under `src/tests/compile_errors/` with `expect_errors`; passes only when the expected text matches. Step defined in `build.zig`; probes built by `build/tests.zig`. |
| `zig build test-godot-live-runtime` | `godot-test/runtime/lib` | Optional game-process live smoke test. Uses `-Dgodot_bin` or searches PATH, requires the host target, builds a separate dynamic library, installs it into the ignored `godot-test/runtime/lib/`, seeds the ignored `godot-test/runtime/.godot/extension_list.cfg`, then runs the `godot-test/runtime/` GDScript suites headlessly and requires the `LIVE TESTS PASSED` stderr marker and exit code 0. Not part of `test`; step defined in `build.zig`, action built by `build/tests.zig`. |
| `zig build test-godot-live-editor` | `godot-test/editor/lib` | Optional editor-mode live test, independent of the runtime step: the same built library installed into the ignored `godot-test/editor/lib/`, with that project's ignored `.godot/extension_list.cfg` seeded, run in a headless editor and requiring the `EDITOR TESTS PASSED` stderr marker and exit code 0. Not part of `test`; step defined in `build.zig`, action built by `build/tests.zig`. |
| `zig build test-godot-live` | both live projects | Both halves, each in its own committed project: the game-process suites in `godot-test/runtime/` plus the headless-editor plugin test in `godot-test/editor/`. The projects are independent (each run writes only its own `.godot/` and `lib/`), so the two runs are concurrent rather than serialized. |
| `zig build test` | test binary | Project test step: depends on `test-godot` and `test-bindings`. Template self-tests are separate named steps and are never attached to it. |

Generator run state (the run lock and ownership manifest) lives under the Zig
global cache root, not a local cache directory, so builds with different
`--cache-dir` values share one lock and manifest per output root. Source-tree
runs stage beside the output root so commit renames stay on one filesystem; it
never appears in the project tree. The cached build path stages durable files
from the fixed repository layer roots plus the cached generator outputs in a
`WriteFile` step under the local cache, excluding generator-owned units so
removed output cannot reappear from stale source files. `zig build gen` also
runs the manifest check.

## Tests

Test layout and roots are in [style.md](style.md#tests). The build-side contract
is that `zig build test` depends on `test-godot` and `test-bindings`;
`test-gen` is the template-only generator suite, and
`test-compile-errors` plus the three `test-godot-live*` steps are opt-in
template self-tests that `test` and `test-godot` never depend on. The staged tree
contains the durable `tests.zig`/`tests/` copy from the fixed codegen layer
`src` plus codegen output, and the bindings module roots at the fixed
bindgen layer `src/bindings`; `-Dbindgen_output_dir`/
`-Dcodegen_output_dir` do not affect the staged modules or their tests.
The test steps consume the same staged trees as `zig build` and do not run
source-tree generation.

The generator import-graph check is a local maintainer tool, not a build
step: from the repository root, run
`zig run .notes/layer-check/layer_check.zig` manually. It walks
`generator/` and checks every `@import` edge against the layer matrix in
`.notes/layer-check/layers_scan.zig`.

`build/tests.zig` builds the test actions: `godotTests`, `bindingsTests`,
`compileErrorProbes`, and `liveTests` (which returns the game-process and direct
editor run steps; each run depends only on its own project's install and
extension-cache seed). Step names, descriptions, and attachment stay in
`build.zig`, so the project controls its `test` graph. A project cloned from
the template drops template self-tests by:

1. deleting `const tests = @import("build/tests.zig");`;
2. deleting the `test_options` block and the `test-godot`, `test-bindings`,
   `test-compile-errors`, and `test-godot-live*` step blocks/calls;
3. removing `test_step.dependOn(test_godot_step)` and
   `test_step.dependOn(test_bindings_step)` while keeping the empty
   `b.step("test", ...)` for project tests;
4. deleting the `-Dgodot_bin` option (unused afterwards);
5. deleting `build/tests.zig`, `src/godot/tests/`, `godot-test/`, and
   `src/godot/bindings/tests.zig` with its `test` hook in `bindings.zig`.
   `build/godot.zig` stays: `addBundle` is the project's bundle install path;
   only the `addRun` callers disappear with the live steps.
   Keep `src/godot/bindings/lazy.zig`: generated binding files import it.

### Compile-failure probes

`src/tests/compile_errors/` holds standalone test roots, one per pinned
diagnostic. `zig build test-compile-errors` builds each with
`std.Build.Step.Compile.expect_errors`, which succeeds only when compilation
fails with the expected diagnostic text, so a deleted or reworded diagnostic
fails the build.

Discovery is by the probe's first line:

```zig
// @expect Method 'reset' returns void; remove the '.result' option.
```

Every `.zig` file under the directory whose first line starts with `// @expect `
is a probe; files without that first line are ignored. The expected text comes
from the probe itself, so adding one needs no edit to `build/tests.zig`.
Updating a diagnostic means updating its probe's first line and the
implementation together. That line may exceed the normal column guidance
because it is pinned diagnostic text.

The suite is 84 probes today: 17 `callable_*`, 11 `signal_connect_*`, 3
`engine_signal_connect_*`, and 53 others (including the two `editor_plugin_*`
option gates). Keep this breakdown in sync when adding a pinned diagnostic.

Probes are excluded from the test root and produce no artifact to run;
the directory README records the same contract. `zig build test` does not
include this step; run it directly or add it as a dependency in the
project-owning `build.zig`.

### Live Godot tests

`zig build test-godot-live -Dgodot_bin=/path/to/godot` loads the extension into
a real Godot process. `test-godot-live-runtime` runs the game-process GDScript
suites in `godot-test/runtime/`; `test-godot-live-editor` runs the
headless-editor plugin test in `godot-test/editor/`. The steps are opt-in and
separate from `test`/`test-godot`; they live in `build/tests.zig` and
`build.zig` and disappear with the other template self-tests.

Run one half directly, or both:

```console
zig build test-godot-live-runtime -Dgodot_bin=/path/to/godot
zig build test-godot-live-editor -Dgodot_bin=/path/to/godot
zig build test-godot-live -Dgodot_bin=/path/to/godot
```

- The steps are host-only: `-Dtarget` must match the build host's OS and CPU
  architecture because a local Godot process loads the built library. A
  cross-target request fails with a diagnostic.
- They build a dynamic library named `test_extension` from
  `src/tests/live/entrypoint.zig`. That file only exports the entry symbol
  and registers fixture classes; `live_node.zig`, `live_methods.zig`,
  `live_abstract.zig`, `live_owned_node.zig`, `live_typed_node.zig`,
  `live_resource.zig`, `live_callable.zig`, `live_editor_plugin.zig`,
  `live_editor_only.zig`, `live_editor_dock.zig`, `live_editor_inspector.zig`,
  and the two `live_virtual_*_effect.zig` files hold them. The directory is a
  separate dynamic-library source tree and is not imported by the test root.
- The build installs the library into each project's gitignored `lib/`
  directory (`godot-test/runtime/lib/` and `godot-test/editor/lib/`, plus the
  PDB on Windows) and seeds each project's ignored
  `.godot/extension_list.cfg`, using artifact install overrides. Both
  destinations are relative to the default install prefix (`zig-out`), so run
  these steps with the default `--prefix`; no checked-in project file is
  rewritten. The library is built once and installed into both projects. These
  fixtures use their checked-in descriptor and custom install overrides, not
  the `addBundle` bundle layout.
- The projects are independent: `godot-test/runtime/` holds the game-process
  `project.godot`, `run_tests.gd`, the `tests/` suites, and a checked-in
  `test_extension.gdextension`; `godot-test/editor/` holds the editor-mode
  `project.godot`, its own `test_extension.gdextension`, and a `README.md` note
  for the editor run. Each run depends only on its own project's install and
  extension-cache seed, so `test-godot-live` attaches both runs directly; the
  projects write separate `.godot/` caches and the two runs are not ordered.
- They run, respectively:

  ```console
  godot --headless --path godot-test/runtime --script res://run_tests.gd
  godot --headless --editor --path godot-test/editor --quit-after 60
  ```

- Each project is a committed minimal Godot 4.8 project with its own
  `project.godot` and a checked-in `test_extension.gdextension` with
  `entry_symbol = "test_extension_init"` and `lib/...` paths. Use a matching
  Godot 4.8 executable (verified against Godot 4.8 stable).
  `godot-test/runtime/.godot/`, `godot-test/runtime/lib/`,
  `godot-test/editor/.godot/`, and `godot-test/editor/lib/` are gitignored.
- Non-editor Godot discovers GDExtensions only through a project's
  `.godot/extension_list.cfg`; `--script` does not scan the project. The live
  build seeds that ignored file in both projects, so a fresh checkout works
  without opening the editor once.
- `godot-test/runtime/run_tests.gd` extends `SceneTree` and only loads the
  suites listed in its `SUITES` array, prints each failure as
  `LIVE TEST FAILED [suite]: message`, and sets the exit code. Suites extend
  `godot-test/runtime/tests/test_case.gd` and live directly under
  `godot-test/runtime/tests/`; add a suite by adding its script to `SUITES`.
- The live extension registers thirteen fixture classes: the eight ordinary
  fixtures below, the abstract class, the three editor-only helper classes, and
  the editor-plugin class. `LiveNode` (extends `Node`) has properties `health`
  (range hint `0,100`, `.revert = .default`), `label` (String, initial
  `"live"`), `mode` (enum hint with `Constants` labels and a custom `.revert`
  hook; `Mode { idle, running = 3 }`), and `state/label` (an explicit engine
  name), group `Live` with a `State` subgroup (`.prefix = "state/"`,
  `.depth = 2`), signals `pinged(health: int)` and `signaled(...)`, and the
  integer constants `MAX_HEALTH = 100` and the `Mode` enum (its `.labels` text
  reaches the property hint). `LiveMethods` (extends `Node`) declares instance,
  const, and static methods with explicit result modes: managed and packed
  results, a converter result, borrowed raw and owned `Ref(Resource)` results,
  explicit `.borrow` and default-wrapper `.take` results, `Variant`, a converter
  argument, and a borrowed typed-container argument. `LiveAbstract` is the
  no-instance class (a static method, a signal, and a constant). The editor-only
  helpers are registered with `addEditorClasses` and never added by the lifecycle:
  `LiveEditorOnly` extends `Node`, `LiveEditorDock` extends `Control`, and
  `LiveEditorInspector` extends `EditorInspectorPlugin` with only `_canHandle`,
  which claims nothing. Only the editor step registers them. `LiveEditorPlugin`
  extends `EditorPlugin`, owns an `Owned(LiveEditorDock)` dock and a
  `Ref(LiveEditorInspector)` inspector, constructs and adds both in
  `_enter_tree` (checking the dock is parented into the editor), and removes and
  releases both in `_exit_tree`; only the editor step instantiates it.
  `LiveCallable` (extends `Node`) declares `pinged(value: i32)` and returns
  closure/member callables (object binding, object-scoped and custom validity,
  cleanup, custom identity, the `callable_custom_get_userdata` token lookup) and
  exercises the typed `Signal.connect` forms: opaque borrowed/owning callables,
  the closure and member object-less forms, the closure `.object` path, the
  `connectMemberFunctionWithObject` path, one-shot, reference-counted,
  append-source, reference-counted one-shot (cancel, consumed, and
  fungible-unit paths), the `persist` hint, owner-death release, and an
  owned-connect failure path, plus generated engine-signal connects and typed
  emit inside a `SceneTree`. `LiveTypedNode` has wrapper-typed container and
  owned-`Ref` properties with auto-derived hints; `LiveOwnedNode` exercises
  `Owned` deinit/take plus storage-only and exported indexed properties;
  `LiveResource` is the object element class; `LiveVirtualTakeEffect`/
  `LiveVirtualBorrowEffect` override `AudioEffect._instantiate` with
  `MethodResult(Ref(AudioEffectInstance))` `.take`/`.borrow`.
- The game-process GDScript suites check class existence and instancing,
  property metadata (group/subgroup prefix and depth hint strings, labeled enum
  hints, and `property_can_revert`/`property_get_revert`) and set/get
  round-trips (container, `Ref`, and indexed paths plus direct
  indexed-accessor calls), signal metadata and delivery, method metadata and
  calls on both paths (result modes, const/static, rejected-call errors), the
  abstract class's non-instantiable static surface, callables (closures, member
  methods, validity, identity, userdata lookup), the typed `Signal.connect`
  forms with delivery/disconnect/release including the persist, one-shot,
  reference-counted (`isConnected` on pending/consumed/surviving units, and the
  reference one-shot fungible units), append-source, owned-connect failure, and
  owner-death paths, generated engine-signal connects and typed emit, the
  virtual `_instantiate` results, and the `Owned` outcomes. The editor step
  checks the editor surface from the Zig fixture instead: the editor hint, the
  `EditorInterface` singleton, the class being in ClassDB and deriving from
  `EditorPlugin`, the plugin entering the tree (`EDITOR TESTS PASSED` stderr
  marker, exit code 0), the three editor-only helpers being in ClassDB with
  `LiveEditorOnly` not deriving from `EditorPlugin`, the plugin constructing
  and installing the dock `Control` and the inspector plugin (the dock is
  parented into the editor), and the remove-and-release teardown
  (`EDITOR TESTS TEARDOWN PASSED`, informational). The game-process suite
  asserts the editor-only helper classes and the plugin class are absent. The
  live steps do not cover inspector property rendering, hot reload, gameplay
  paths, or editor UI behavior; those still need a manual engine or editor run.
  Like `zig build`, the live steps consume the cached staged codegen/bindings
  modules and generate them on demand; they do not require a source-tree
  `zig build gen`.

## Reusing `build/godot.zig`

`build/godot.zig` owns the reusable GDExtension bundle and Godot-process
helpers. The extension library remains an ordinary `b.addLibrary(...)` call:
`addBundle` does not wrap library creation, so `name`/`root_source_file`/
`imports`/`target`/`optimize`/`.linkage` stay with the standard build API.

`addBundle` installs a dynamic library and its descriptor as one bundle:

```zig
pub const BundleOptions = struct {
    entry_symbol: []const u8,       // written as the descriptor's entry_symbol
    compatibility_minimum: []const u8 = "4.7.2",
    reloadable: bool = true,
    descriptor_name: ?[]const u8 = null,           // defaults to the library name
    dest_dir: std.Build.Step.InstallArtifact.Options.Dir = .default,
    descriptor_dir: ?std.Build.InstallDir = .prefix, // null: install no descriptor
};

pub fn addBundle(b: *std.Build, library: *std.Build.Step.Compile, options: BundleOptions) *std.Build.Step;
```

- The library installs through `b.addInstallArtifact(library, .{ .dest_dir = options.dest_dir })`.
  With the default `dest_dir` that means Zig's standard rules: `bin/` on
  Windows (DLL with its PDB) and `lib/` otherwise (macOS, Linux, wasm32).
  `.disabled` installs no library and no descriptor.
- The descriptor installs as `<descriptor_name>.gdextension` (the library name
  by default) at `descriptor_dir` (the install-prefix root by default) through a
  standard install-file step. Its `[libraries]` entries always reference the
  library. `descriptor_dir = null` installs no descriptor, for a project that
  commits its own. Both `dest_dir` and `descriptor_dir` accept `custom` paths
  relative to the prefix; the prefix itself comes from `--prefix`.
- `addBundle` renders `build/templates/.gdextension` at configure time,
  substituting `${EntrySymbol}`, `${CompatibilityMinimum}`, `${Reloadable}`,
  `${LibraryName}`, and the `${BinDir}`/`${LibDir}` path prefixes. Those
  prefixes are the path from the descriptor to the library for each platform
  group: `bin/`/`lib/` for the default, `../bin/`-style when the descriptor
  lives elsewhere, and bare file names when they share a directory. Both
  destinations are relative to the prefix.
- `addBundle` returns the step to attach; it does not attach it itself. The
  caller uses `b.getInstallStep().dependOn(bundle)`. When both are enabled the
  returned descriptor step depends on the library install, so the single
  dependency installs both files. With `descriptor_dir = null` it returns the
  library-install step (no descriptor), and with `dest_dir = .disabled` it
  returns the library-install step that installs nothing. A non-dynamic library
  panics.

No project `-Dinstall_dir` exists: the default install location is Zig's
standard `--prefix` (`zig-out` by default), and `BundleOptions.dest_dir` and
`descriptor_dir` are the programmatic overrides for callers that need a
different layout inside that prefix. `zig build --prefix <bundle-root>`
produces:

```text
<bundle-root>/<LibraryName>.gdextension
<bundle-root>/bin/<LibraryName>.dll        Windows (PDB beside it)
<bundle-root>/lib/lib<LibraryName>.so      Linux
<bundle-root>/lib/lib<LibraryName>.dylib   macOS
<bundle-root>/lib/<LibraryName>.wasm       wasm32
```

The descriptor resolves those paths against its own directory, so the whole
bundle can be moved intact.

`addRun` accepts `godot_bin` (optional; PATH is searched when omitted),
`project_path`, `headless`, `editor`, `script`, `cwd`, and `extra_args`. It
returns `RunOrFail`: either the `*std.Build.Step.Run` or a
`*std.Build.Step.Fail` when no executable was resolved. `step()` is the
dependency target for both variants; `runStep()` returns the `Run` or null and
is for `Run`-only methods such as `expectStdErrMatch` and `expectExitCode`. A
missing executable fails the step with a diagnostic instead of panicking during
configuration.

The run step always sets `has_side_effects = true`: Godot writes the project
directory, so the step executes even when the rest of the build is cached.

```zig
const godot_build = @import("build/godot.zig");

const lib = b.addLibrary(.{
    .name = "my_extension",
    .root_module = b.createModule(.{
        .root_source_file = b.path("example/entrypoint.zig"),
        .imports = &.{.{ .name = "godot", .module = godot }},
        .target = target,
        .optimize = optimize,
    }),
    .linkage = .dynamic,
});

const bundle = godot_build.addBundle(b, lib, .{
    .entry_symbol = "my_extension_init",
});
// addBundle does not attach itself; one dependency installs both files because
// the descriptor step depends on the library install.
b.getInstallStep().dependOn(bundle);

const run = godot_build.addRun(b, .{
    .godot_bin = godot_bin,
    .project_path = ".",
    .headless = true,
    .script = "res://tests/run.gd",
    // Export example: .extra_args = &.{ "--export-release", "Linux/X11", "build/game.x86_64" },
});
run.step().dependOn(b.getInstallStep());
if (run.runStep()) |step| {
    step.expectStdErrMatch("TESTS PASSED");
    step.expectExitCode(0);
}

b.step("run-project", "Run the project headlessly").dependOn(run.step());
```

Attach the run step to any `b.step(...)`; `headless = false` launches the
project normally, and `editor = true` opens it in the editor. The helper does
not yet model export subcommands, but `extra_args` passes them through
unchanged. The root `build.zig` and both template `build.zig`s call
`addBundle`; the `test-godot-live*` steps call `addRun` and install their live
library with direct `addInstallArtifact` overrides rather than `addBundle`.
Generated projects choose the bundle root with `--prefix`.

## Using as a package dependency

A consumer's `build.zig` resolves the package and imports its modules:

```zig
const zigodot_dep = b.dependency("zigodot", .{
    .target = target,
    .optimize = optimize,
});
const godot = zigodot_dep.module("godot");
// zigodot_dep.module("godot-bindings") is also available.
```

The package build registers the `godot` and `godot-bindings` modules with
`b.addModule` and publishes its resolved `zlob` module on the package module
table, so `zigodot_dep.module("zlob")` works without declaring `zlob` in the
consumer's manifest. Repository-only steps (`gen`, `scan`, `template`, the
example library/install, and the `test-*` steps) are behind
`b.package.isRoot()` and are not defined in a consumer build.

`godot_build.addBundle` needs no dependency handle: it uses only `std` and the
embedded descriptor template. `class_files.scanAndGenerate` and
`template.gen` take an optional `.dependency = zigodot_dep` field; with it they
resolve `zlob` and the tool source from the dependency. With `null` they
resolve those assets in the calling root build (this checkout or a generated
copy); from another package `build/dependency.zig` panics with an actionable
message. `template.gen` also resolves `casez` from the calling build
(`b.dependency("casez", .{})`), so a consumer that calls it must declare
`casez` in its own manifest.

## Options

| Option | Default | Contract |
|---|---|---|
| `-Dtarget` | host | Godot library target. |
| `-Doptimize` | `Debug` | Zig optimize mode. |
| `-Dminimum_initialization_level` | `scene` | `core`, `servers`, `scene`, or `editor`. |
| `-Dinterface_header` | `gd_interface/gdextension_interface.h` | GDExtension header input. |
| `-Dinterface_json` | `gd_interface/gdextension_interface.json` | GDExtension interface JSON input. |
| `-Dextension_api_json` | `gd_interface/extension_api.json` | Godot extension API JSON input. |
| `-Dbuild_configuration` | target pointer width | `float_32`/`float_64`/`double_32`/`double_64` layout configuration. Must match the engine precision. |
| `-Dbindgen_output_dir` | `src/bindings` | Source-tree output directory for the manual `zig build bindgen`/`gen` route only; must contain the hand-written `bindings.zig` module root plus its `lazy.zig`/`tests.zig` support files. Package/module builds ignore this option and stage the fixed repository bindgen layer `src/bindings` under the cache. |
| `-Dcodegen_output_dir` | `src` | Source-tree output directory for the manual `zig build codegen`/`gen` route only; must contain `dispatcher.zig`, `godot.zig`, and `naming.zig` (plus the rest of the hand-written modules). Package/module builds ignore this option and stage the fixed repository codegen layer `src` (with the nested bindgen layer staged separately); `naming.zig` also comes from `src`. Generated code imports hand-written files at fixed relative depths; hand-written tests are separate under `src/tests/`. |
| `-Dinterface_import` | `godot_interface` | Module name generated bindings use for the translated interface. |
| `-Dmember_init` | `zero` | Initialization of generated extern struct members. |
| `-Dstrip_deprecation` | `false` | Strip deprecated interface/API members from generated output. |
| `-Dgodot_bin` | PATH search | Godot executable used only by the `test-godot-live*` steps; when omitted, `addRun` searches PATH for `godot`/`godot4` and fails the step if none is found. |
| `-Dtest-filter` | none | Only run generator tests matching this filter with `test-gen`. |
| `-Doutdir` | none; required by `zig build template` | Generated-project destination; must be empty or nonexistent. |
| `-Dname` | outdir basename | Generated project name; converted to snake_case (`NameIdent`) for the package name, entry symbol, and `.gdextension` filename. |
| `-Dlevel` | `default` | `default` or `minimal` template level; an unknown value fails configuration. |

The extension bundle installs at Zig's standard install prefix, not a project
option; pass `zig build --prefix <dir>` to choose it (see
[Reusing `build/godot.zig`](#reusing-buildgodotzig)). The root `build.zig` and
generated projects call `addBundle` with the defaults
(`compatibility_minimum = "4.7.2"`, `reloadable = true`); edit `build.zig` to
change them.

The generator runs declare both JSON inputs and every file under the configured custom and
template roots as content-tracked inputs and pass each backend custom root with
`--custom-root=`, so editing an input or a generation-affecting option
invalidates the cached stage automatically; the JSON options and helper path
arguments are `LazyPath` inputs supplied by the root build script. Bindings/codegen
do not require a source-tree `zig build gen` before the next `zig build`. Generated output is per target pointer width and builtin precision;
do not reuse a generated tree across different configurations.

## Generated output and copying

The defaults are:

```text
src/bindings/          generated raw ABI + hand-written bindings.zig/lazy.zig/tests.zig
src/classes/           generated class wrappers
src/builtins/generated/
src/utility/
src/constants.zig
src/enums.zig
src/native.zig
src/singletons.zig
example/runtime.gen.zig  generated runtime class namespace (package example)
example/editor.gen.zig   generated editor class namespace (package example)
```

The template generator uses the repository `.gitignore` as its copy filter and
writes the template's own `src/entrypoint.zig` and `.gitignore`; the package
example `example/` is outside the copied trees, so a
generated project starts without this output or the package example and keeps
the template's ignore rules. The default template's own scan writes
`src/runtime_classes.gen.zig`. See
[Generated-output policy for a template copy](#generated-output-policy-for-a-template-copy).

The repository has two fixed layer roots, not two arbitrary output folders.
Package/module builds always stage these roots; the `*_output_dir` options
select only where the manual source-tree generation route writes:

- `src/bindings` is the bindgen layer: the bindgen tree includes the
  hand-written `bindings.zig` module entry point and its `lazy.zig`/`tests.zig`
  support files. Generated binding files import `lazy.zig` relatively. Cached
  staging builds the bindings module from this layer's durable files plus
  cached bindgen output, independently of the codegen stage root.
- `src` is the codegen layer and the parent of the hand-written layer
  (`dispatcher.zig`, `lifecycle.zig`, `log.zig`, `godot.zig`, `naming.zig`,
  `abi.zig`, `ptrcall.zig`, `conversion.zig`, `signal.zig`, and the other
  hand-written modules), because generated imports are relative to that layout.
  Copying only the generated subtrees without the hand-written layer beside them
  is not safe: the internal conversion, ptrcall, and signal-core modules are
  part of that durable layer. Cached staging excludes generator-owned units
  before overlaying codegen output; the nested bindgen layer is not copied into
  the codegen stage.
- Hand-written tests are not part of either layer root; they are
  committed source under `src/tests/`. The bindings module's tests are the
  exception: they live at `src/bindings/tests.zig` beside the
  module they test.

The repository `.gitignore` knows only the fixed layer paths; overriding
`-Dbindgen_output_dir`/`-Dcodegen_output_dir` writes source-tree output outside
the ignored trees, and a project that changes its layer roots must update
`.gitignore` and the example scan config to match.
The example extension's Godot project lives outside this repository, and the
committed `godot-test/` projects are test fixtures, not your game project. Both
this checkout and a generated copy install through `addBundle`; descriptor
files are build output rendered at install time, not sources to edit (see
[Reusing `build/godot.zig`](#reusing-buildgodotzig)).

### Generated-output policy for a template copy

`zig build template` does not copy generated output, so a generated project
starts with the first policy below. A project copied another way should choose
one policy and document it:

- keep generated output out of version control. On a root checkout, `zig build`
  generates cached staged bindgen/codegen trees on demand from the declared
  inputs without writing source-tree output; the package example also imports
  the two gitignored scan namespaces, so a fresh checkout runs `zig build scan`
  (or `zig build gen`) once before `zig build`. A generated project copy (whose
  `build.zig` uses the source-tree route) runs `zig build gen` as the first
  build step; both levels omit the package example, and the default copy's one
  generic runtime scan writes `src/runtime_classes.gen.zig` (empty until classes
  are added) while `-Dlevel=minimal` has no scan, or
- commit the generated output for one verified target/configuration and
  regenerate explicitly when upgrading Godot.

Do not mix configurations in one committed tree.

## Godot version updates

Replace the three `gd_interface/` generator inputs (see the
`-Dinterface_header`, `-Dinterface_json`, and `-Dextension_api_json` options)
from the same Godot version, then run:

```console
zig build gen
zig build test-gen
zig build test-bindings
zig build test-godot
```

If you keep the live harness, finish with
`zig build test-godot-live -Dgodot_bin=/path/to/godot` on the host. Editing the
JSON inputs also invalidates the cached build stage directly; no prior
`zig build gen` is needed for that route.

Generation deletes generated files that the previous ownership manifest owned
and the new plan no longer contains, and prunes the directories that empty. It
never deletes hand-written files. When changing versions, remove the generated
subtrees first while preserving `src/bindings/bindings.zig`, `lazy.zig`,
`tests.zig`, and the hand-written builtin files, then regenerate. Update the
descriptor's `compatibility_minimum` and the entrypoint version check together
with the inputs you actually ship: the root `build.zig` and generated projects
call `addBundle` with the defaults (`4.7.2`, reloadable), so edit `build.zig`
to change them.

The bundled `extension_api.json` identifies itself as Godot 4.8 stable
(4.8.0); the runtime ABI is developed and tested against Godot 4.7 through 4.8
(the policy accepts that range and warns outside it). Generated APIs with a
`since` newer than the runtime you target are not automatically portable.

## Project generation

`zig build template` generates a new project tree from this checkout: it copies
the durable subtrees, writes the root project files, and rewrites the name,
identifiers, and entry symbol. The generator runs on the build host from
`build/tools/template_gen.zig`; the template text lives under
`build/templates/` and is embedded by `build/template.zig` together with the
repository `.gitignore` and `.gitattributes`.

The generator writes no `.gdextension`: a generated copy carries
`build/godot.zig` and the `build/templates/.gdextension` asset, and its
`build.zig` calls `addBundle` with `.entry_symbol = "<NameIdent>_init"` and
attaches the returned step, so the descriptor is rendered and installed when
the copy is built (see [Reusing `build/godot.zig`](#reusing-buildgodotzig)).

The recommended layout keeps the generated Zig tree under the Godot project and
installs the bundle outside it, for example at
`/path/to/godot-project/extensions/<name>/`:

```console
zig build template -Doutdir=/path/to/godot-project/zig -Dname=MyGame
cd /path/to/godot-project/zig
zig build gen
zig build --prefix ../extensions/my_game
```

The install prefix is the bundle root, so this produces:

```text
/path/to/godot-project/extensions/my_game/my_game.gdextension
/path/to/godot-project/extensions/my_game/bin/my_game.dll    Windows, PDB beside it
/path/to/godot-project/extensions/my_game/lib/libmy_game.so  Linux (libmy_game.dylib on macOS)
```

`<name>` is the generated library name (`NameIdent`, the snake_case package
name). Descriptor `[libraries]` paths are relative to the descriptor's own
directory, so the bundle can be moved or copied intact. A `.gdignore` in
`/path/to/godot-project/zig/` keeps Godot from importing the Zig tree; the
generator does not write one.

`-Dlevel=minimal` keeps only bindgen/codegen/gen and the bundle install:

```console
zig build template -Doutdir=/path/to/godot-project/zig -Dname=MyGame -Dlevel=minimal
```

A standalone tree outside a Godot project works the same way: pass any bundle
root to `--prefix` and load the descriptor from there.

Options:

| Option | Required | Contract |
|---|---|---|
| `-Doutdir` | yes | Destination directory. It must be empty or nonexistent; it is created recursively. Without it the step fails. |
| `-Dname` | no | Project name; defaults to the outdir basename. `${Name}` keeps the given spelling; `${NameIdent}` is the same name converted to snake_case for the package name, entry symbol, and the generated library/descriptor name. |
| `-Dlevel` | no | `default` (default) keeps the template's generic runtime scan/registration and test wiring; `minimal` keeps bindgen/codegen/gen and the bundle install only and also omits the generated project's `src/godot/tests/` and `src/godot/tests.zig`, supplied by this repository's `build.zig` as source-side `src/tests/` and `src/tests.zig` `extra_ignores`. Both levels never copy the package example `example/` (it is outside the copied trees). |

Descriptor placement is not a template option: the generated project passes
its library to `addBundle` with the defaults
(`compatibility_minimum = "4.7.2"`, `reloadable = true`) in its own
`build.zig`; edit that `build.zig` to change them. The bundle root is Zig's
standard `--prefix`. There is no `-Dinstall_dir`, `-Dgdextension_dir`,
descriptor-path, or outdir-parent flag.

Behavior:

1. It copies the repository-relative subtrees `build/`, `gd_interface/`,
   `generator/`, and the core tree (`src/` from a new-layout checkout, written
   to the copy as `src/godot/`; a legacy checkout's `src/godot/` is copied
   as-is), skipping paths matched by the repository `.gitignore` (caches,
   `zig-pkg/`, `zig-out/`, generated bindings/codegen trees, `*.gen.zig`). The
   package example `example/` is never copied (it is outside the copied trees).
2. It writes `README.md`, `build.zig`, `build.zig.zon`, the template's own
   `src/entrypoint.zig`, `.gitignore`, and `.gitattributes`, and no
   `.gdextension`. The written `.gitignore` is the template's own
   (`build/templates/.gitignore`), already in the `src/godot` layout. Template text substitutes `${Name}`, `${NameIdent}`,
   `${Fingerprint}`, and `${CurrentZigVersion}`, so every copy gets a fresh
   `.fingerprint`, package name, minimum Zig version, and `<NameIdent>_init`
   entry symbol. The copy's `build.zig` renders the descriptor at install time
   through `addBundle`.
3. The generated project starts from the template's own entrypoint and scan
   wiring, not this repository's package example. `default` writes the
   template's `build.zig` with one generic runtime scan writing
   `src/runtime_classes.gen.zig` (empty until the project adds classes), the
   entrypoint registering `runtime_classes`, and the template test wiring;
   `minimal` writes the minimal entrypoint and `build.zig` with
   bindgen/codegen/gen and the bundle install only, and also omits the generated
   project's `src/godot/tests/` and `src/godot/tests.zig`. The generic
   `build/template.zig` helper copies the core tree and writes its own
   `src/entrypoint.zig`; the package example `example/` is outside the copied
   trees. The minimal test ignores come from this repository's
   `build.zig` `extra_ignores` (`src/tests/` and `src/tests.zig` on the source
   side), so a generated copy's own template step passes
   only the helper defaults and its level-specific ignores.
4. The copy starts without generated output: run `zig build gen` and then
   `zig build --prefix <bundle-root>` in the `-Doutdir` copy. The default copy's
   scan writes an empty `src/runtime_classes.gen.zig` until you add classes. The
   copy keeps its own template step and build helpers, so it can generate
   another project.
Limits:

- `docs/`, `.notes/`, and the committed `godot-test/` fixture projects are not
  copied. `default` keeps the `test-godot-live*` step wiring, so add the
  fixture projects (or delete those steps) if you keep the live tests.
- The generator does not write a `.gdignore`; add one when the generated root
  lives inside a Godot project so Godot does not import the Zig tree.
- The descriptor is not a generated source file: there is nothing to edit or
  relocate in the copy. `build/templates/.gdextension` is a copied asset that
  `addBundle` renders per build, so changing the descriptor shape means editing
  that asset (root or generated copy), not adding a template option.
- Generating from a checkout that itself needs `zig build gen` is fine: the
  generated project is a fresh source tree and regenerates its own output.

Manual fallback (forking without the generator): copy the tree yourself after
`zig build gen`, keep the generator inputs, omit the package example
`example/` (which contains the repository entrypoint), and rewrite the package
name/fingerprint, the `.entry_symbol` passed to `godot_build.addBundle` in
`build.zig`, and the scan wiring for your own classes.
Install with `zig build --prefix <bundle-root>` so the descriptor is rendered
for the final library name. This is only needed if `zig build template` cannot
be run from the checkout.
