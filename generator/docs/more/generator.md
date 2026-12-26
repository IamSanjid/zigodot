# Generator

One host-side executable with two backends:

```text
generator bindgen ...   -> raw bindings
generator codegen ...   -> automatic-dispatch layer
```

`main.zig` parses the subcommand and dispatches. Shared code lives in `input/`,
`model/`, `overlay/`, `emit/`, and `cli/`; the bindgen and codegen renderers stay
separate. Commands and build wiring are in
[build.md](../../../docs/more/build.md); the short overview is
[generator/README.md](../../README.md).

## Source layout

```text
generator/
  main.zig
  tests.zig              # test aggregator; tests/ holds concern-level tests
  artifact_set.zig       # planned artifact set and staged-set verification
  cache.zig              # generator state root: lock and manifest layout
  checks.zig             # zig build gen post-generation ownership check
  benchmark.zig          # opt-in --benchmark phase table
  diagnostics.zig        # structured diagnostics and bounded collector
  faults.zig             # deterministic fault injection for lifecycle tests
  manifest.zig           # persisted ownership manifest and stale deletion
  bindgen.zig            # bindgen namespace aggregator
  cli.zig                # CLI namespace aggregator
  codegen.zig            # codegen namespace aggregator
  emit.zig               # shared emitter namespace aggregator
  input.zig              # input namespace aggregator
  model.zig              # model namespace aggregator
  overlay.zig            # overlay namespace aggregator
  staging.zig            # run lock, staging tree, transactional commit
  README.md
  input/                 # JSON schemas and the only file-reading loaders
    ExtensionApiJson.zig
    InterfaceJson.zig
    load.zig
  model/                 # shared semantics, lowering, and plan vocabulary
    Api.zig              # header policy, catalog, resolver assembly
    abi.zig              # canonical ptrcall slots and public scalar types
    api_version.zig
    build_configuration.zig
    builtin_catalog.zig
    c_type.zig           # shared C type-name subset
    class_path.zig       # generated output-path vocabulary (classes, aggregators, utility, builtins)
    decl.zig             # declaration categories and emission order
    defaults.zig
    interface_types.zig  # gdextension_interface.json declaration lookup
    lowered.zig          # shared lowered declaration form (records)
    lowering.zig         # schema -> lowered form pipeline (lower)
    names.zig
    plan.zig             # backend-facing plan record types
    plan_build.zig       # shared plan projection
    primitive.zig        # canonical C primitive rows, builtin member types
    types.zig            # type-model namespace aggregator
    types/               # the Godot type model (see generator-types.md)
      coverage.zig
      hash.zig           # shared interner key hashing and string equality
      intern.zig
      pool.zig
      project.zig        # projected type uses (ProjectedTypeUse, project*TypeUse)
      ref.zig
      resolved.zig
      resolver.zig
      rules.zig
      semantic.zig
    verify.zig           # verification namespace aggregator
    verify/              # structural verification and shared plan checks
      class.zig          # class structure and method-exposure checks
      common.zig         # stage-neutral error and reporting vocabulary
      exposure.zig       # inherited-exposure and shared-argument checks
      lowered.zig        # structural verification of the lowered form
      plan.zig           # shared plan pool, type-use, and naming checks
  overlay/               # custom-section and template grammar
    custom.zig
    templates.zig
  emit/                  # shared text emitters and writer helpers
    aggregator.zig       # aggregator module scaffolding
    class_module.zig     # class aggregator modules
    defaults.zig
    dispatch.zig         # tag-driven declaration dispatch
    docs.zig
    imports.zig
    output.zig           # planned artifacts and manifest derivation
    property.zig         # Properties struct rendering
    stream.zig           # generated-file streaming writer and flush handling
    text.zig
    utility.zig          # utility generation and aggregator
    vararg.zig           # vararg wrapper binding bridge
    virtual.zig          # Virtual struct rendering
  cli/                   # option parsing and the input boundary
    api_options.zig
    cli.zig
    load.zig
  bindgen/
    run.zig              # setup: options, interface/API inputs, catalog, Api
    emit.zig             # output lifecycle: plans, staging, interface wrapper
    dispatch.zig         # tag-driven renderer dispatch
    plan.zig             # plan namespace aggregator
    plan/                # projection and verification, split by purpose
      result_init.zig    # result-init classification for projected type uses
      imports.zig        # import accounting and generated-path helpers
      build.zig          # build entry, non-class projection, and build/ namespace aggregator
      build/class.zig    # class-shell projection
      build/members.zig  # members, signatures, exposures
      build/defaults.zig # type-use and default projection
      verify.zig         # verify entry, structural pass, and verify/ namespace aggregator
      verify/facts.zig   # default and result-init fact checks
    interface_plan.zig   # interface.zig plan
    ...                  # category renderers (class, builtin, enum, ...)
    custom.zig           # loader for committed custom data
    templates.zig        # loader for committed template data
    custom/              # committed custom data
  codegen/
    run.zig              # setup: options, interface/API inputs, catalog, Api
    emit.zig             # output lifecycle: plans, validation, staging, artifacts
    dispatch.zig         # tag-driven renderer dispatch
    plan.zig             # plan namespace aggregator
    plan/                # same purpose split as bindgen
    ...                  # category renderers (class, builtin, artifacts, ...)
    custom.zig
    templates.zig
    custom/              # committed custom data
  tests/                 # concern-level integration tests
    api_facade.zig
    artifacts.zig
    bindgen_plan_build.zig
    bindgen_plan_verify.zig
    bindgen_validate.zig
    codegen_plan_build.zig
    codegen_plan_verify.zig
    inherited_property_payload.zig
    inherited_reference_lines.zig
    layers.zig           # renderer content bans
    lowered_cross_backend.zig
    shared_naming.zig
    version_policy.zig
    fixtures/            # golden generated outputs
  docs/                  # generator-internal design docs
```

## Pipeline

```text
input JSON
  -> model.Api          # validated header, builtin catalog, TypeResolver
  -> model/lowering.zig # one shared lowered declaration form per run (model/lowered.zig)
  -> verify/lowered.zig # structural checks against the semantic table
  -> backend plan       # projection resolves spellings/imports, then verifies
  -> artifact set       # sealed output paths derived before rendering
  -> tag dispatch       # dispatch.render walks Plan.declarations
  -> renderer           # renders planned facts, never resolves
  -> staged-set check   # every planned file exists, none extra or empty
  -> commit             # transactional tree swap plus ownership manifest
```

`model.Api.init` validates the schema header, reports type coverage, and builds
the shared `TypeResolver`. Each backend builds one plan per run, and
`plan/build.zig` lowers the schema once: `lowering.lower` (in
`model/lowering.zig`) produces closed declaration facts in the shared form
(`model/lowered.zig`) and interns every resolved type in the run's
`semantic_types.SemanticTypes` table.
`model/verify/lowered.zig` checks that form against the semantic table; it takes no
schema and imports neither schema nor resolver, so it cannot repeat the
lowering's reading of the input. Each backend then projects its own presentation
facts from the shared form. A plan `TypePool` interns resolved spellings and
import facts, and each type use records the shared semantic id. Plan verification
checks those projected facts against the plan's own pools and records; it does
not re-read the schema or re-resolve spellings, so projection owns the spellings,
imports, counts, and ordering it derived from the lowered form.

The lowered form and the plans do not copy inherited declarations. Lowering
keeps each class's own members plus an ordered exposure list, and a plan
projects own entries plus compact exposure refs (owner index, member index,
derived spelling). Renderers walk that list and flatten the output: a generated
class file still carries every inherited wrapper and alias. Inherited doc text
stays in the owning file and derived sites get one
`/// Inherited from Owner.name.` reference line. Inherited wrappers borrow the
owner's argument and return storage instead of projecting a second copy.

`model/decl.zig` owns the declaration vocabulary: builtin, class, global
constant, global enum, native structure, singleton, utility function, in
emission order. Both plans tag every declaration with one of those kinds and keep
one array per kind. `declaration.buildList` assembles the tagged list and
`declaration.verifyList` checks coverage, tag order, and pointer identity. A
backend dispatch switch covers every tag, so a new kind cannot be planned
without a renderer arm.

Plan coverage:

- Bindgen: builtin layout, members, signatures, defaults, options flags,
  result-init and imports; class shell docs, path, custom paths, ancestors,
  constants, enums, properties, signals, virtuals, method wrappers and imports;
  global constants and enums; native member spellings; singletons; utility
  functions. The interface wrapper has a separate plan that resolves its
  registry, type spellings, custom sections, and copyright.
- Codegen: the same declaration categories with codegen spellings: class
  binding paths and own+inherited enum re-exports, native re-exports, utility
  and generated-builtin signatures.
- Both plans classify argument defaults (`value`, `inline_default`) and
  `has_options`; bindgen adds `needs_deinit`/`empty_constructor` and plans
  binding-call result initializers (`TypeUse.result_init`). The default parser
  in `model/defaults.zig` turns each literal into `ParsedDefault` facts once;
  plans store the facts beside the raw spelling, and renderers emit from the
  facts instead of re-reading the declaration text. Verifiers compare the facts
  with the declared type and literal through `factsMatchDeclaration`. A default
  on a vararg fixed argument or a virtual hook fails in
  `model/verify/lowered.zig` (`UnsupportedVarargDefault`,
  `UnsupportedVirtualDefault`) because neither wrapper path can render it.

Verification is split by stage. `model/verify/common.zig` owns the neutral
vocabulary both stages share: the error codes and `PlanInvariant`, reporting
and diagnostic bundles, semantic table/id/scalar checks, default-order, and
ancestry name shape. `model/verify/lowered.zig` owns the lowered form and
imports `common`, never the plan verifier. `model/verify/plan.zig` owns the
plan-stage checks that need plan types: type ids index the pool, enum and
scalar facts match the pool's resolved reference, primitive uses keep their
ptrcall scalar on the surfaces that carry one, builtin-member agreement,
inline/default facts, and class argument naming. `model/verify/class.zig` and
`model/verify/exposure.zig` own the plan-local class checks: ancestry shape
and shell existence, own-origin entries, projected type uses, and inherited
exposures (bounds, grouping, shadowing, and shared argument/return slices).
The lowered stage keeps the halves that need the source form or its ancestor
indices; the plan stage keeps only plan-born strings and relations among plan
fields, so a copied fact is checked once, at the stage that produced it.

Each backend's `plan/verify.zig` takes only the finished plan: it runs the
shared class/exposure checks, replays its own surface pins (options policy,
default facts through `plan/verify/facts.zig`, bindgen result-init, the
singleton fact against the planned singletons, and empty-field pins for facts
only the other backend plans), and checks the declaration list against the
plan's own arrays exactly once. There is no schema phase: nothing in either
backend verifier imports `model/Api.zig`, the resolver, or the schema, and the
former `verifyAgainstSchema` pass and `model/verify/schema.zig` are gone.
Plans, templates, and custom sections are verified before the output root
exists, and the planned artifact set is sealed before the first file is
written, so a bad plan or a render failure leaves the previous tree untouched.
Unknown native member types (bindgen) and singleton types (both backends) fail
planning; unknown types never fall back to a guessed spelling. The pinned
import graph for every verifier file lives in
`.notes/layer-check/layers_scan.zig`.

Class facts are planned: `Class.docs`, `Class.path`, `Class.custom_path`,
`Class.template_ancestry`, and the class import facts (bindgen also plans
`Class.ancestor_custom_paths`). The raw `Class.info` pointer is gone and renderers
do not traverse class schema entries. Codegen adds `Class.binding_path` and
planned enum re-exports.

## Custom data and templates

The two customization trees are committed data consumed by the tool, not
compiled source and never generated:

```text
generator/bindgen/custom/
generator/codegen/custom/
```

All sections use the shared parser in `overlay/custom.zig`. Sections are
placement-oriented: `file`, `artifact`, `extend`, and `replace`. `artifact` names
are collision-checked; bindgen also supports targeted `extend` sections that
append declarations inside a generated declaration or scope (including enum
bodies). Templates use `overlay/templates.zig` with the same block grammar plus a
file-level `@templates_for` target. Codegen templates support `replace` and
`artifact`; bindgen templates support `artifact` additions only, and a class
replacement stays a per-artifact `replace` section.

Section code and template text are inserted verbatim, so comments written in
`custom/` files or `.zig.tpl` files appear in the generated output. Generated
source otherwise carries the file header, declaration docs, and one inherited
reference line per inherited declaration.

## Build integration

`build/generator.zig` owns the generator-focused helpers: `buildGenerator`,
`runBindgen`, `runCodegen`, `stageBindgenLayer`, `stageCodegenLayer`,
`buildTestsAndRun`, and `buildAndRunGeneratedTreeCheck`. It does not create,
name, publish, or gate project modules or steps; the project's `build.zig`
creates the `godot`/`godot-bindings`/`naming`/`build_options` modules (with
`godot` and `godot-bindings` rooted in the staged trees) and owns its step
graph. Layer roots are package-relative strings resolved against `b.root()`,
so staging resolves inside the calling package (including a dependency's own
build). Package-owned source paths are options, not helper-relative literals: the generator entry,
generator tests, and generated-tree check take their source `LazyPath`, while
each backend's custom root is fixed under `generator/<backend>/custom` and
resolved against `b.root()`. The helper passes that root with `--custom-root=`
and declares every file under the tree as a content-tracked input, as it does
for both `LazyPath` JSON inputs, so edits invalidate cached runs. Each backend
has one run builder taking its backend options and a
`RunOptions`: `output = .source_tree` passes a plain `--output-dir=` argument,
`output = .declared_dir` uses `addOutputDirectoryArg2` and returns the
declared output directory; `stdio = .inherit` inherits stdio and passes extra
CLI arguments, while `stdio = .silent` passes `--silent` and leaves the
step cacheable. Runs, generator tests, the generated-tree check, and the
class-file scanner take an explicit optional `cwd`; null leaves the build
default. The stage helpers copy each configured layer root's durable files
(excluding generator-owned units) and overlay the cached generated output.
The import-graph layer check is a local maintainer tool, not a build step:
from the repository root, run `zig run .notes/layer-check/layer_check.zig`
manually. It walks `generator/` at runtime (untracked by the build graph, so
a test could pass from cache after an untracked edit); its matrix lives in
`.notes/layer-check/layers_scan.zig`.
The run helpers return a `RunResult` holding the `*std.Build.Step.Run` and any
declared output directory; they do not take or mutate top-level steps. The
requestable `codegen` step runs codegen only; `test-godot` and `test-bindings`
compile the staged trees, so they depend on the cached declared-dir runs rather
than the source-tree steps, and `test-godot` roots its test module at the staged
`tests.zig`. `gen` attaches both source-tree runs directly: the backends write
disjoint output subtrees and take separate run locks, so they execute
concurrently, and the generated-tree check follows both.

Source-tree run steps use inherited stdio so stderr diagnostics are not build
failures; only a non-zero exit code fails the step. Declared-output run steps
use the declared output-directory protocol with `--silent`, so non-error
diagnostic logging is disabled and the build treats them as cacheable.

### Output ownership

A run derives every path it will write from its verified plan and seals the set
before rendering (`artifact_set.zig`). `staging.zig` takes the run lock, renders
into a private staging tree beside the output root, verifies the staged tree
against the planned set, and commits the owned subtrees and top-level files by
rename. Commit is transactional: every staged unit must exist, each previous
unit moves into `<staging>/previous/`, and a handled failure restores the
previous tree. A journal records the owned units and the phase reached, because
a process crash between renames needs manual recovery. `manifest.zig` reads the
previous ownership manifest under the lock, deletes files the previous run owned
that the new plan dropped after the commit, prunes emptied directories, and
writes the new manifest atomically. Hand-written files are never planned,
enumerated, or deleted.

`checks.zig` is the `zig build gen` post-generation check: it rebuilds both
plans with the build's exact options, derives the expected manifests, and
compares them with the persisted manifests and the files on disk. A missing
manifest on a generated tree, for example after the global cache was cleared,
fails with an instruction to regenerate.

### Generator state

Generator cross-run state is keyed by the output root and anchored at the Zig
**global** cache root, not a build's local cache directory. `cache.zig` owns
that layout:
`<global-cache>/generator/locks/<output-root-hash>.lock` and
`<global-cache>/generator/manifests/<output-root-hash>.manifest`. The build
passes the global cache root (`b.graph.path(.global_cache, ...)`) to both run
steps and to the post-generation check, so builds with different
`--cache-dir` values share one lock and one manifest for an output root. Only
a custom global cache root (`--global-cache-dir`, `ZIG_GLOBAL_CACHE_DIR`)
splits that state. Run-lock files are left in place for later runs to re-lock;
they never appear in the project tree. A direct run passes
`--cache-root=<global-cache>` to share this state and otherwise falls back to
`.zig-cache`. Staging remains a sibling of the output root because the commit
renames must stay on one filesystem.

### Benchmark

The generator takes an opt-in `--benchmark` flag that prints a per-phase table
and the arena high-water mark; a normal run does neither.

The executable and `translate-c` are built for the host; the translated header
module is built for the requested target, and bindgen output imports that
target-configured module instead of re-hosting the header. Cross-target installs
do not request a Windows PDB on non-Windows targets.

Root steps:

```text
zig build gen
zig build bindgen
zig build codegen
zig build test-gen
```

`gen` runs bindgen and codegen concurrently, the example class-namespace scan,
and the generated-tree check; `bindgen` and `codegen` remain requestable on
their own, and `codegen` does not run bindgen. `test-gen` runs the generator
unit tests from `generator/tests.zig`. Default outputs are the bindgen layer
root for bindgen and the codegen layer root for codegen.

## Shared naming

`naming.zig` is the single naming policy
for generator output and hand-written reflection: `naming.zig` preserves
generated bindgen/codegen spelling, and `naming.godot` covers engine-facing
method, property, signal, constant and enum-variant names. Godot enum values are
ALL_CAPS engine constants; generated Zig enum variants stay snake_case. Generated
classes and builtins declare `GodotClassName`, which `StringName.fromType` uses
exactly and falls back to the short Zig type name only when it is absent.
`StringName.fromTypeName` is the explicit Pascal-case conversion helper.

The same `naming` module serves the host generator and the target extension
module, inheriting target and optimize mode from each owning module. Use the convert
helpers rather than importing `casez` directly:
`naming.comptimeConvert(.godot, .method, name)`,
`naming.allocConvert(.zig, .type, allocator, name)`, or
`naming.writeConvert(writer, .zig, .type, name)`. Category-specific writers in
`model/names.zig` (`writeMethod`, `writeConstant`, `writeTypeName`, etc.) let the
naming policy evolve without touching every emitter.

## Boundaries

- Bindgen writes generated binding trees but never generates or overwrites the
  hand-written `bindings.zig` module root, `lazy.zig` entry-point caches, or
  `tests.zig` test root.
- Codegen never overwrites the bindgen layer or hand-written builtins.
- Codegen never generates `builtins/builtins.zig` for now.
- Generated dispatch code imports the hand-written `dispatcher.zig` as
  `dispatcher` and `reflect/reflect.zig` as `reflect` (for `default()`,
  `dispatch()`, `inheritsFrom`, and `className`), never the `godot.zig` facade
  or `lifecycle.zig`.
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
  class types. Do not route them through the facade or `dispatcher.zig`, and do
  not move construction, lifecycle, or ownership policy into codegen.
- Generated class files import the hand-written `signal.zig` as `signal_mod`
  (relative to the class file) for engine-signal descriptors and the shared
  instance-bound `signal` method:
  `pub const <Signal> = signal_mod.Signal("<engine_name>", .{ ... });` per
  own engine class signal and one `Extends.<Name>` alias per inherited signal,
  plus `pub const signal = signal_mod.signal;` so `self.signal(.Sig)` binds the
  instance. Descriptor policy stays in `signal.zig`; generated output has no
  connect or emit policy and no per-signal wrappers. Marker identity does not
  register generated engine signals; registration discovery only scans extension
  classes. The cycle is deliberate: `signal.zig` imports the generated `classes`
  tree. Contract:
  [signals.md#generated-engine-signals](../../../docs/more/signals.md#generated-engine-signals).
- The generated `Callable` builtin is the one alias-only exception to
  "generated output owns no policy": its custom file
  (`codegen/custom/builtins/callable.zig`) emits only aliases to the hand-written
  `callable.zig`: `fromClosure`/`fromClosureWithObject`/`fromMemberMethod`/
  `fromMemberMethodWithObject`/`MemberContext`. `callable.zig` imports the
  builtins aggregate, so the edge is a deliberate file-level cycle; keep the
  generated side alias-only and add no other generated policy imports.
- Generated builtins expose `from<GodotClassName>(value)` copy constructors for
  every managed and packed builtin, used by the hand-written layer to obtain
  another owned handle; do not drop them from generated output.
- No codegen-owned `auto.zig` and no codegen-owned registration layer.
- Bindgen and codegen emitters do not merge.
- Generated output is deterministic; no timestamps.
- Codegen vararg wrappers import the hand-written `variant_args.zig`, which
  encodes supported Zig values into codegen Variants and releases owned entries
  after the call. The generated wrapper bridges each entry with `toBinding` into
  the binding Variant array; bindgen wrappers take binding Variants and build
  the engine pointer array.
- The raw Variant borrow helper stays in the bindgen layer:
  `bindings.builtins.Variant.borrow(dispatcher, T, value)` takes pointers and
  returns a raw binding `Variant`; bindgen class and builtin fixed arguments use
  it. The hand-written `Variant.borrow`/`Variant.Borrowed` pair belongs to the
  codegen-facing layer, and `variant_args` is its vararg entry point.

## Reference pages

1. [generator-abi.md](generator-abi.md): primitive, pointer/value, result, enum,
   and default rules.
2. [generator-bindgen.md](generator-bindgen.md): raw binding generation.
3. [generator-codegen.md](generator-codegen.md): classes, generated builtins,
   utility, and overlays.
4. [generator-status.md](generator-status.md): implemented state and remaining
   gaps.
5. [generator-types.md](generator-types.md): purpose map of the type modules and
   where a new type helper belongs.
