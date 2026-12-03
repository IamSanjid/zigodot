# Documentation map

Start with the repository [README](../README.md) and [CONTEXT](../CONTEXT.md),
then pick a page by task. The pages below describe the implemented runtime and
build wiring: registration, properties and hints, methods and virtuals,
constants, abstract and editor-only classes, typed conversion and containers,
callables, and typed signal connect.

## Building and template work

- [build.md](build.md) - steps, build options, the `addBundle` bundle and
  descriptor install layout (Zig's standard `--prefix`), generated-output and
  test layout (including the `test-compile-errors` probes), the optional live
  Godot tests, Godot version updates, and the `zig build template`
  project-generation step.
- [bindings-only.md](bindings-only.md) - using the raw ABI bindings without the
  runtime layer.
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
  argument conversion, connect forms for hand-written markers and generated
  engine signals, and the erased `Connection` handle.

## Design and conventions

- [reflect.md](reflect.md) - reflection helpers and field defaults.
- [style.md](style.md) - project naming, comments, imports, formatting, the
  public-facade/internal-module rule, established exceptions, and test placement.

## Generator

Generator-internal documentation lives in
[generator/CONTEXT.md](../generator/CONTEXT.md) and
[generator/docs/](../generator/docs/). It is maintainer-facing; users adapting a
Godot version should use [build.md](build.md) first.
