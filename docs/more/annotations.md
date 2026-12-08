# Annotations

Annotations are optional markers. Registration detects them at compile time and
adds behavior only when present. A class with no annotations still registers.

## Markers

Every annotation family declares `pub const marker = marker.Kind.<family>`;
`kindOf`/`is` report that identity. Discovery checks the kind first, then applies
the family's own payload validation, so a lookalike struct cannot register
behavior by writing a marker value alone. A valid kind does not excuse an invalid
signal name, constant declaration, callback signature, `Property` option, method
signature, or conversion spec: each family validates its parameters in its
constructor and discovery code. `Init` is a deferred call descriptor, not a
marker, and is never discovered. `Base` declares kind `base`, but its discovery
stays structural and annotation-free in `reflect/base.zig`, so `Variant` and
registration run without annotations. `MethodResult` carries the `method_result`
kind so method and virtual validation can tell a wrapper result from a plain one.
Kind identity is the first filter for field and declaration discovery; the family
rules in the sections below remain the contract. See [classdb.md](classdb.md) for
how class-level declarations are registered.

### Marker identity

| Kind | Declared by | Role |
|---|---|---|
| `base` | `Base(Extends)` | Field wrapper: stores the engine base pointer |
| `on_ready` | `OnReady(T)` | Field wrapper: deferred initialization |
| `property` | `Property(T, options)` | Field wrapper: static engine property with generated accessors |
| `init_callback` | `InitCallback(T, f)` | Class declaration: creation/reload callback |
| `deinit_callback` | `DeinitCallback(T, f)` | Class declaration: free-instance callback |
| `notification_callback` | `NotificationCallback(T, f)` | Class declaration: notification hook |
| `signal` | `Signal(signal_name, signal_args)` | Class declaration: the unified signal descriptor (metadata, typed emit, typed connect, erased `Connection`) |
| `method` | `Method(impl, options)` | Class declaration: one engine method |
| `methods` | `Methods(tuple)` | Class declaration: method container |
| `method_result` | `MethodResult(T)` | Value wrapper: explicit result ownership for methods and virtual overrides |
| `constants` | `Constants(decls, options)` | Class declaration: integer constants, enums, bitfields |
| `property_groups` | `PropertyGroups(groups)` | Class declaration: inspector section tree |
| `conversion` | `Conversion(spec)` | Type-attached value conversion with capability hooks |
| `override` | `Override(engine_name, f)` | Class declaration: alternate Zig name for a virtual |

### `Base(Extends)`

Marks the single field that stores the engine base pointer.

- At most one `Base` field is allowed.
- Required by auto-`OnReady`.
- `initBase` stores the engine base in the marker as a borrowed parent view. The
  engine owns the base (the create-instance factory hands it over with `.take()`);
  never deinitialize the marker.
- Safe accessors: `get` on a mutable marker returns the mutable base pointer,
  `getConst` on a const marker returns a const view, and the marker carries a
  debug guard. `reflect.basePointer`/`basePointerConst` walk one marker in the
  matching constness, and `reflect.engineBasePointer`/`engineBasePointerConst`
  use them to resolve the engine base with the same mutable/read-only split.

### `OnReady(T)`

Marks a field for deferred initialization.

```zig
OnReady(Node).Node("./Child")
OnReady(String).Call(.fromLatin1, .{"..."})
OnReady(u32).Call(f, .{})
```

- `.Node(path)` requires `T` to extend `Node`; it resolves a node path from the
  `Base`.
- `.Call(func, args)` invokes a function or a method resolved on the field's
  value type. It is the shared `Init` wrapper documented below and takes the same
  argument forms; generic functions must be wrapped with
  `annotations.callComptimeArg1`.
- Creation only resets the wrapper to `value = null`; `.Node` and `.Call` do not
  run then. Resolution triggers are in
  [registration.md](registration.md#onready).
- `OnReady.get()` panics in safety-enabled builds when the value is unset. Use
  `getPtr()` / `getPtrConst()` when absence is valid.
- `initOnReadyFields(T, Base, owner, base)` resolves all marked fields manually.
- With `auto_onready = true`, registration installs this route if the class has
  a `Base` field and extends `Node`. Auto-OnReady with `OnReady` fields is a
  compile error for non-`Node` classes. Users can skip auto mode and call
  `initOnReadyFields` manually.

### `Init(T, func, args)`

Shared deferred call wrapper: it records a function and a comptime argument
tuple and exposes `call(OwnerT, Base, owner, base)`.

- Used by `OnReady(T).Call(func, args)`, resolved on `post_enter_tree` or the
  reload notification, and by the `Property` `.init` option, run during creation
  after the instance is attached.
- `func` is a function value or an enum literal naming a method on `T`, such as
  `.fromLatin1`.
- `args` elements may be plain values, `.owner`, `.base`, `{ .field = name }`, a
  function receiving owner/base pointers, or another `Init(...)` type.
- `func` must be a normal runtime function (not generic) with one parameter per
  tuple element. It must return `T` (or the child of `?T`, when `T` is optional);
  fallible functions are not accepted.

### `Property(T, options)`

Marks a field as an engine property and stores its value.

```zig
health: Property(i32, .{
    .usage = .exported,
    .hint = .range,
    .hint_string = "0,100",
}) = .init(100),

// A wrapper-typed container property: the hint derives from `Array(i32)`.
numbers: Property(godot.collections.Array(i32), .{
    .usage = .exported,
    .set = .best_effort,
    .deinit = .best_effort,
}) = .init(undefined),
```

- Options: `.usage` (required), `.name`, `.hint`, `.hint_string`, `.type`,
  `.index`, `.element`, `.key`, `.value`, `.get`, `.set`, `.read_only`, `.init`,
  `.deinit`, `.revert`. The option table and semantics are in
  [properties.md](properties.md#options).
- `.usage` accepts `enums.PropertyUsageFlags`, a named flag literal such as
  `.exported` / `.none`, or an anonymous struct of flags. Zero-usage properties
  are hidden from the editor and storage filters but are still static ClassDB
  members: raw `Object.get_property_list()` returns them with `usage = 0`, and
  engine set/get still reaches them.
- `.index` takes a non-negative integer literal and registers an indexed
  property; omitted means not indexed. The generated accessors then take the
  fixed index as their first argument. See
  [properties.md](properties.md#indexed-properties).
- Container properties: a `godot.collections` wrapper value derives the engine
  container hint (`PROPERTY_HINT_ARRAY_TYPE` / `PROPERTY_HINT_DICTIONARY_TYPE`)
  from its `Element`/`Key`/`Value` declarations, with no options:
  `numbers: Property(godot.collections.Array(i32), ...)`. For
  `builtins.Array`/`builtins.Dictionary` storage, `.element` and `.key`/`.value`
  take the same types explicitly. On a wrapper-typed property an explicit option
  merges per side with the wrapper declarations (the explicit side wins, the
  other keeps the declared type); a converter element/side resolves its hint
  through its engine representation, and `Variant` means an untyped element or
  side. These declarations do not type the stored container, retype an assigned
  container, or change conversion: set engine typing on the container itself
  with its generated `setTyped`/`setTypedAs` methods or the
  `godot.collections` wrappers. Validation and hint formats are in
  [properties.md](properties.md#typed-container-hints).
- The engine-facing `PropertyInfo.type` is `.type` when present, otherwise the
  declared type's engine Variant type; its `class_name` comes from the
  descriptor or the declared type's engine object representation. Inspector
  hints derive from the declared Zig type, not the engine type. See
  [conversion.md](conversion.md).
- Ownership is explicit per field. `.set` accepts `.best_effort` or
  `fn (*Owner, T) void`; `.deinit` accepts `.best_effort` or a custom cleanup
  hook `fn (*Owner, *T) void` (the owner plus a pointer to the stored value). A
  custom `.set` returns void and takes ownership of its decoded argument: there
  is no setter result. A custom `.get` or `.revert` value is borrowed: the
  framework copies it and releases nothing, so those hooks must return stored or
  otherwise stable values, never an owned temporary. A trivial value type may
  omit both modes; a non-trivial one (a managed builtin, `Variant`,
  `godot.ownership.Ref` or another owning wrapper, or a declared conversion type
  whose engine representation owns storage or that declares `.cleanup`) must
  declare both, or just `.deinit` when `.read_only`. A `RefCounted` value must
  use `godot.ownership.Ref(T)`; a raw `RefCounted` pointer is a compile error,
  and `godot.ownership.Owned(T)` is manual ownership, not property storage.
  `.deinit` is cleanup only and is never called by a setter. The `.best_effort`
  preset releases through the conversion marker's `.cleanup` hook, so a
  custom-named release method works; it never infers a hook from a `deinit`
  declaration. The wrapper exposes one mode-dependent cleanup method per field:
  custom hooks take the owner, `.best_effort` takes none, and `.none` is a no-op
  call; the bulk route is `annotations.deinitPropertyFields`. The preset helpers
  are `godot.annotations.property.setBestEffort`, `deinitBestEffort`, and
  `requiresExplicitOwnership`; the rules are in
  [properties.md](properties.md#ownership-modes).
- `Property(T, options).Init(func, args)` appends `.init = Init(T, func, args)`;
  chain it only once.
- `.revert` declares inspector revert metadata: `.default` materializes the
  field's comptime default, and `fn (*const Owner) T` is the explicit hook (same
  borrowed/copied rule as `.get`). `.default` rejects a missing comptime default,
  the runtime `.init` option, and owning value types;
  `registration/property.zig`'s `revertCallbacks` selects the engine callbacks
  only for classes with a revert field. See
  [properties.md](properties.md#revert-values).
- Registration is static ClassDB metadata: each field generates `get_<field>` /
  `set_<field>` accessor methods, registered as class methods before the static
  property entry (`..._property`, or `..._property_indexed` with `.index`).
  `ClassCreationInfo6` carries no dynamic set/get/property-list callbacks; the
  optional revert pair is the only property callback. Accessors are visible
  engine methods and callable from GDScript. Property names and accessor names
  share the engine member namespace with methods, signals, and constants, and
  collisions are compile errors (the class-level preflight in
  `registration/member_names.zig`); inherited engine members are checked by the
  engine at registration only. See
  [properties.md](properties.md#static-registration-and-ordering) and
  [classdb.md](classdb.md#d1-the-static-classdb-property-backend-is-the-only-property-backend).
  Backend behavior and lifetime cleanup are in [properties.md](properties.md).

### `InitCallback(T, f)`

Called during instance creation and on hot-reload recreation (see
[registration.md](registration.md#hot-reload)), after the instance is attached
and eager `Property` `.init` initializers ran. Creation sends the
post-initialize notification after it; recreation has no such step.

- Member form: receives `*T`, optional `Allocator`, optional `*Extends`.
- Static form: returns `T` or `!T`; it replaces the whole instance, so prefer
  the member form for classes that use `Base` markers or `Property` `.init`.
- On error the framework detaches and destroys the instance; creation also
  releases the constructed base through its typed handle (`deinit`), while a
  reload keeps the engine object. Before returning the error it releases fields
  that declare a custom `.init` initializer and `.deinit = .best_effort`; this
  partial best-effort pass is the only cleanup on that path. `DeinitCallback`
  does not run, custom `.deinit` hooks (`fn (*Owner, *T) void`) are skipped
  because the owner may be partially initialized, and fields without a custom
  `.init` initializer are not touched because their value may still be
  `undefined`. `InitCallback` owns its failure cleanup for everything it created
  or assigned; `.init` values whose cleanup is a custom hook still leak on this
  rare path. See
  [registration.md](registration.md#instance-lifecycle).
- The allocator is `ClassRegistration.gpa` when present, otherwise
  `instance_allocator`.

### `DeinitCallback(T, f)`

Called before the user instance is freed.

- Must be a member function.
- May accept an `Allocator`.
- Must return `void`.
- Does not free the instance; `instance_allocator.destroy` follows.
- Property fields are not released automatically at free time; release them here
  (per field through the wrapper's mode-dependent `deinit` method, or in bulk with
  `annotations.deinitPropertyFields`) or enable
  `ClassOptions.auto_property_cleanup`, which runs cleanup after this callback.
- Runs from the engine's free-instance callback: during normal destruction, and
  when a hot reload clears the old extension instance during unload. Only
  release Zig-owned values; do not call methods on the engine base.

### `Override(godot_virtual_name, f)`

Provides a virtual implementation under an alternate Zig declaration name.

```zig
pub const CursorShape = godot.annotations.Override("_get_cursor_shape", cursorShape);

fn cursorShape(self: *const @This(), at_position: godot.builtins.Vector2) i32 {
    return 0;
}
```

- The first argument is the exact engine virtual name, taken from
  `Virtual.Meta.godot_name`. `_get_cursor_shape` exists on `Control`, so this
  example class must extend `Control`.
- Registration uses the override map before falling back to declaring a Zig
  method named after the generated virtual.
- The override function must match the generated virtual signature.
- Use it when the Zig declaration name differs from the generated virtual name,
  or when the virtual name is generated with a conversion you do not want to
  depend on.

### `Conversion(spec)`

Declares how a custom value type converts to an engine type. Attach it to the
type itself under any declaration name:

```zig
const Duration = struct {
    millis: i32,

    pub const ToInt = godot.annotations.Conversion(.{
        .engine = i32,
        .to_engine = borrowEngine,
        .take_to_engine = takeEngine,
        .from_engine = makeDuration,
    });

    fn borrowEngine(self: *const Duration) i32 {
        return self.millis;
    }

    fn takeEngine(self: *Duration) i32 {
        return self.millis;
    }

    fn makeDuration(millis: i32) Duration {
        return .{ .millis = millis };
    }
};
```

- The declaration name is free; discovery scans the type's declarations for the
  `conversion` marker identity. A type may declare at most one marker, and
  lookalike declarations without that identity are ignored.
- The spec has one required key and five optional snake_case hooks; an omitted
  hook is `null`:
  - `.engine` - a type with direct conversion support;
  - `.to_engine` - `fn (*const T) BorrowedForm(Engine)`, borrowed read view;
  - `.take_to_engine` - `fn (*T) Engine`, owned transfer value;
  - `.from_engine` - `fn (Engine) T`, owned decode;
  - `.from_borrowed` - `fn (BorrowedForm(Engine)) T`, call-scoped view decode;
  - `.cleanup` - `fn (*T) void`, release of a stored value.

  The marker exports `.Engine`, `.toEngine`, `.takeToEngine`, `.fromEngine`,
  `.fromBorrowed`, `.cleanup`, and declares `marker.Kind.conversion`.
- A surface requires the capability it uses, not every hook: readable surfaces
  need `.to_engine`, storing decodes need `.from_engine` (plus `.cleanup` when
  the engine representation owns storage), call-scoped arguments need
  `.from_borrowed` or a value converter, and transferred results need
  `.take_to_engine`. A missing required hook is a compile error naming the
  surface and the field, argument, or return value. The capability table is in
  [conversion.md](conversion.md#the-conversion-marker).
- The borrowed engine form is `*const Engine` for managed and packed builtins and
  `Engine` by value otherwise. It is hook IO; surfaces never declare it. The full
  table is in [conversion.md](conversion.md#borrowed-engine-form).
- The marker constructor validates the spec shape and field names; present hook
  signatures are validated by the internal conversion layer when a surface first
  prepares the type.
- Hook semantics follow from the signatures. `to_engine` does not consume `T`
  and is the read form for copy destinations; `take_to_engine` consumes it for a
  method or virtual result, so the implementation must not use the value
  afterwards. `from_engine`'s owned value is adopted for managed and packed
  handles, borrowed for object pointers (an owning `T` retains them), and copied
  for plain/scalar values. A `from_borrowed` view aliases engine storage: it must
  not be stored or deinitialized, and must not outlive the call. `cleanup`
  releases an adopted or stored value, and is the framework release hook, never
  inferred from a declaration name. Conversion keeps no converter temporary and
  never deinitializes a hook value itself.
- The engine type cannot be `Variant` and cannot itself be a converter: there
  are no conversion chains. A marker on a type that already has direct support
  is ignored: direct support wins.
- Properties, signals, and methods consume the marker through the same internal
  conversion layer; see [conversion.md](conversion.md) for the model, capability
  rules, and examples. Virtual parameters and plain virtual returns are
  engine-defined, so a converter appears there only as the payload of a
  `MethodResult(T)` return whose engine type matches; see
  [virtuals.md](virtuals.md#result-ownership). There is no per-class or
  per-surface conversion override.
- A marker may name an owning builtin engine type (`String`, `Array`,
  `Dictionary`, ...): `from_engine` adopts the owned handle the decode hands
  over, `cleanup` releases it, and `take_to_engine` moves the handle out for a
  transferred result. A managed-engine converter can also declare
  `.from_borrowed` to become a call-scoped argument view; without it, such a type
  is limited to storage and result positions. The typed container wrappers in
  [collections.md](collections.md#declared-conversion-type) use the full set and
  are the worked example.

### `Signal(signal_name, signal_args)`

Declares one engine signal as a flat class declaration, next to `Extends`:

```zig
pub const HealthChanged = godot.annotations.Signal("health_changed", .{
    .{ "health", i32 },
    .{ "source", ?*godot.classes.core.Node },
});
```

- The first argument is the engine-facing name; the declaration name is only a
  Zig handle, so no case conversion is applied.
- `signal_args` is a tuple of `.{ "engine_arg_name", Type }` pairs in engine
  order. Names are used verbatim and must be unique inside one signal. `Type` is
  the declared Zig type: a directly supported type or a `Conversion` converter
  with `.variant` support and the readable `.to_engine` capability; `Signal`
  validates both at declaration and names the signal and argument in the error.
  `Variant` is the one untyped argument (it registers as `.nil`), while a
  property storing `Variant` needs an explicit `.type`. Declared types and
  registration metadata are in [signals.md#declaration](signals.md#declaration)
  and [signals.md#registration](signals.md#registration); emit conversion and
  the borrowed-`RefCounted` rule are in [signals.md#emit](signals.md#emit).
- Signal registration is what makes `connect`/`emit_signal` work: the engine
  resolves signals from the class signal map.
- The marker creates typed connections: `connect`/`connectOwned` (opaque
  callables; borrowed vs owning), `connectClosure`, `connectMemberFunction`, and
  `connectMemberFunctionWithObject` (compile-checked handler/method forms; the
  allocator is an explicit positional argument) return the erased `Connection`
  handle with `disconnect`/`deinit`, the local-only `detach`, the borrowed
  `callable`, and the raw engine `isConnected` query. Every route accepts the
  same engine flags (`Signal.ConnectOptions` is the engine `Object.ConnectOptions`
  type); `reference_counted` selects `.reference` (the engine owns the one-shot
  unit when `one_shot` is also requested). Flag policy, caller ownership, and the
  handle surface are in
  [signals.md#connect](signals.md#connect) and
  [signals.md#connection](signals.md#connection).
- The marker is the shared hand-written signal core's
  `Signal(signal_name, signal_args)` descriptor in `src/godot/signal.zig`;
  `annotations/signal.zig` re-exports it and `Connection` with discovery, so
  marker and generated engine-class descriptors are one type. Marker identity
  does not register generated signals (discovery only scans extension classes);
  see
  [signals.md#generated-engine-signals](signals.md#generated-engine-signals).
- A class with no signal declarations registers no signals.

### `Method(impl, options)` / `Methods(tuple)`

Declares engine methods in one class-level tuple container. The tuple holds one
`Method` per method, and the container declaration name is a free handle; a
class may declare several containers, flattened in declaration order:

```zig
pub const RegMethods = godot.annotations.Methods(.{
    godot.annotations.Method(.ping, .{ .arg_names = .{"target"} }),
    godot.annotations.Method(.version, .{ .is_static = true, .result = .take }),
    godot.annotations.Method(helperImpl, .{ .name = "helper", .arg_names = .{"value"} }),
});
```

- The first `Method` argument is an enum literal naming the implementation
  function on the class, or a direct function reference. An enum literal
  resolves the class declaration and uses its tag converted with
  `naming.comptimeConvert(.godot, .method, ...)` as the default engine name, so
  the implementation must be a `pub fn`. A direct reference requires `.name` and
  may point at a private function.
- Options: `.name` (verbatim engine name), `.arg_names` (tuple of engine
  argument names in engine order; when omitted, `"arg0"`, `"arg1"`, ... are
  registered instead), `.is_static` (default false), and `.result` (explicit
  result ownership; see the canonical policy in
  [classdb.md](classdb.md#result-ownership)).
- The signature is the Zig function. An instance method takes `*T` or `*const T`
  as its first parameter, excluded from the engine argument list; `*const T`
  also derives the const flag. A static method takes only engine arguments and
  must be marked `.is_static = true`. Functions must be non-generic and
  non-varargs, and every engine parameter and non-void return must support both
  conversion paths. Arguments are call-scoped borrowed: a direct type crosses as
  a borrowed engine view, and a converter needs `.from_borrowed` (a view) or a
  borrow-like engine without `.cleanup` (a value converter). An owning converter
  without a view is a compile error: `Ref(T)` is one, so pass its borrowed raw
  pointer and wrap explicitly inside the method. A typed container wrapper
  declares `.from_borrowed`, so it is accepted as a borrowed, call-scoped
  container handle that must not be stored or deinitialized. Owning wrappers stay
  valid for results. Signature errors, unknown options, duplicate engine names,
  and `.arg_names` count mismatches are compile errors.
- Result ownership is explicit: `.result = .take`, `.result = .borrow`, or the
  default `godot.annotations.MethodResult(T)` wrapper, whose tag decides. Void
  methods take neither and raw object results only borrow. Policy:
  [classdb.md](classdb.md#result-ownership). The same result policy and the same
  call-argument rule apply to handlers created by
  `godot.builtins.Callable.fromClosure`, whose non-void default return is also
  `MethodResult(T)` ([callables.md](callables.md#api)).
- `findMethods(T)` returns one resolved entry type per method with `name`,
  `implementation`, `Fn`, the engine-facing `Return` type (a wrapper payload is
  unwrapped), `result_mode`, `is_static`, `is_const`, `arg_count`, `arg_names`,
  and `argName(index)`. Discovery and registration are described in
  [classdb.md](classdb.md#d4-methods-are-declared-in-one-methods-container).

Registration consumes a `Methods` container's declarations and registers both
call adapters; signature, metadata, and ownership rules are in
[classdb.md](classdb.md#d4-methods-are-declared-in-one-methods-container) and
[classdb.md](classdb.md#result-ownership).

### `Constants(decls, options)`

Wraps a struct of constant declarations as a class-level declaration marker. The
declaration shape decides what registers; the marker's declaration name is free:

```zig
pub const ClassConstants = godot.annotations.Constants(struct {
    pub const MAX_HEALTH = 100;                        // loose constant
    pub const State = enum(i32) { idle, running = 3 }; // State.IDLE, State.RUNNING
    pub const Flags = bitpack struct(u32) {            // Flags.FIRST, Flags.SECOND
        first: bool = false,
        second: bool = false,
        _pad0: u30 = 0,
    };
}, .{
    .labels = .{
        .State = .{ .idle = "Idle", .running = "Run" },
        .Flags = .{ .first = "First flag" },
    },
});
```

- Loose constant names, enum variants, and bitfield fields are converted to
  engine constants (`maxSpeed` -> `MAX_SPEED`, `running` -> `RUNNING`); the
  enum/bitfield declaration name is used verbatim as the engine enum name.
- A `bitpack struct` registers each bool field as a bitfield constant with
  `is_bitfield = true`. The value comes from the real bitpack layout; internal
  `_`-prefixed fields are skipped.
- A `u64` value above the `i64` maximum is carried in the sign bit, matching the
  API contract for 64-bit constants.
- Non-exhaustive enums, non-`_`-prefixed non-bool bitfield fields, unsupported
  declarations, empty markers, and duplicate `(enum, name)` pairs are compile
  errors.
- A class may declare several `Constants` markers; their entries append in
  declaration order. A class with none registers no constants.

The second `options` argument is required; pass `.{}` when the marker declares
no labels. `.labels` is keyed by declaration name inside the `Constants` struct,
with one label per enum variant (variant name) or bitfield bool flag field (flag
field name):

- Unlabeled variants and flags keep the derived PascalCase label, so labels can
  be partial.
- Label keys must name a declaration, enum variant, or bitfield flag; labeling a
  loose integer constant, an internal `_`-prefixed field, or a non-bool field is
  a compile error.
- Label text must not be empty and must not contain `,`, `:`, `;`, or NUL; the
  engine uses them as hint-string separators. Unknown label keys are compile
  errors.
- Labels are inspector hint metadata only. Registered constant names and values
  do not change, and the marker exposes the flattened labels as `labels`. A
  property's explicit `.hint`/`.hint_string` still overrides the label-derived
  hint string.

A `Property` field's inspector hint comes from its Zig value type, so an enum or
bitpack struct works without this marker. Declaring the type here, on the same
class, adds the registered metadata (the `<Class>.<Name>` `class_name` and the
enum/bitfield usage bit) and the `.labels` hint text. Full rules, precedence, and
cross-class behavior are in
[properties.md](properties.md#enum-and-bitfield-hints).

Constants are class-level metadata written once at registration, like signals
(which also expose `emit`). See [classdb.md](classdb.md).

### `PropertyGroups(decls)`

Declares the inspector section tree for a class's visible `Property` fields.
The marker declaration name is free, at most one marker is allowed per class,
and every visible property must be listed exactly once. Nested groups become
subgroups; the nesting level sets the family and the default inspector depth,
while the optional `.prefix` and `.depth` group options override the engine name
prefix and the indent depth only. Sections are list metadata only: no field is
added and set/get never sees them. The declaration shape, ordering rules, and
compile errors are in [properties.md](properties.md#property-groups).

### `NotificationCallback(T, f)`

Called for every engine notification.

```zig
pub fn onNotification(self: *@This(), p_what: i32, p_reversed: bool) void
```

- Exactly three parameters.
- Does not free the instance.

## Module layout

The flat `godot.annotations` exports remain the declaration and lifecycle API
that user classes call:

- markers: `Base`, `OnReady`, `Property`, `PropertyGroups`, `Signal`,
  `Method`, `Methods`, `MethodResult`, `Constants`, `Conversion`, `Override`,
  and the callback markers;
- signal connect: `Connection` (`godot.annotations.Connection`), the erased
  typed-connection handle re-exported from the shared signal core
  (`signalName`/`ownerId`/`callable`/`isConnected` accessors,
  `disconnect`/`detach`/`deinit`);
- creation and lifecycle helpers: `Construct` (the typed constructor for a
  class-level `pub const construct` declaration), `initBase`,
  `initAnnotFieldsDefault`, `initPropertyFields`, `deinitPropertyFields`,
  `initOnReadyFields`, `Init` (the deferred call descriptor, not a marker),
  `callComptimeArg1` (the wrapper for a generic function used as an
  `Init`/`OnReady` callee), and the callback drivers `callInitCallback`,
  `callDeinitCallback`, and `callNotificationCallback`;
- discovery: `findSignals`, `findMethods`, `findConstants`, and
  `findOnReadyFieldNames`.

`Construct(T)` returns the zero-argument constructor a class publishes as
`pub const construct`: it constructs the class and completes
`NOTIFICATION_POSTINITIALIZE`, returning its ownership handle
(`godot.ownership.Ref(T)` for ref-counted types, `godot.ownership.Owned(T)`
otherwise); generated classes declare the same alias. Callback drivers run the
matching marker hook when present and are no-ops otherwise; registration calls
them from the engine callbacks, and a manual registry at the same points.
`findOnReadyFieldNames` reports the `OnReady` fields `initOnReadyFields`
resolves.

Two public manual-registry submodules hold the implementation and tooling
introspection behind those exports:

- `godot.annotations.property` - the `Property`/`PropertyGroups`
  implementation plus descriptor/layout tables (`descriptors`, `layout`,
  `PropertyDescriptor`, `PropertyValueType`), getter/setter/deinit
  introspection, the revert helpers (`RevertMode`, `RevertField`,
  `findRevertFields`, `hasCustomRevert`, `revertFn`, `revertValue`), the
  explicit ownership helpers (`requiresExplicitOwnership`,
  `setBestEffort`, `deinitBestEffort`), field discovery, and the cleanup
  internals.
- `godot.annotations.constants` - the `Constants` internals, constant
  discovery, and the type-hint helpers (`typeHint`, `findEnumName`) that derive
  inspector hints from a Zig value type and apply `Constants` labels.

Hand-written registration flows, tooling, and tests may drive the callbacks and
constructor directly, inspect marked fields with the discovery helpers, or read
the `property`/`constants` tables to reproduce ClassDB metadata. User classes
normally stay on the flat exports, and a manual route owns the ordering and
cleanup `ClassRegistration` would otherwise do. The facade also exports the
`marker` submodule (`marker.Kind`, `kindOf`, `is`) because discovery compares
marker identity. The conversion layer keeps its operations internal: the marker
declaration is the type-side user surface, `godot.conversion` exposes read-only
queries, and [conversion.md](conversion.md) owns the rules. The same split is
summarized in
[CONTEXT.md](../../CONTEXT.md#layout).

## Annotation initialization

`annotations.initAnnotFieldsDefault(T, Base, owner, base)` resets the
default-initialized annotation wrappers. Only `OnReady` is involved
(`value = null`); it runs no user code and resolves nothing. `Property` fields
are ordinary default-initialized wrappers and are not part of this pass.
Property `.init` creation-time initializers are separate:
`annotations.initPropertyFields` runs them during creation, after the instance
is attached and before `InitCallback` (see
[registration.md](registration.md#instance-lifecycle)).

`reflect.initFieldsDefault` is separate: it initializes ordinary Zig field
defaults after `allocator.create` and is useful outside annotations.
