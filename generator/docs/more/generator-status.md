# Generator status and open issues

## Current state

The generator runs one shared lowered form, verifies it structurally, projects
one verified plan per backend, writes through a planned artifact set and a
staging tree, commits transactionally, and records ownership in a persisted
manifest. Each backend's `plan/` directory splits projection from verification,
and the plan tests live under `generator/tests/`. The emitter cleanup removed
the unchecked fixed-capacity arrays, the duplicated aggregator scaffolds, and
the repeated streaming-writer setup; the custom tree is now read once per run
through a shared reader.

## Implemented

- one host executable with `bindgen` and `codegen` subcommands over shared
  layers: `input/` schemas and loaders, `model/` semantics and lowering,
  `overlay/` custom and template grammar, `emit/` text and writer helpers, and
  `cli/` options
- one shared lowered declaration form per run (`model/lowered.zig`) checked
  before projection by `model/verify/lowered.zig`, which takes no schema input;
  type identity is interned for the run in `model/types/semantic.zig`
- each backend plan's records are the shared backend-facing records in
  `model/plan.zig`, plus a `plan/` directory per backend:
  `plan/build.zig` and `plan/build/{class,members,defaults}.zig` project,
  `plan/verify.zig` and `plan/verify/facts.zig` check, and
  `plan/imports.zig` holds import and generated-path accounting
- each backend plan projects presentation facts (spellings, imports, default
  classification, bindgen result-init) into its own `TypePool`, records the
  shared semantic id on every type use, and is verified against its own plan
  pools and records before any output exists; no verifier re-reads the schema
- generated output flattening: lowered classes keep own members plus ordered
  exposure refs, and renderers flatten inherited wrappers and aliases into each
  class file. Inherited doc text stays at the owner and derived sites get one
  `/// Inherited from Owner.name.` reference line; inherited wrappers share the
  owner's argument and return storage
- one typed default parse: `model/defaults.zig` returns `ParsedDefault` facts,
  plans store them beside the raw spelling, emitters render from the facts, and
  verifiers compare them with the declared type and literal without reparsing;
  defaulted vararg fixed arguments and virtual hooks fail the lowered verifier
  with stable diagnostic codes
- tag-driven renderer dispatch over the plan's declaration list
  (`model/decl.zig`); every declaration kind has a renderer arm
- plan coverage: builtins (layout, members, signatures, defaults, options,
  imports; bindgen also result-init), classes (shell docs, paths, custom paths,
  ancestors, constants, enums, properties, signals, virtuals, methods, imports,
  own entries plus inherited exposure refs), globals, native structures,
  singletons, and utility functions; bindgen plans the interface wrapper
  separately with resolved type spellings
- class facts are planned (`docs`, `path`, custom paths, `template_ancestry`,
  imports); the raw `Class.info` pointer is gone from the plans
- planned artifact sets (`artifact_set.zig`): every generated path is derived
  from the verified plan and sealed before rendering, and the staged tree is
  checked against the set with no extra or empty files
- staging and commit (`staging.zig`): a run lock, a private staging tree beside
  the output root, transactional rename of owned subtrees and top-level files,
  rollback on a handled failure, and a journal for crash recovery
- ownership manifests (`manifest.zig`): a deterministic manifest per output
  root, read under the lock before commit, stale owned files deleted after a
  successful commit, and the new manifest written atomically; hand-written files
  are never candidates
- generator state root (`cache.zig`): lock and manifest live under the Zig
  global cache as `<global-cache>/generator/{locks,manifests}/`; the build
  passes that root, so local `--cache-dir` builds share one lock and manifest
  per output root
- `zig build gen` post-generation check (`checks.zig`): both plans are rebuilt
  with the build options, their manifests must match the persisted manifests and
  the files on disk, and a missing manifest fails with a regenerate instruction
- run-scoped cache: `overlay/custom.Reader` reads each custom path once per
  run (misses included) through each backend's `Options.custom_cache`
- `--benchmark` adds a per-phase table and arena high-water mark to a direct
  generator run
- shared emitter helpers: the streaming writer (`emit/stream.zig`), the
  aggregator scaffolds (`emit/aggregator.zig`), and the optional-string writer
  (`emit/text.zig`); `generator/tests/layers.zig` scans for the removed capacity
  and duplication patterns
- plan tests are concern files under `generator/tests/`:
  `bindgen_plan_build.zig`, `bindgen_plan_verify.zig`, `codegen_plan_build.zig`,
  and `codegen_plan_verify.zig`; `generator/tests.zig` aggregates them with
  production-module inline tests
- bindgen output (interface, classes, builtins, utility, global constants/enums,
  native aliases, singletons) and codegen output (classes, utility, generated
  builtins, constants/enums/native/singletons)
- hand-written builtins emit top-level function wrappers, not duplicate
  `extern struct` declarations; `MemberFunctions` / `StaticFunctions` metadata
  aliases generated functions
- class `Virtual` metadata includes inherited virtuals with the derived class as
  the callback self type; the lowered form and both plans carry the virtual
  facts
- custom overlays and templates for both backends, `@templates_for` targeting
  with derived selectors, and a shared grammar (`overlay/custom.zig`,
  `overlay/templates.zig`; codegen `replace`/`artifact`, bindgen `artifact`)
- generated `Callable` aliases for the hand-written `callable.zig` constructors
  and `MemberContext`, alias-only and deliberately cyclic
- engine class signals emit `signal_mod.Signal("<engine_name>", .{ ... })`
  descriptors with optional `?*Node` object arguments and inherited signals
  alias the ancestor descriptor; class files import the hand-written
  `signal.zig` as `signal_mod`, and classes with own or inherited signals expose
  one shared `signal` method (`pub const signal = signal_mod.signal;`) after
  those declarations, so inherited-only classes bind them too; classes without
  signals emit no alias or import. Generated output has no connect or emit
  policy, and marker identity does not register signals (registration scans
  extension classes only). Contract:
  [signals.md#generated-engine-signals](../../../docs/more/signals.md#generated-engine-signals).
- lazy first-use entry-point resolution via `bindings/lazy.zig` with conditional
  `lazy`/`interface` imports and `lazy.Singleton` accessors
- class `construct`/`constructLegacy()` typed handles
  (`NOTIFICATION_POSTINITIALIZE`) with conditional `ownership.zig`/`enums.zig`
  imports
- relative `<out_dir>/dispatcher.zig` and `<out_dir>/reflect/reflect.zig`
  imports plus the conditional `<out_dir>/variant_args.zig` import; unsupported
  overlays warn and are ignored
- enum doc inference (`Basis.from_euler` `order`), canonical bitfield slots, and
  target-aware `bitpack struct` padding; virtual `self` constness and inherited
  virtual forwarding
- cached default literals, `String.fromUtf8` error-path deinit, inlined
  compile-time defaults, Variant `borrow`/`init`/`as(T)`, and varargs split by
  layer: codegen wrappers encode supported Zig values through
  `variant_args.varArgs` and bridge them to binding Variants, while bindgen
  wrappers take binding Variants directly
- host-targeted generator/translate-c; non-Windows PDB skip
- shared `naming.zig` policy, `GodotClassName` lookup, and custom-section parser
  (`file`, `artifact`, `extend`, `replace` placements)

## Public scalar types

API `int` metadata selects the public Zig width while ptrcall stays canonical
(`uint64` -> `u64`, all other ints -> `i64`); utility `float` signatures are
`f64` because the engine utility implementation is C++ `double`. See
[generator-abi.md](generator-abi.md).

## Known gaps

### Backend helper overlap

The two class renderers share their aggregator drivers through
`emit/class_module.zig` (`prepare`/`finish`) and still own five per-file
`writeImports` functions. The shared aggregator scaffolding, stream setup, and
optional-string writer live in `emit/`; the remaining overlap is backend policy
and was kept separate on purpose.

### Checked capacities

The diagnostics collector's bounded buffers and the math-constructor arity cap
in `model/defaults.zig` remain explicit checked bounds, not silent schema
limits.

### Benchmark residuals

Timing is advisory and not comparable across hosts. Peak process RSS is not
measured: the generator reports arena high-water only, and portable peak-RSS
measurement needs host-specific tooling. Generated-tree compile time is not
measured either.

### Generator state cleanup

Nothing prunes `<global-cache>/generator/` lock and manifest files when an output
root moves or is deleted; stale unlocked locks are harmless but accumulate. The
manifest records paths only, with no content hashes and no checked-in expected
set, so a clean-checkout check is still deferred.

### Generated formatting

Generated output is not formatted: `zig fmt --check src/godot` fails for 2,205
of the 2,448 `.zig` files under `src/godot` on the current tree. Formatting
policy belongs to the deferred generated-code validation work; only the
hand-written sources under `generator/` are kept formatted.

### Verification ownership

`model/verify/common.zig` owns the stage-neutral error and reporting
vocabulary, `model/verify/lowered.zig` owns the lowered structural pass,
`model/verify/plan.zig` owns the shared plan pool/type-use checks, and
`model/verify/{class,exposure}.zig` own the plan-local class and inherited
exposure checks. Each backend's `plan/verify.zig` adds only its own surface
pins (options, defaults, bindgen result-init, singleton fact, and
empty-field pins for the other backend's facts) over the shared checks. The
schema cross-check phase is gone: projection owns spellings, imports, counts,
and ordering from the lowered form, and the verifiers check plan-local facts
and plan-born strings only. The import graph of every verifier file is pinned
in `.notes/layer-check/layers_scan.zig`.

### Unsupported vararg return types

Generation fails with `UnsupportedVarargReturn`; supporting another vararg return
type requires an explicit conversion. Unsupported fixed vararg argument types
fail planning with `UnsupportedVarargFixedArgument`, and a defaulted vararg
fixed argument or virtual hook argument fails the lowered verifier with
`UnsupportedVarargDefault` or `UnsupportedVirtualDefault`.

### Enum and bitfield ABI

Normal enum ptrcall slots are `i64`, and packed bitfields use the canonical `i64`
slot regardless of public backing width, matching Godot's `PtrToArg` encoding for
`BitField<T>`. See [generator-abi.md](generator-abi.md).

### Hand-written builtins

Hand-written builtins own their `toBinding` / `fromBinding` methods, must expose
any builtin enums used by generated class signatures, and must export the
builtin types the API uses.

### Variant subclass downcast

No automatic class downcast is generated for Variant results. `Variant.as(*T)`
checks that the Variant holds an object and returns `null` otherwise; callers
extract and downcast explicitly:

```zig
const object = variant.as(*Object) orelse return null; // borrowed
const node: *Node = @ptrCast(object);
```

### Builtins aggregate

`builtins/builtins.zig` is hand-written, not generated, and currently exports
generated packed-array implementations.

### Overlays

Constants/enums/native/singletons overlays warn and are ignored (revisit when a
real use case appears); utility templates are unsupported.

### Registration

Codegen emits no class registration metadata or callback casting; that remains
library-layer work.

### Option rendering duplication

Option-field selection and inline/optional classification are shared through
the model argument records; backend type writing, default reconstruction and
`toBinding` emission stay separate. Separate bindgen/codegen type logic is
intentional.

### StringName naming

`StringName.fromType` uses `reflect.className` (`GodotClassName` when present,
else the short Zig type name); `StringName.fromTypeName` is the explicit
Pascal-case helper.
