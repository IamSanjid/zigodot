# Declared-type conversion

Every engine-facing surface declares the Zig type it carries: a
[`Property(T, ...)`](properties.md) field, a [`Signal`](signals.md) argument, a
method parameter or result, and a virtual signature. That **declared type**
crosses the engine boundary on one of two paths:

| Path | Used by | Carries |
|---|---|---|
| Variant | property set/get, signal registration and emit, method `call_func` | an engine `Variant` |
| ptrcall | virtual callbacks, method `ptrcall_func` | one raw ABI slot |

Conversion is a compile-time model inside the hand-written layer: one layer decides which
paths a declared type supports, which engine type represents it, and how a value
crosses; surfaces use that answer rather than reimplement it. Capability checks,
decode/encode operations, the release path, and marker internals stay internal;
the facade exposes only read-only classification queries as `godot.conversion`
([Public queries](#public-queries)). User code declares types; a custom type
joins the model with a [`Conversion` marker](annotations.md#conversionspec). A
type neither supported nor marked is a compile error where a surface declares
it.

Every crossing follows one rule:

```text
arguments        borrowed, call-scoped
results          transferred to the engine destination
storage          owned by the field or owner, released by its lifecycle
```

## Direct support

A directly supported type needs no marker:

| Declared Zig type | Variant | ptrcall | Engine representation |
|---|---|---|---|
| scalars, `bool`, enums, packed bitfields up to 64 bits | yes | yes | the type itself |
| codegen builtin types (`String`, `Vector2`, `Array`, ...) | yes | yes | the type itself |
| engine and extension class pointers, including optional and `const` forms | yes (`.object`) | yes | the pointer type |
| `Variant` | yes (transparent storage) | yes | `Variant` |
| raw single-item pointer (`*T`, `?*T`), including `?*anyopaque` | no | yes | the pointer type |
| `void`, integers wider than 64 bits, class values, many-pointers, slices, plain structs | no | no | none |

- Variant column: the value can cross as a `Variant`; scalars and object
  pointers get a concrete type, `Variant` stores transparently, raw pointers
  have none.
- ptrcall column: the value fits one ABI slot; scalars use canonical widths
  (`i64`/`u64`, `f64`, `u8`), builtins their declared layout, object pointers the
  reference rules in [ownership.md](ownership.md).
- A raw single-item pointer serves buffers, out parameters, and opaque ABI
  slots. It is not an object pointer: no Variant representation, no class name,
  no engine type beyond the pointer.

The [typed container wrappers](collections.md) are declared types too: their
engine representation is the directly supported `Array`/`Dictionary` builtin, and
they convert elements through the same model.

## The `Conversion` marker

A custom value type joins the model with a marker on the type itself; the
declaration name is free, and discovery scans the type's declarations for the
marker identity:

```zig
const Text = struct {
    content: godot.builtins.String,

    pub const GodotConversion = godot.annotations.Conversion(.{
        .engine = godot.builtins.String,
        .to_engine = borrowEngine,
        .take_to_engine = takeEngine,
        .from_engine = adoptEngine,
        .cleanup = deinit,
    });

    fn borrowEngine(self: *const Text) *const godot.builtins.String {
        return &self.content;
    }

    fn takeEngine(self: *Text) godot.builtins.String {
        return self.content;
    }

    fn adoptEngine(content: godot.builtins.String) Text {
        return .{ .content = content };
    }

    pub fn deinit(self: *Text) void {
        self.content.deinit();
    }
};
```

The spec has one required key and five optional hooks; an omitted hook is
`null`:

| Key | Required | Hook | Purpose |
|---|---|---|---|
| `.engine` | yes | a type | The directly supported engine representation |
| `.to_engine` | readable surfaces | `fn (*const T) BorrowedForm(Engine)` | Borrowed engine view for a copy destination |
| `.take_to_engine` | transfer results | `fn (*T) Engine` | Consumes `T` for a transferred result; the engine value is owned |
| `.from_engine` | storing decodes | `fn (Engine) T` | Receives an owned engine value for a decode; `T` adopts or copies it |
| `.from_borrowed` | call-scoped views | `fn (BorrowedForm(Engine)) T` | Receives a call-scoped borrowed engine form; the view owns nothing |
| `.cleanup` | stored storage | `fn (*T) void` | Releases a stored value that adopted engine storage |

Rules:

- `.engine` must be a directly supported type with at least one path.
  `.engine = Variant` is rejected (transparent storage has no concrete
  representation), and the engine type cannot itself be a converter: no chains.
  A ptrcall-only engine limits the marked type to ptrcall consumers.
- The hooks are non-generic, non-varargs functions with exactly the types above.
  The marker constructor validates the spec shape; the conversion layer
  validates present hook signatures when a surface first prepares the type.
- A surface needs a capability, not all hooks. The table below is the whole
  contract; a missing hook is a compile error naming the surface and the field,
  argument, or return value.

| Surface intent | Needs | Used by |
|---|---|---|
| readable: encode a value for a copy destination | `.to_engine` | property getter, signal emit, `.borrow` result |
| writable: decode an owned engine value into storage | `.from_engine` | property setter, collection element decode |
| release stored storage | `.cleanup` when the engine representation owns storage | property `.best_effort` cleanup and overwrite, collection wrapper release |
| call-scoped view: decode an argument without ownership | `.from_borrowed`, or a value converter (borrow-like engine, `.from_engine`, no `.cleanup`) | call arguments, container arguments |
| transfer: hand an owned result to the engine | `.take_to_engine` | `.take` method and virtual results |

- Hooks are the only place a representation changes; conversion keeps no
  converter temporary, no intermediate copy, no post-encode release. Copying
  surfaces call `to_engine`, consuming surfaces `take_to_engine`, storing
  decodes `from_engine`.
- `.cleanup` is the framework release hook for a stored converter value: the
  release signal, not a name. The method can be `deinit`, `clear`, or anything
  else; the marker is the only binding used, and conversion never infers
  ownership from a `deinit` declaration.
- A method or virtual result may be tagged `.take` or `.borrow` at runtime
  (`MethodResult(T)`), so a wrapper-position converter needs both
  `.take_to_engine` and `.to_engine`; a plain `.take` needs transfer only, a
  plain `.borrow` readable only.
- A marker on a type that already has direct support is ignored: direct support
  wins and the type's declarations are not scanned.
- The marker lives on the type, never on a field or registry. Conversion belongs
  to the type, not the surface: properties, signals, and methods share one
  marker with no per-surface override. Virtual parameters and plain returns are
  engine-defined, so a converter appears only as the payload of a matching
  `MethodResult(T)` virtual return.
- A type declares at most one marker; lookalikes without the identity are
  ignored. The marker has no metadata callback: Variant type and engine class
  name derive from `.engine`, so registration and conversion agree.

`godot.ownership.Ref` is the owning object converter: engine `?*T`;
`from_engine` retains the borrowed pointer so the decoded `Ref` owns one
reference; `take_to_engine` returns that reference for a transferred result;
`cleanup` releases it. It declares no `.from_borrowed`, so an argument stays the
borrowed raw pointer, wrapped explicitly with `Ref.init`.
`godot.ownership.Owned` has no marker; it is exclusive manual ownership, not a
boundary-crossing value. The
[typed container wrappers](collections.md#declared-conversion-type) are the other
worked converters: `.from_borrowed` aliases the engine container for a call,
`from_engine` adopts it for storage, `take_to_engine` moves it out for a
transferred result. Typed construction is outside conversion; see
[ownership.md](ownership.md#construction).

### Borrowed engine form

Every engine representation has a **borrowed form**: the engine form
`.to_engine` returns and `.from_borrowed` receives, without taking ownership. It
is hook IO; a surface declaration never selects it, and it is never stored or
deinitialized.

| Engine representation | Borrowed form |
|---|---|
| canonical scalars, enums, bitfields | `Engine` by value |
| plain and heap builtins (`Vector2`, `RID`, `Transform3D`, ...) | `Engine` by value |
| managed and packed builtins (`String`, `StringName`, `NodePath`, `Callable`, `Signal`, `Array`, `Dictionary`, `Packed*`) | `*const Engine` aliasing engine storage, no retain |
| object pointers (engine, extension, optional, `RefCounted`) | the borrowed pointer value (`?*Class` / `*Class`) |

A borrowed builtin alias is valid only for the crossing that produced it; Zig
cannot prevent storing the pointer, so the hook contract guards it. A storing
decode has an owning converter adopt the engine value `from_engine` receives (or
retain a borrowed object pointer); a call-scoped `from_borrowed` view owns
nothing. A **borrow-like engine representation** (canonical scalar, plain
builtin, or non-`RefCounted` object pointer) owns no engine storage in borrowed
form; managed, heap, and packed builtins and `RefCounted` object pointers do.

## Ownership direction

Conversion never releases a value except through the `.cleanup` hook, and that
hook runs only for storage. Decode hands the value to the declared type or the
caller; encode hands it to the engine destination.

### Decode intents

- **Call-scoped view** decodes method and callable-handler arguments, virtual
  parameters, and container arguments. A converter's `.from_borrowed` receives
  the borrowed engine form and aliases it; the value is valid for the call and
  owns nothing. A value converter without `.from_borrowed` calls `.from_engine`
  on a borrow-like engine value (canonical scalar, plain builtin,
  non-`RefCounted` object pointer) and declares no `.cleanup`, so it has nothing
  to adopt or release. Managed, heap, packed, and `RefCounted` object-pointer
  converters need a view to appear here; without one they are storage and result
  types. The call surface's argument rule (see
  [below](#variant-and-ptrcall-consequences)) decides acceptance; conversion
  supplies the view decode and `supportsCallScoped`.
- **Owned intent** is for surfaces that store: the property setter and the
  collection element `get`. The engine value is produced as an owned value
  (`Variant.asDeclared(Engine)`): managed and packed builtins arrive owning their
  handle and `from_engine` adopts them, object pointers stay borrowed and an
  owning `T` retains them, plain/scalar values are copies. No intermediate is
  deinitialized; the storing surface releases what it stored through `.cleanup`
  when the engine representation owns storage.
- The ptrcall path has only the borrowed intent: an argument slot is
  engine-owned storage valid for the call, and no surface stores a ptrcall
  argument.

### Encode destinations

- **Copy destinations** are property getters, signal emit, and collection
  `set`/`append`/`put`. `to_engine` supplies the borrowed engine view, and
  `Variant.initDeclared(Engine, ...)` copies or retains it into an owning
  payload. The declared value keeps ownership: the property field stays the
  owner, signal values are unchanged, and a collection write leaves the caller's
  value untouched. Nothing is released afterwards.
- **Transfer destinations** are results that transfer: a method result declared
  `.result = .take` or tagged `.take`, and a virtual result (a plain value return
  or a `.take`-tagged `MethodResult`; a plain raw object return is borrowed
  instead). The destination adopts the implementation result:
  - Variant path: a direct managed or packed builtin adopts its handle (owning
    Variant constructor); a direct `Variant` moves its payload; a direct object
    pointer becomes a borrowed object value (a `RefCounted` object gains the
    Variant's own reference); a plain, heap-backed, or scalar value is copied; a
    converter's `take_to_engine` value is adopted (owning builtin handle,
    adopted object reference, or plain copy).
  - ptrcall path: the return slot is engine-initialized. A direct managed,
    packed, or `Variant` result releases the destination value and moves the
    result bytes in; a plain or heap-backed value writes by value. A direct
    object pointer is borrowed, so the slot takes its own reference. A
    converter's non-object `take_to_engine` value follows the direct write
    rule; an object engine value is written raw into the fresh-null slot, which
    adopts the transferred reference without a new retain.
  - The adapter never deinits the result and never runs `.cleanup`: `cleanup` is
    the storage release hook, while a transferred result belongs to the engine
    destination. Return an owned value and do not use it after returning.

A `.borrow` result (and a `.borrow`-tagged virtual result) is a **copy
destination**: the implementation keeps the value, the destination copies or
retains it, and the adapter never deinits the result. The temporary-leak rule
is canonical in [classdb.md](classdb.md#result-ownership); virtual result forms
and field-alias transfers are in
[virtuals.md](virtuals.md#result-ownership).

### Release and cleanup

- A converter that adopts engine storage on decode declares `.cleanup`. Storage
  surfaces release through it: the property `.best_effort` preset and the
  collection wrappers call the conversion layer's release helper, which runs
  `.cleanup` for a converter and deinits direct managed and `Variant` values.
  Plain values and pointers own nothing and are left alone.
- A converter whose engine representation is borrow-like and which declares no
  `.cleanup` owns nothing after decode; releasing it is a no-op.
- A raw `RefCounted` pointer is never property storage (use
  `godot.ownership.Ref(T)`); reference release for engine-method results stays in
  the ownership layer, not the property preset.
- A custom property `.deinit` function overrides the whole field policy;
  without one, `.best_effort` uses the marker `.cleanup`. The two are separate:
  `.cleanup` is the type's release hook, the property `.deinit` option is the
  field's lifecycle choice.

### Object and packed adoption

`Engine` cannot carry an owned raw object reference: an object pointer is a
borrowed ABI value. `Ref.from_engine` therefore retains the borrowed pointer, so
a decoded (stored) `Ref` owns one reference, and `Ref.take_to_engine` returns the
owned pointer via `take()`. A Variant destination adopts that reference without a
retain; a ptrcall slot stores it raw without a new reference. Direct raw object
results stay borrowed and follow the normal slot reference rules.

Packed builtins live behind the engine-owned `PackedArrayRef`. A transferred
packed handle is adopted by `Variant.initOwnedBuiltin`, which creates an empty
owning packed Variant and moves the handle into its packed value; the ptrcall
slot takes the handle bytes directly.

### Variant path

- A borrowed Variant view (`Variant.borrow`) may replace the owning copy for a
  synchronous call that only reads, such as signal emit. It copies an inline
  value, or a managed builtin's handle bytes without retaining its refcounted
  buffer, into the Variant payload: a call-scoped alias, not ownership transfer.
  Classification is compile-time: canonical scalars, inline plain and managed
  builtins, `Variant`, and object pointers borrow, including `RefCounted` object
  pointers (direct, `Ref(T)`, or a converter whose engine representation is an
  object pointer). Heap-backed builtins (`Transform2D`, `AABB`, `Basis`,
  `Transform3D`, `Projection`), packed arrays, and converters with a
  managed-builtin engine stay on the owning copy. A borrowed `RefCounted` view
  pins no reference, so the caller must keep its own reference alive for the
  synchronous call; a deferred connection copies and retains its arguments.
- A call-scoped `from_borrowed` view of a managed engine builtin aliases engine
  storage for the call and must not outlive it: a borrowed view is never
  deinitialized or stored. The engine copies deferred signal arguments into its
  own queue, so call-scoped is enough.
- An **owning** Variant payload owns its object references. A pointer read out of
  an owning Variant is borrowed while that Variant is alive; keep the Variant or
  take a `Ref` to keep the object. A borrowed object Variant
  (`Variant.borrow`) owns no reference and must never be deinitialized. See
  [variants.md](variants.md).
- The Variant destination may allocate or retain inside the payload; that is
  the destination's ownership, not a converter temporary. For a copy
  destination, the engine Variant from-type constructor is the only copy step;
  for a transfer destination, the adopted payload is moved or retained once.

### ptrcall path

- Argument slots point at engine-owned storage valid for the call, so decoded
  arguments are borrowed: object pointers are borrowed, and a builtin argument
  aliases the slot. A converter argument with `.from_borrowed` aliases the slot's
  engine value the same way; for a managed engine the hook receives a pointer to
  a by-value copy of the slot, so it must not keep that pointer either. Never
  deinitialize or store an argument value.
- A null argument slot is the engine's NIL: `Variant` decodes as `Variant.nil`,
  an optional pointer as null. A non-optional declared type is a contract
  violation, as is a converter whose `.engine` object pointer is non-optional
  (the engine can pass null, so the slot shape must be `?*T`); the call argument
  rule requires method and callable-handler object-pointer arguments to be
  optional.
- Return slots are engine-initialized, engine-owned storage the callback writes
  into. A direct value (managed, packed, `Variant`, plain, or heap-backed
  builtin) is written by moving the result bytes into the slot, as is a
  converter's `take_to_engine` value. An object slot is reference storage: a
  direct raw object result is borrowed and the slot takes its own reference,
  while a converter's owned reference is adopted without a new one.
- Return an owned implementation result; do not use it after returning. A
  borrowed raw object result is the exception: the slot takes its own reference,
  so return an object kept alive elsewhere with `.get()`.
- Declared object pointers resolve between engine base and extension instance on
  the ptrcall path: an extension instance is represented by its engine base, and
  a received base resolves the registered instance for that exact extension
  class. A pointer to an engine object without that binding is null
  (optional) or a runtime error (non-optional).

### Surface policy

Ownership is the surface's policy; the directions above give each crossing's
capability.

| Surface | Decode | Encode | Adapter release |
|---|---|---|---|
| Property setter | owned; the field owns and releases it through its lifecycle | - | nothing |
| Property getter | borrows the field | owning Variant copy (copy/retain) | nothing: the field keeps ownership |
| Signal emit | - | borrowed Variant view where allowed, else owning Variant copy | owning Variants after dispatch; declared values unchanged |
| Method/virtual argument | call-scoped view or borrowed direct; the call adapters enforce the method argument rule | - | nothing |
| Method result | - | `.take` transfers/adopts; `.borrow` copies/retains | nothing |
| Callable handler argument | call-scoped view or borrowed direct; the same call argument rule applies | - | nothing |
| Callable handler result | - | same as a method result, into the engine-owned return slot | nothing |
| Virtual result | - | plain value or `.take` transfers/adopts; a plain raw object return is borrowed; `.borrow` copies/retains | nothing: consumed or copied |
| Collection element `get` | owned; the caller owns | - | the owning consumer |
| Collection `append`/`set`/`put` | - | Variant copy | caller keeps its value |
| Generated engine-method result | - | engine-owned destination | the caller owns a returned `Ref`/managed handle; a non-`RefCounted` object result is borrowed |

## Variant and ptrcall consequences

The two paths are independent:

| Surface | Requires |
|---|---|
| `Property` | Variant for every field; `.to_engine` to read, `.from_engine` to write, `.cleanup` for a `.best_effort` value that adopts engine storage |
| `Signal` | Variant at declaration; registration derives metadata, emit reads through `.to_engine` |
| Callable handler | Variant only: `call_func` decodes borrowed Variant arguments (the call adapter applies the same call argument rule as methods) and encodes the result through the method result policy |
| Virtuals | ptrcall for every parameter and non-void return |
| Methods | both: `call_func` decodes Variant arguments, `ptrcall_func` uses slots; argument types must be call-scoped viewable, results transferable and/or readable |

- Engine-class API `float` arguments are the one case where the paths spell a
  value differently. A generated method signature keeps the ptrcall public
  `real_t` (`f32` in the default single-precision build) and widens it to the
  canonical `f64` slot at the boundary; an engine-class signal argument is
  always Variant `f64`, because signals travel as Variants and Godot's `float`
  there is a double. Signal descriptors declare `f64`, and their typed
  emit/connect handlers use `f64`; never derive a signal argument type from a
  method's `real_t` spelling. See
  [signals.md#generated-engine-signals](signals.md#generated-engine-signals).
- Method and callable-handler arguments are call-scoped borrowed. That is a
  **call-surface policy enforced by the call adapters**, not a conversion rule:
  the adapters require both conversion paths and a call-scoped value
  (`supportsCallScoped`). A direct type crosses as a borrowed engine view; a
  converter is accepted when it declares `.from_borrowed` or is a value converter
  (borrow-like engine, no `.cleanup`); owning converters without a view are
  compile errors. `Ref(T)` has no `.from_borrowed`, so declare the borrowed raw
  pointer and take ownership with `Ref.init` inside the implementation. Typed
  container wrappers are accepted as views: the wrapper aliases the engine
  container for the call, which must not be stored or deinitialized. Virtual
  arguments are engine-defined and borrowed by construction; only methods and
  callable handlers have a call argument rule.
  The canonical rule is in
  [classdb.md](classdb.md#d4-methods-are-declared-in-one-methods-container) and
  [callables.md](callables.md#api); results are outgoing and declare ownership
  explicitly ([classdb.md#result-ownership](classdb.md#result-ownership) for
  methods, [virtuals.md#result-ownership](virtuals.md#result-ownership) for
  virtuals). See
  [ownership.md](ownership.md#engine-boundary).
- A signature that cannot support a required capability is a compile error at
  the declaration, naming the surface and the field, argument, or return value;
  a value is never silently converted without its hook.
- Non-object builtins travel by value or layout, so their ptrcall cost is a
  move on the return side. Object slots are borrowed reference storage on the
  argument side; on the return side an engine-initialized fresh-null slot takes
  its own reference for a borrowed result or adopts a transferred reference
  written raw (see [ownership.md](ownership.md#engine-boundary)). The canonical
  scalar/builtin slot layout is a separate, dependency-free ABI helper.
- A declared type may support one path only. A raw pointer is ptrcall-only; a
  type whose engine representation is ptrcall-only cannot be a property or
  signal argument. Direct support wins over a marker, so a marker cannot reduce
  a directly supported type's paths.
- `Variant` itself is special: transparent storage, no concrete Variant type.
  A property that stores `Variant` needs an explicit `.type`; a signal argument
  registers as untyped `.nil`.

## Containers and elements

The [`godot.collections`](collections.md) wrappers are declared conversion types
whose engine representation is the container builtin, so they support both
paths. A wrapper value is a **typed builtin handle** with two intents:

- **View intent** (call-scoped): `.from_borrowed` aliases the borrowed engine
  handle, so a wrapper can be a method or virtual argument. The view is writable
  reference storage but must not be stored or deinitialized; the engine owns the
  handle through the call.
- **Owning intent** (storage and results): `.from_engine` adopts the engine
  container handle, `.cleanup` releases it, and `.take_to_engine` moves it out
  for a transferred result. On the Variant path a wrapper is the ordinary
  `.array`/`.dictionary` Variant; the container's typing metadata travels with
  its handle, untouched. `to_engine` supplies the borrowed view for a copy
  destination.
- A wrapper result may be tagged `.take` or `.borrow` at runtime, so a
  `MethodResult` position needs both capabilities. No separate borrowed-view
  type exists: one wrapper serves both intents, and the position selects the
  hooks.
- Element conversion is lazy and composed by the wrapper, not the conversion
  layer: `get` uses the owned decode, and append/put/set copy one element at a
  time. A wrapper's `Element`/`Key`/`Value` declarations are property-hint
  metadata, not conversion support; they do not type an assigned container.
- `Property` container hints are separate metadata derived from the wrapper
  declarations or explicit `.element`/`.key`/`.value` options; see
  [properties.md](properties.md#typed-container-hints).

## Public queries

`godot.conversion` is the one public conversion entry point: read-only,
compile-time classification queries over the same model. It never checks,
decodes, encodes, or releases, and it needs no engine:

| Query | Answer |
|---|---|
| `Path` | one crossing path: `.variant` or `.ptrcall`. |
| `Support`, `support(T)` | `.variant` and `.ptrcall` support flags for `T`. |
| `engineType(T)` | the engine type `T` converts to; null when neither path applies. |
| `variantType(T)` | the engine representation's Variant type; null for `Variant` (transparent storage) and for types without a Variant path. |
| `engineClassName(T)` | the engine representation's class name, or empty when it is not an object pointer. |
| `canBorrowVariant(T)` | whether `T` has a borrowable Variant view for a synchronous call. |
| `requiresOwnership(T)` | whether `T` owns storage whose lifecycle must release it. |
| `canReleaseValue(T)` | whether the release path can release a decoded or stored `T`. |
| `supportsCallScoped(T)` | whether `T` can cross a call as a call-scoped borrowed argument. |

Queries classify the declared type (following a `Conversion` marker), with no
surface override or surface diagnostic; a malformed marker still fails its own
shape validation. A surface decides which capability it needs and raises its own
compile error. `supportsCallScoped` is the conversion half of the call argument
rule; the call adapters own that policy and its diagnostics (see
[classdb.md](classdb.md#d4-methods-are-declared-in-one-methods-container) and
[callables.md](callables.md#api)). Operations stay internal: normal tests import
`conversion.zig` relatively inside the hand-written test module
([architecture.md](architecture.md#internal-modules-and-test-access)).

## Not in this version

- No conversion chains and no per-class or per-surface overrides.
- No conversion for `void`, integers wider than 64 bits, many-pointers, slices,
  or plain structs without a marker.
- No conversion work at connect time: typed connect compile-checks a handler or
  member method against the declaration's (or generated descriptor's) Zig
  argument types and the void return; arguments cross through the shared call
  adapter (and this layer) when the engine invokes the handler
  ([signals.md](signals.md#connect)). Generated signal descriptors are the same
  `signal.Signal` type (same arguments, optional object pointers, marker
  identity, typed emit); discovery only scans extension classes, so Godot keeps
  registering and emitting its engine signals.
- No owning call arguments: the call argument rule requires a call-scoped view
  (`from_borrowed` or a value converter), and viewless converters stay rejected.
- No copy-to-transfer conversion: `to_engine` is read-only, and `take_to_engine`
  only serves a transferred result (a `.take` method result, a `.take`-tagged
  `MethodResult`, or a virtual result); property sets, collection writes, and
  `.borrow` results always copy.
- No user-facing decode, encode, or capability-check functions: those stay
  internal. The public facade is query-only ([Public queries](#public-queries)).

## Related

- [annotations.md](annotations.md#conversionspec) - the `Conversion` marker
  declaration surface.
- [ownership.md](ownership.md) - the `Ref`/`Owned`/borrowed model and the engine
  boundary.
- [variants.md](variants.md) - the Variant payload, declared-type operations, and
  borrowed views.
- [collections.md](collections.md) - typed container wrappers as declared
  conversion types and their ownership.
- [properties.md](properties.md#ownership-modes) - property `.set`/`.deinit`
  modes.
- [signals.md](signals.md#registration) - signal registration and emit.
- [virtuals.md](virtuals.md#refcounted-arguments-and-returns) - callback
  argument and return rules.
- [classdb.md](classdb.md#d4-methods-are-declared-in-one-methods-container) -
  method argument and result rules.
- [callables.md](callables.md#api) - callable handler/method arguments and
  results; typed signal connect is in [signals.md](signals.md#connect).
