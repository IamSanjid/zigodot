# Generator

Host-side Zig executable that turns Godot's GDExtension JSON inputs into the
generated Zig sources the hand-written layer compiles. `main.zig` dispatches two backends:

- `bindgen`: raw ABI output. Writes `interface.zig` from
  `gdextension_interface.json`, then classes, builtins, utility wrappers, global
  constants/enums, native structure aliases, and singletons from
  `extension_api.json`.
- `codegen`: the typed automatic-dispatch layer. Writes codegen classes,
  generated builtins, utility wrappers, and constants/enums/native/singletons
  re-exports that call the raw bindings through `dispatcher.default()`.

Both backends run one pipeline:

```text
input JSON -> model.Api -> lowered form -> structural verify -> backend plan
  -> plan verify -> tag dispatch -> staged render -> staged-set check -> commit
```

`plan/build.zig` lowers the schema once into the shared declaration form
(`model/lowered.zig`) and interns resolved types in the run's semantic table
(`model/semantic_types.zig`); `model/lowered_verify.zig` checks that form before
either backend projects its plan. Plans are built and verified, and the planned
artifact set is sealed, before any output exists. Renderers emit planned facts
and never resolve types again. A run renders into a staging tree, checks the
staged set against the plan, commits the tree transactionally, and records
ownership in a manifest. Plans keep each class's own entries plus inherited
exposure refs, so the generated output stays flattened while inherited docs
stay at the owner and derived sites get one reference line. Default literals
are parsed once into typed facts that the plans, emitters and verifiers share.

## Layout

`main.zig` and `tests.zig` (test aggregator) sit beside the output lifecycle
modules: `artifact_set.zig`, `staging.zig`, `manifest.zig`, `cache.zig`,
`checks.zig`, `benchmark.zig`, `diagnostics.zig`, and `faults.zig`. Shared code
lives in `input/`, `model/`, `overlay/`, `emit/`, and `cli/`; `bindgen/` and
`codegen/` keep their renderers separate. Each backend has a types-only
`plan.zig` plus a `plan/` directory: `plan/build.zig` and
`plan/build/{class,members,defaults}.zig` project, and `plan/verify.zig` with
`plan/verify/{facts,schema,class,exposure}.zig` checks. Concern-level
integration tests live in `tests/`, including the four plan build/verify
modules.

## Commands

```text
zig build gen            # bindgen, codegen, class scan, generated-tree check
zig build bindgen
zig build codegen        # codegen tree only, no bindgen run
zig build test-gen
zig build gen-bench   # opt-in harness, wired by the repository build
```

`gen` also runs the post-generation check: the persisted ownership manifests in
`checks.zig` must match the plans and the generated trees. The benchmark harness
locks its cache-owned work root, runs generation repeatedly (cold roots by
default, `-- --warm` for the re-run path), reports per-backend wall time and
deterministic output budgets including a tree hash, and is not part of `gen` or
`test`. Generated projects keep the generator but wire their own steps, so a
copy has the benchmark step only if its `build.zig` adds it.

## Docs

Reference pages: [generator.md](docs/more/generator.md),
[generator-abi.md](docs/more/generator-abi.md),
[generator-bindgen.md](docs/more/generator-bindgen.md),
[generator-codegen.md](docs/more/generator-codegen.md),
[generator-types.md](docs/more/generator-types.md), and
[generator-status.md](docs/more/generator-status.md).

Build steps and options: [build.md](../docs/more/build.md). Layer and repository
rules: [architecture.md](../docs/more/architecture.md). Naming and style:
[style.md](../docs/more/style.md).

`zig build template` copies `generator/` but not `docs/`, so a generated project
keeps this overview while the reference pages stay in the template repository.
