# Generator

One host-side executable with two backends:

```text
generator bindgen ...   -> raw bindings
generator codegen ...   -> automatic-dispatch layer
```

`main.zig` parses the subcommand and dispatches; shared semantic code lives in
`model/`, and the bindgen and codegen renderers stay separate.

## Source layout

```text
generator/
  main.zig
  tests.zig
  model/
    api_options.zig
    builtin_names.zig
    cli.zig
    custom.zig
    defaults.zig
    docs.zig
    enum_emit.zig
    enum_utils.zig
    ExtensionApiJson.zig
    InterfaceJson.zig
    names.zig
    options.zig
    virtuals.zig
    resolver.zig
    result_init.zig
    types.zig
    abi.zig
  bindgen/
    custom/
    ...
  codegen/
    custom/
    ...
  docs/
    abi.md
    bindgen.md
    codegen.md
    status.md
```

The two customization trees are data consumed by the tool, not compiled source:

```text
generator/bindgen/custom/
generator/codegen/custom/
```

Both use the shared section parser in `model/custom.zig`. Sections are
placement-oriented: `file`, `artifact`, `extend`, and `replace`. `artifact` names
are collision-checked; bindgen also supports targeted `extend` sections that
append declarations inside a generated declaration or scope (including enum
bodies). Codegen templates use the same section grammar with a file-level
`@templates_for` target; bindgen templates support artifact additions only.

## Build integration

`build/generator.zig` owns `buildGenerator`, `runBindgen`, `runCodegen`, and
`buildAndRunTests`. The run helpers return their starting `*std.Build.Step.Run`
and do not take or mutate top-level steps; `build.zig` wires the codegen run
dependency onto bindgen and makes `gen` depend on codegen.

Generator run steps use inherited stdio so stderr diagnostics are not build
failures; only a non-zero exit code fails the step.

The executable and `translate-c` are built for the host; the translated header
module is built for the requested target, and bindgen output imports that
target-configured module instead of re-hosting the header. Cross-target installs
do not request a Windows PDB on non-Windows targets.

Root steps:

```text
zig build gen
zig build bindgen
zig build codegen
zig build test-generator
```

`gen` runs bindgen then codegen; `bindgen` and `codegen` stay independent
standalone steps, and `test-generator` runs the generator unit tests.

Default outputs:

```text
src/godot/bindings   # generated tree + hand-written bindings.zig/lazy.zig/tests.zig
src/godot
```

## Shared naming

[src/godot/naming.zig](../src/godot/naming.zig) is the single naming policy for
generator output and runtime reflection: `naming.zig` preserves generated
bindgen/codegen spelling, and `naming.godot` covers engine-facing method,
property, signal, constant and enum-variant names. Godot enum values are ALL_CAPS
engine constants; generated Zig enum variants stay snake_case. Generated classes
and builtins declare `GodotClassName`, which `StringName.fromType` uses exactly
and falls back to the short Zig type name only when it is absent.
`StringName.fromTypeName` is the explicit Pascal-case conversion helper.

The same `naming` module serves the host generator and the target `src/godot`,
inheriting target and optimize mode from each owning module. Use the convert
helpers rather than importing `casez` directly:
`naming.comptimeConvert(.godot, .method, name)`,
`naming.allocConvert(.zig, .type, allocator, name)`, or
`naming.writeConvert(writer, .zig, .type, name)`. Category-specific generator
writers (`writeMethod`, `writeConstant`, `writeTypeName`, etc.) let the naming
policy evolve without touching every emitter.

## Boundaries

- Bindgen writes generated binding trees but never generates or overwrites the
  hand-written `bindings.zig` module root, `lazy.zig` entry-point caches, or
  `tests.zig` test root.
- Codegen never overwrites `src/godot/bindings` or hand-written builtins.
- Codegen never generates `builtins/builtins.zig` for now.
- Generated dispatch code imports the hand-written `runtime.zig` as `runtime`
  (for `dispatcher()`, `dispatch()`, and `reflect`), never the `godot.zig` facade.
- Generated binding files resolve every engine entry point through the
  hand-written `bindings/lazy.zig` and declare no mutable entry-point caches:
  `lazy.MethodBind` for class methods, `lazy.BuiltinMethod`/`Constructor`/
  `Destructor`/`Operator` for builtin members, `lazy.UtilityFunction`, and
  `lazy.Singleton` aliases in `singletons.zig`. Imports are relative and
  conditional, and codegen singleton accessors delegate to those aliases rather
  than caching a second instance.
- Generated class files import the hand-written `construct.zig` (layer root) for
  the class-level `construct` alias, `ownership.zig` only for `constructLegacy`
  and `Ref`-typed engine-method results, and `enums.zig` for engine enum types.
  The `construct` and `ownership` cycles are deliberate: each helper imports the
  generated `classes` tree for post-initialize notification and `RefCounted`
  class types. Do not route them through the facade or `runtime.zig`, and do not
  move construction, lifecycle, or ownership policy into codegen.
- Generated class files import the hand-written `signal.zig` (relative to the
  class file) for engine-signal descriptors:
  `pub const <Signal> = signal.Signal("<engine_name>", .{ ... });` per engine
  class signal, inherited signals included. Descriptor policy stays in
  `signal.zig`; the generated side is data only, with no connect or emit policy
  or signal wrappers. Marker identity does not register generated engine signals;
  registration discovery only scans extension classes. The cycle is deliberate:
  `signal.zig` imports the generated `classes` tree. Contract:
  [docs/signals.md#generated-engine-signals](../docs/signals.md#generated-engine-signals).
- The generated `Callable` builtin is the one alias-only exception to
  "generated output owns no policy": its custom file
  (`codegen/custom/builtins/callable.zig`) emits only aliases to the hand-written
  `callable.zig`: `fromClosure`/`fromClosureWithObject`/`fromMemberMethod`/
  `fromMemberMethodWithObject`/`MemberContext`. `callable.zig` imports the
  builtins aggregate, so the edge is a deliberate file-level cycle; keep the
  generated side alias-only and add no other generated policy imports.
- Generated builtins expose `from<GodotClassName>(value)` copy constructors for
  every managed and packed builtin, used by the runtime to obtain another owned
  handle; do not drop them from generated output.
- No codegen-owned `auto.zig`.
- No codegen-owned registration layer.
- Bindgen and codegen emitters do not merge.
- Generated output is deterministic; no timestamps.
- Vararg conversion from actual Zig values to Variants is a library/caller
  concern: the library utility returns a tuple/array of codegen Variants,
  generated codegen wrappers convert each with `toBinding` into the binding
  Variant stack array, and bindgen assembles the final engine pointer array.
- The raw Variant borrow helper stays in the bindgen layer:
  `bindings.builtins.Variant.borrow(dispatcher, T, value)` takes pointers and
  returns a raw binding `Variant`. Generated code never uses the public codegen
  `Variant.Borrowed` view; the two `borrow` spellings name different layers.

## Start here

1. [abi.md](docs/abi.md): primitive, pointer/value, result, enum, default rules.
2. [bindgen.md](docs/bindgen.md): raw binding generation.
3. [codegen.md](docs/codegen.md): classes, generated builtins, utility, overlays.
4. [status.md](docs/status.md): implemented state and remaining gaps.
