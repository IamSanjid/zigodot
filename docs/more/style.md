# Style

Follow the official [Zig style guide](https://ziglang.org/documentation/master/#Style-Guide).
This page records the project-specific additions and established exceptions.
They apply to the durable hand-written layer, generator, and build helpers; game
code in a copied project may follow or replace them. Generated files are exempt.

## Names

- Functions and other callable values: `camelCase`. Types, type aliases, and
  callables whose return type is `type`: `TitleCase`. Everything else:
  `snake_case`.
- Accessor functions are noun/adjective `camelCase` with no `get`/`set` prefix:
  `signalName`, `ownerId`. Predicates start with `is`/`has`/`can`: `isNull`,
  `canBorrow`, following the Zig standard library. Engine-mirroring names keep
  the engine spelling (see the exceptions), and existing `get`-prefixed
  low-level handle helpers are grandfathered.
- Zero-field structs used as namespaces: `snake_case`.
- Files: `TitleCase` for files whose implicit struct has top-level fields
  (for example `Registry.zig`); `snake_case` otherwise. A file is a struct, so
  keep the type's fields at top level rather than nesting a same-named struct
  (see the Zig style guide's [Names](https://ziglang.org/documentation/master/#Names)
  section). Directories are `snake_case`.
- Do not add type names using catch-all words such as `Value`, `Data`,
  `Context`, `Manager`, `State`, `utils`, `misc`, or initials.
- Do not use underscore prefixes to fake privacy or metadata. Name fields by
  semantics and document invariants.

Established exceptions:

- Engine names and Godot ABI parameter names are kept as-is (`p_instance`,
  `_ready`, `_process`, generated engine class names such as
  `TextServerManager`).
- Engine callback builders keep the engine callback names they mirror:
  `CreateInstance`, `RecreateInstance`, `FreeInstance`, `Notification`,
  `PropertyCanRevert`, and `PropertyGetRevert`, named after the GDExtension
  callbacks they build (`create_instance_func`, `notification_func`, ...). They
  are functions, not types or callables returning a type, so the TitleCase
  exception is deliberate; ordinary functions stay `camelCase`.
- Generated bindings own their identifiers, including ABI padding fields
  (`_pad0`) and opaque payload fields (`_opaque`).
- `Variant.Data` is the engine payload layout, not a catch-all data type.
  Generator JSON unions named `Data` mirror their input schema.
- Scanner-generated namespace modules (`*.gen.zig`) own their file-stem alias
  names and header; if the optional scanner is kept, run `zig build scan`
  instead of editing them.

## Comments

Write comments the way the Zig standard library does: normally short, never
narrating code, as long as the contract requires. There is no line quota.

- `//!` module docs explain what the module is and the invariant or context a
  caller needs. Most are one to three lines; longer is correct when the module
  implements a nontrivial algorithm or owns a subtle lifetime/ABI contract (see
  `std/debug/Dwarf/SelfUnwinder.zig`).
- `///` declaration docs lead with a self-contained sentence and may run to
  several paragraphs when documenting an algorithm, security property, wire
  format, ownership rule, or error behavior; see `std/Io/Writer.zig` (`print`)
  and `std/testing.zig` (allocation-failure checks). Do not pad a simple
  declaration.
- Document only what the declaration cannot show: contracts, ownership, error
  behavior and side effects, preconditions, invariants, safety, performance, and
  deliberate oddities. Name and signature cover the rest.
- Do not document trivial `init`/`deinit`/`get`/`set`, well-named fields, or
  parameters. Private fields may be documented when their invariant is
  non-obvious, as stdlib does for `ArrayList.items`/`capacity` or
  `SelfUnwinder.pc`.
- Source comments and `docs/` must not repeat each other. Source owns the
  per-declaration contract; `docs/` owns cross-module design, lifecycle order,
  option tables, and rationale. Link instead of copying.
- Public `anytype` parameters document their accepted shape in the declaration
  comment. The field-list rule applies once, on the public `anytype` options/spec
  declaration itself: list every field and its expected type in a short fenced
  block or `-` lines; for another generic, state the accepted value or function
  shape. Ordinary methods, flags, and behavior contracts stay prose (one to three
  lines) and link the `docs/` table instead of repeating its rows. Examples and
  cross-module tables belong in `docs/` and are linked from the comment, not
  copied.
- Examples are rare. Use one when the call shape or format is otherwise unclear;
  complex reference documentation may use longer examples.
- Implementation comments explain why: an invariant, engine contract,
  workaround, or warning. One line is common, not mandatory.
- Avoid banner separators and commented-out code. Compile-only coverage gets one
  line: `// Compile-only coverage; analyzed on every build.` Headings and
  field-by-field sections inside doc comments are exceptional; reserve them for
  reference material with genuinely independent subsections.

Delete comments that restate code, and keep comments that prevent a future
reader from making a wrong assumption.

Generator source follows the same rule: comments state a contract, an engine
fact, or a warning. Generated output does not copy inherited docs; derived
sites carry one reference line, and comments from custom section or template
text are emitted verbatim.

## Imports

Imports belong at the bottom of the file, after declarations, in this order:

1. Standard library modules (`std`, `builtin`) and aliases derived from them.
2. Third-party modules: every import whose path does not end in `.zig`
   (`bindings`, `build_options`, `naming`, `casez`, `godot`) and aliases derived
   from them.
3. Local `.zig` modules, in this order: parent-directory paths (`../...`), then
   same-directory paths (`init.zig`, `./...`). Aliases derived from an import
   follow it immediately.
4. Public dependency re-exports that belong to the import block (not a facade's
   public API block), such as `dispatcher.zig`'s `Default`. Put them after the
   private imports, with no blank lines inside and ASCII-sorted by declaration
   name.

Separate the four groups with one blank line, never a blank line inside a group,
including between parent and local module imports. A private file-scope alias
that renames an imported declaration belongs to the import block: keep it
immediately after the import it derives from, never near its first use or among
module declarations. Examples: `const Object = classes.core.Object;` follows the
`classes` import, and `const Allocator = std.mem.Allocator;` follows `std`.
Function-local aliases stay local.

```zig
const std = @import("std");
const Allocator = std.mem.Allocator;

const bindings = @import("bindings");
const interface = bindings.interface;
const build_options = @import("build_options");
const naming = @import("naming");

const builtins = @import("../builtins/builtins.zig");
const registration = @import("../registration/registration.zig");
const constants = @import("constants.zig");
const marker_kind = @import("marker.zig");
```

`@import("builtin")` stays with the standard modules. Public re-exports such as
`pub const marker = @import("marker.zig");` stay in the public API block; they
are part of the module's exported surface, not private import aliases.

Only aggregator/facade modules group an import with its public re-exports:

```zig
const on_ready = @import("on_ready.zig");
pub const OnReady = on_ready.OnReady;
pub const initOnReadyFields = on_ready.initOnReadyFields;
pub const findOnReadyFieldNames = on_ready.findOnReadyFieldNames;
```

A directly re-exported submodule starts its own group with
`pub const name = @import("name.zig");`. Imports not used for a re-export group
(std, third-party, or unrelated parent modules) stay at the bottom under the
normal import rules.

## Comptime access

- Use direct access for statically known declarations and fields:
  `Marker.Engine`, `info.marker.toEngine`, `spec.engine`.
- `@hasDecl` is a guard for optional declarations; `@field` is only for names
  computed at comptime, such as declaration names or user-provided strings.
- Use `reflect` helpers instead of open-coding `@typeInfo` switches when the
  helper already exists.

## Public facade vs internal modules

`godot.zig` is the user API surface. Export the modules and declarations user
code is meant to call: `annotations`, `ownership`, `collections`, `abi`,
`registration`, codegen types, dispatcher and lifecycle entry points, and the
`conversion` read-only query facade. Implementation modules stay internal: the
conversion operations, `ptrcall.zig`, the shared call adapters in `call.zig`,
caches, and the property/registration helpers behind a surface are imported by
the hand-written modules, not re-exported by the facade.

- Put a rule in the layer that owns it instead of exposing or duplicating it.
  Declared-type support and value conversion belong to the conversion layer,
  whose read-only queries are the one public exception; call argument policy and
  diagnostics to the call adapters in `call.zig`; canonical ABI layout to
  `abi.zig`; object-slot reference rules to `ptrcall.zig`; and the Variant call
  skeleton and method ptrcall orchestration to those same call adapters.
- Delivered docs describe user-facing surfaces and the conversion model; they do
  not present internal functions, caches, or private primitives as API. Use a
  concept name ("the conversion layer", "the Variant path", "the ptrcall path")
  and link the owning page.

## Tests

- Tests mirror the module layout under `src/godot/tests/`. `src/godot/tests.zig`
  is the test root and imports `tests/all.zig`, which imports every test file;
  `zig build test-godot` builds and runs it, including the semantic analysis of
  the generated bindings/codegen in `src/godot/tests/classes.zig`.
- Bindings-module tests are the exception to the normal test layout:
  `src/godot/bindings/tests.zig` is the bindings test root, imported by the
  hand-written `bindings/bindings.zig` test hook, and `zig build test-bindings`
  builds and runs it. Keep the fake dispatchers and cache assertions for
  `lazy.zig` there; `lazy.zig` stays implementation-only.
- Normal hand-written tests under `src/godot/tests/` compile as part of the test
  module root (`src/godot/tests.zig`). Import the facade and implementation
  modules with relative paths (`../godot.zig`, `../../conversion.zig`); do not
  import the `godot` module. This keeps internal coverage direct without a
  test-only facade hook.
- Live tests under `src/godot/tests/live/` are a separate dynamic-library source
  tree for the optional `zig build test-godot-live*` steps; `tests/all.zig` does
  not import it. They model an external extension, so they import the hand-written
  layer through the public `godot` module only, never its internals; each fixture
  class lives in its own sibling `.zig` file. The committed `godot-test/`
  project layout, suite list, and run markers are in
  [build.md](build.md#live-godot-tests).
- Generated-layer analysis may also use the `bindings` module.
- `src/godot/tests/compile_errors/` holds standalone test roots that must fail
  to compile. Each pins one diagnostic and is compiled by
  `zig build test-compile-errors` with `std.Build.Step.Compile.expect_errors`;
  `tests/all.zig` does not import them and they produce nothing to run. Rewording
  a pinned diagnostic means updating its `// @expect ...` first line together
  with the implementation (see [build.md](build.md#compile-failure-probes)).
- Adding a game-process live test means: add the fixture class file, register it
  in `entrypoint.zig`, add a GDScript suite under
  `godot-test/runtime/tests/`, and add that suite to `SUITES`. Removing it means
  removing those four references. An editor-mode fixture instead adds the class
  and its `addEditorPluginClasses` (or `addEditorClasses`) group in
  `entrypoint.zig`, plus its assertions in the fixture itself (no GDScript
  runner); the build step gates on its `EDITOR TESTS PASSED` stderr marker.
  Never add live fixtures to `tests/all.zig`.
- Hand-written implementation modules stay test-free: no `test "..."` blocks,
  coverage fixtures, or `comptimeSelfCheck` under `src/godot/` outside `tests/`.
  Tests own those checks; the bindings test root above is the only test hook.
- Test files are hand-written and committed. Generated output is ignored and is
  never edited to make a test pass.
- Generator tests mirror the concern-level layout under `generator/tests/`;
  `generator/tests.zig` aggregates those concern files and the production
  modules with inline tests, and `zig build test-gen` builds and runs the
  suite. Generator import layers are
  not tested there: the import-graph check is a local maintainer tool under
  `.notes/layer-check/` (run manually from the repository root with
  `zig run .notes/layer-check/layer_check.zig`), not a build step, because
  a runtime walk inside a test can pass from cache. The plan projection and
  verification tests live in
  `tests/{bindgen,codegen}_plan_{build,verify}.zig`.

## Formatting

- Four-space indentation.
- Opening braces on the same line unless wrapping requires otherwise.
- Lists longer than two entries go one item per line with a trailing comma.
- Aim for 100 columns; use common sense for diagnostics and generated code.
- Run `zig fmt` on hand-written files.
