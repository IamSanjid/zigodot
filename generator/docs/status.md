# Current status and open issues

## Implemented

- `generator` executable with `bindgen` and `codegen` subcommands over a shared
  model: parsing, resolution, docs, defaults, names, types, enums and result init
- bindgen output (interface, classes, builtins, utility, global constants/enums,
  native aliases, singletons) and codegen output (classes, utility, generated
  builtins, constants/enums/native/singletons)
- hand-written builtins emit top-level function wrappers, not duplicate
  `extern struct` declarations; `MemberFunctions` / `StaticFunctions` metadata
  aliases generated functions
- class `Virtual` metadata includes inherited virtuals with the derived class as
  the callback self type; bindgen and codegen share virtual entry collection
- custom overlays and templates for both backends, `@templates_for` targeting
  with derived selectors, and a shared template engine (codegen
  `replace`/`artifact`, bindgen `artifact`)
- generated `Callable` aliases for the hand-written `callable.zig` constructors
  and `MemberContext` (`fromClosure`, `fromClosureWithObject`,
  `fromMemberMethod`, `fromMemberMethodWithObject`, `MemberContext`), alias-only
  and deliberately cyclic
- engine class signals emit `signal.Signal("<engine_name>", .{ ... })`
  descriptors with optional `?*Node` object arguments and class files importing
  the hand-written `signal.zig`; output is data-only with no connect or emit
  policy, and marker identity does not register signals (registration scans
  extension classes only). Contract:
  [docs/signals.md#generated-engine-signals](../../docs/signals.md#generated-engine-signals).
- lazy first-use entry-point resolution via `bindings/lazy.zig` with conditional
  `lazy`/`interface` imports and `lazy.Singleton` accessors
- class `construct`/`constructLegacy()` typed handles
  (`NOTIFICATION_POSTINITIALIZE`) with conditional `ownership.zig`/`enums.zig`
  imports
- relative `<out_dir>/runtime.zig` import; unsupported overlays warn and are
  ignored
- enum doc inference (`Basis.from_euler` `order`), canonical bitfield slots, and
  target-aware `bitpack struct` padding
- virtual `self` constness and inherited virtual forwarding
- cached default literals, `String.fromUtf8` error-path deinit, inlined
  compile-time defaults, Variant `borrow`/`init`/`as(T)`, codegen-to-bindgen
  varargs
- host-targeted generator/translate-c; non-Windows PDB skip
- shared `naming.zig` policy, `GodotClassName` lookup, and custom-section parser
  (`artifact` additions, `replace` replacements)

## Public scalar types

API `int` metadata selects the public Zig width while ptrcall stays canonical
(`uint64` -> `u64`, all other ints -> `i64`); utility `float` signatures are
`f64` because the engine utility implementation is C++ `double`. See `abi.md`.

## Known gaps

### Unsupported vararg return types

Generation fails with `UnsupportedVarargReturn`; supporting another vararg return
type requires an explicit conversion.

### Enum and bitfield ABI

Normal enum ptrcall slots are `i64`, and packed bitfields use the canonical `i64`
slot regardless of public backing width, matching Godot's `PtrToArg` encoding for
`BitField<T>`. See `abi.md`.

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

### Generated formatting

Generated builtin files may not pass `zig fmt --check` because top-level
comments/functions use indented emission; this is cosmetic. Revisit if output
formatting becomes a CI requirement.

### Option rendering duplication

Option-field selection and inline/optional classification are shared through
`model/options.zig`; backend type writing, default reconstruction and
`toBinding` emission stay separate. A shared field renderer is possible later,
but separate bindgen/codegen type logic is intentional.

### StringName naming

`StringName.fromType` uses `reflect.className` (`GodotClassName` when present,
else the short Zig type name); `StringName.fromTypeName` is the explicit
Pascal-case helper.
