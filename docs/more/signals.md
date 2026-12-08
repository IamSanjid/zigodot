# Signals

A signal is class-level metadata: a name plus a fixed argument list that Godot
resolves from the class's signal map. Registration is required (`connect` and
`emit_signal` fail for an unknown signal), and needs no callback, storage, or
instance.

## Declaration

```zig
pub const HealthChanged = godot.annotations.Signal("health_changed", .{
    .{ "health", i32 },
    .{ "source", ?*godot.classes.core.Node },
});
pub const Pinged = godot.annotations.Signal("pinged", .{});
```

- The first argument is the engine-facing name. The Zig declaration is only a
  handle, so nothing is derived from it and no case conversion happens; the
  string is authoritative.
- The second argument is a tuple of `.{ "engine_arg_name", Type }` pairs in
  engine order. Argument names are verbatim and must be unique inside one
  signal. `Type` is the **declared Zig type**: a directly supported type or one
  with a `Conversion` marker, provided it has `.variant` support and the
  readable `.to_engine` capability; `Signal` validates both at declaration,
  naming the signal and argument in a compile error. A `godot.collections` typed
  container wrapper is such a converter: it registers as the engine container
  Variant type and emits through the Variant path as an owning destination copy,
  so wrapper arguments need no ptrcall ownership handling.
- `Variant` is the one untyped argument: it registers as `VariantType.nil`, and
  emit stores its transparent storage. Every other argument derives a concrete
  Variant type; a property storing `Variant` instead needs an explicit `.type`.
- Registration never converts a value, only derives metadata; emit applies the
  conversion layer below. The argument is declared and emitted as its declared
  Zig type.
- `godot.ownership.Ref(T)` is a declared converter: it registers as `.object` and
  emits through the Variant path as a borrowed, call-scoped Variant view (the
  caller keeps its reference alive through the dispatch).
  `godot.ownership.Owned(T)` is manual ownership, not a declared type, so it
  cannot be a signal argument; declare a raw borrowed `?*T` or pass `.get()` of
  the managed object. See [ownership.md](ownership.md#the-model).
- Signals are declared flat on the class, like `Override` markers and generated
  engine-signal descriptors. Discovery collects declarations that identify as
  `Signal` markers, in declaration order; a lookalike without the marker kind is
  never discovered. Identity rules:
  [annotations.md](annotations.md#marker-identity).
- A class with no signal declarations registers no signals. Duplicate engine
  names or duplicate argument names are compile errors.
- Signals are declaration markers, not fields: they carry no per-instance state
  and cannot be a field type like `Property`.

## Registration

Registration writes the class signal map through
`classdb_register_extension_class_signal` after the class is registered.
`Registry` runs it from the per-class post-registration callback, immediately
after `classdb_register_extension_class6`, at the same initialization level; a
standalone registration must call
`godot.registration.classdb.postRegistrationCallback(T)` the same way. See
[registration.md](registration.md#class-level-metadata) and the ordering
contract in [classdb.md](classdb.md#registration-pipeline).

For every argument, registration derives the engine metadata through the
internal conversion layer:

- the declared type's engine Variant type for the `PropertyInfo` type;
  `Variant` registers as `.nil`; the declared type's engine class name for
  `class_name` (a converter whose engine type is `?*Node` registers `"Node"`),
  empty for non-object arguments including a typed container wrapper.
- a typed container wrapper argument registers as `.array`/`.dictionary`; the
  wrapper's `Element`/`Key`/`Value` declarations are property-hint metadata only
  and do not appear in the signal `PropertyInfo`. The engine container handle in
  the emitted Variant keeps its own element typing.
- the argument name is the declared engine name, verbatim; no naming conversion.

The engine copies the `PropertyInfo` entries and their strings during the call,
so registration builds stack temporaries. Unsupported argument types fail when
`Signal(...)` is declared, not during registration; registration has no
value-level failure mode, and the runtime failure is a missing registration,
which leaves `connect` and `emit_signal` reporting a nonexistent signal.
`postRegistrationCallback(T)` is null only when a class declares no methods,
signals, or constants and has no `Property` fields (generated accessors are
class-level metadata too).

## Emit

Emit lives on the self-contained descriptor: it knows its engine name, argument
list, and how to convert and emit them. Generated engine-class descriptors carry
the same typed emit (`Node.Renamed.emit(self, .{})`); the engine normally emits
its own signals, but the typed form works for re-emitting.

```zig
const TestNode = @This(); // or the class type in a method's scope

_ = TestNode.HealthChanged.emit(self, .{ self.health.get(), self });
_ = TestNode.Pinged.emit(self, .{});
```

- `emit` returns the engine `enums.Error`; `_ =` discards it. A signal that does
  not exist returns `ERR_UNAVAILABLE` rather than panicking.
- `owner` is a mutable `*T`. The engine object is resolved through the Base
  marker chain (`reflect.engineBasePointer`); emitting changes engine object
  state, so a read-only `*const T` receiver is rejected. A method or virtual
  that emits declares a mutable receiver (`self: *@This()`).
- `values` is a positional tuple in declaration order; arity and every argument
  type are compile-checked.
- Each argument reaches `emit_signal` as a Variant view. Borrowed views
  (canonical scalars, enums, bitfields, plain and managed inline builtins,
  `Variant`, object pointers including `RefCounted` pointers,
  `godot.ownership.Ref(T)`, and converters whose engine representation is an
  object pointer) alias the Zig value for the call
  ([variants.md](variants.md#ownership)). Heap-backed builtins (`Transform2D`,
  `AABB`, `Basis`, `Transform3D`, `Projection`), packed arrays, and converters
  whose engine representation is a managed builtin or otherwise owns storage
  (for example a typed container wrapper) are encoded into an owning Variant,
  deinitialized after `emit_signal` returns. Borrowed views are never
  deinitialized or stored.
- A borrowed object view pins no reference: the caller must keep its reference
  alive through `emit`. A stored `Ref` field's `.get()`, or the `Ref` itself,
  does that; a raw pointer whose owner is released or moved before the call does
  not. A deferred connection copies its arguments into the message queue, so
  deferred delivery is unaffected.
- The declaration already validated `.variant` support, so emit adds no support
  check: the conversion layer's compile-time capability check runs once per
  declared type. A custom converter argument must be an exact `T`; `to_engine`
  gives the borrowed engine view, and an engine representation that owns storage
  becomes an owning Variant. Optional object values may be `null` (emits as
  `Variant.nil`); declared-type rules are in
  [variants.md](variants.md#declared-type-conversions).
- A signal containing a converter argument is analyzed entirely at comptime: the
  declared Zig type selects the engine type for both registration and emit, so
  metadata and values cannot disagree.

## Instance-bound handles

`godot.signal(owner, .SignalName)` binds a declared descriptor to one instance
and returns a typed handle. The owner is fixed at creation, so emit and connect
calls omit it:

```zig
pub fn _ready(self: *@This()) void {
    _ = godot.signal(self, .HealthChanged).emit(.{ self.health.get(), self });

    var connection = godot.signal(self, .Pinged).connectClosure(
        godot.engine_allocator,
        .{ .context = Counter{}, .handler = onPing },
        .{},
    ) catch return;
    defer connection.deinit();
}
```

- The owner must be a mutable `*Owner`; a `*const Owner` is a compile error. The
  flat emit/connect forms take the owner per call but follow the same mutable
  rule, so a method that emits or connects also declares `self: *@This()`. The
  handle resolves the instance's engine base object once, at creation.
- The signal is resolved on the owner class and its ancestors at compile time; a
  name that is not declared as a signal on that chain is a compile error naming
  the owner class. The flat form starts from one descriptor, so it does not check
  the receiver class.
- The handle forwards every descriptor operation: `emit`, the opaque
  `connect`/`connectOwned`, and the typed `connectClosure`,
  `connectMemberFunction`, and `connectMemberFunctionWithObject`, with the owner
  omitted and every other argument unchanged. Returns, flags, handler checks,
  and persist policy are the descriptor's; `emit` returns `enums.Error` and the
  connect forms return `!Connection`. See [Emit](#emit) and [Connect](#connect).
  The handle owns nothing and needs no cleanup; deinit each returned
  `Connection` as usual.
- Generated engine classes expose the bound form as a method:
  `self.signal(.Ready).emit(.{})`. A hand-written class opts in with
  `pub const signal = godot.signal;` and then uses `self.signal(.Pinged)`.
- Use the handle in instance methods where the owner is the current mutable
  `self`: the owner argument is written once, and a missing declaration is caught
  at compile time. Use the flat form when the owner is typed as a class that does
  not declare the signal (an engine base or `Object`), or when the emitting
  object is not the receiver.

## Connect

The marker and generated engine-signal descriptors create typed connections
through one shared core and return the same erased `Connection` handle (one
non-generic type for every signal; see [`Connection`](#connection)). The opaque
callable forms take the owner pointer, the callable, and runtime
`Object.ConnectOptions` (`ConnectOptions`); the typed forms take the owner
pointer, an explicit `std.mem.Allocator`, their handler/method parameters, and
comptime `ConnectOptions`. The opaque forms differ only in who owns the input
handle:

```zig
// Borrowed: `connect` retains its own reference; the caller still owns
// `callable` and must deinit it.
var callable = ...;
defer callable.deinit();
var borrowed = try TestNode.HealthChanged.connect(self, callable, .{});
defer borrowed.deinit();

// Owning: `connectOwned` transfers `owned_callable` to the connection; never
// deinit it after this call.
const owned_callable = ...;
var owned = try TestNode.HealthChanged.connectOwned(self, owned_callable, .{});
defer owned.deinit();
```

A boxed closure from a closure options struct; the allocator is the explicit
second argument and is never a struct field:

```zig
var connection = try TestNode.HealthChanged.connectClosure(self, allocator, .{
    .context = Counter{},
    .handler = onHealth,
    .object = maybe_object,                       // optional
    .callable_options = .{ .name = "on health" }, // optional
}, .{});
defer connection.deinit();
```

A method on a borrowed target; member callable options are the `fromClosure`
options, passed directly instead of nested in a spec:

```zig
var connection = try TestNode.HealthChanged.connectMemberFunction(
    self,
    allocator,
    &state,
    onHealth,
    .{ .name = "on health" }, // callable options
    .{},                      // connect options
);
defer connection.deinit();

// Object-bound member form; the object binds as the callable object target.
var bound = try TestNode.HealthChanged.connectMemberFunctionWithObject(
    self,
    allocator,
    &state,
    onHealth,
    engine_object,
    .{ .is_valid = .object_scoped },
    .{},
);
defer bound.deinit();
```

- `connectClosure` takes one anonymous closure options struct: `.context` and
  `.handler` are required; optional `.object` selects the object-bound
  `Callable.fromClosureWithObject` constructor, and optional `.callable_options`
  sets the callable options. There is no `.allocator` field: the allocator is
  positional, and a `.allocator` field is a compile error naming the signal.
- The member connect forms take positional parameters instead of a spec:
  `connectMemberFunction` is object-less; `connectMemberFunctionWithObject`
  takes the same parameters plus the borrowed positional `object`. The comptime
  `callable_options` argument is exactly the `fromClosure` options with
  `Ctx = Callable.MemberContext(@TypeOf(target))`; there is no nested
  `.callable_options` field. Parameter contracts are on the constructors in
  `src/godot/callable.zig`, and [callables.md](callables.md) owns the
  cross-module lifecycle; a missing or unknown closure options field is a
  compile error naming the signal.
- `connect` is the borrowed opaque form: it accepts any engine `Callable` and
  retains its own reference with `Callable.fromCallable`. The caller still owns
  the passed handle and must deinit it; the `Connection` releases only its own
  reference. No arity or type validation happens.
- `connectOwned` is the owning opaque form: the caller hands over an owned
  `Callable` and no copy is made. The `Connection` owns that handle and releases
  it in `deinit`, so the caller must not deinit it after the call, on success or
  error. The callable is equally opaque.
- The engine keeps the FIRST reference-counted connect's slot flags: a repeated
  reference-counted connect of one callable only increments the slot's reference
  count, so repeated connects must reuse the same flag set. The first
  `deferred`/`one_shot`/`persist`/`append_source_object` values govern the slot,
  and later values are ignored. This is a caller contract; the connect forms do
  not validate it.
- `connectClosure`, `connectMemberFunction`, and
  `connectMemberFunctionWithObject` create the callable with
  `fromClosure`/`fromClosureWithObject` or the member constructors, then connect
  it. They transfer that internally created callable, so there is no caller-side
  handle to release. Their `connect_options` are comptime and share the persist
  hint policy: `openConnection` warns once because a custom callable cannot
  survive `PackedScene` serialization. All three validate the handler/method at
  compile time: parameters after the receiver must exactly match the
  declaration's (or generated descriptor's) argument types in declaration
  order, and the return type must be `void` (signal results are ignored). With
  `append_source_object` the engine appends the emitting object after the signal
  arguments, so the handler takes one extra trailing
  `?*godot.classes.core.Object` parameter after the declared ones. The callable
  constructors still validate the receiver, context, options, and the
  call-scoped argument rule
  ([callables.md#handler-and-result](callables.md#handler-and-result)).

Flag policy:

| Flag | Opaque `connect`/`connectOwned` (runtime) | Typed `connectClosure`/member forms (comptime) |
|---|---|---|
| `deferred` | passed through | supported |
| `one_shot` | passed through | supported |
| `append_source_object` | passed through | supported; handler takes a trailing `?*godot.classes.core.Object` |
| `persist` | accepted; forwarded as an engine hint (`openConnection` warns once when the shape cannot serialize) | accepted; forwarded as an engine hint (`openConnection` warns once because a custom callable cannot serialize) |
| `reference_counted` | passed through; returns a `.reference` handle | supported; returns a `.reference` handle |
| `reference_counted` + `one_shot` | passed through; returns a `.reference` handle (the engine owns the one-shot unit) | supported; returns a `.reference` handle (the engine owns the one-shot unit) |

- A plain one-shot connection (`one_shot` without `reference_counted`) is
  removed by the engine on its first emission. The handle stores no one-shot
  state: a later `disconnect`/`deinit` asks the engine `isConnected`, sees false,
  and skips the engine disconnect; `deinit` still releases the callable exactly
  once.
- `reference_counted` with `one_shot` returns the same `.reference` shape. It
  owns one engine reference unit under the same `released` gate as a normal
  reference: `disconnect`/`deinit` cancel a pending unit before any emission,
  and after an emission attempt one engine decrement. The engine exposes no
  per-unit consumed query, so if the consumed unit's slot still holds other
  units the decrement hits a surviving one (units are fungible, matching raw
  `Object.disconnect`/GDScript); if the slot is gone the `isConnected` guard
  turns the call into a silent no-op, where GDScript/gdext report an engine
  error.
- Every connect form returns `!Connection`, the same erased type for every
  signal; runtime flags select `.plain` or `.reference`. The signal name stays
  comptime in the descriptor; the handle borrows that literal and caches its
  generated static `StringName` for `disconnect`/`isConnected` (see
  [`Connection`](#connection)). The owner follows the emit rule (a mutable `*T`
  engine or extension class instance); its engine base object is connected.
- On error the form releases the callable it holds before returning. There is
  no flag-rejection error: every flag combination is forwarded, and `persist`
  only warns when the shape cannot serialize. An engine connect failure returns
  `error.ConnectionFailed` (the engine has already printed its error). `connect`
  releases only its retained copy, so the caller's original handle is untouched
  and still needs its `deinit`; `connectOwned` transferred ownership, so the
  caller must not deinit it on the error path either; the typed forms release
  the callable they created. On success the `Connection` owns its callable
  reference until `deinit`, or until `detach` releases that reference while the
  engine connection stays live.

### Persist policy

| Form family / shape | `persist` behavior |
|---|---|
| every route | accepted; forwarded to the engine as a hint; `openConnection` warns once when the shape cannot survive serialization, otherwise the connect is silent |

`persist` (`CONNECT_PERSIST`) asks the engine to serialize a connection into a
`PackedScene`, so it only matters when a scene is saved and reloaded. The engine
serializes only a standard Node→Node object-method connection, so
`openConnection` is the single technical-persistability check: a standard
object-method `Callable` (`isStandard()`) with a non-null `Node` target,
connected on a `Node` emitter, is persistable and silent; custom
closure/member callables and any other non-Node shape emit one `std.log.warn`
naming the signal and still run the connect. There is no hard error, no
callable release, and no typed-form-specific check; the warning is
informational.

### Generated engine signals

Codegen emits one descriptor per own engine class signal and an `Extends.<Name>`
alias for each inherited signal:

```zig
pub const ChildEnteredTree = signal_mod.Signal("child_entered_tree", .{
    .{ "node", ?*Node },
});
```

- The generated side carries the resolved descriptor data: engine name and
  argument declarations. `signal.zig` supplies `name`, `args`, `ConnectOptions`,
  marker identity, typed emit, the connect forms and checks, the flag policy, and
  the erased `Connection`; generated class files import it relatively. Codegen
  also appends one shared `signal` method per class, the instance-bound handle
  described in [Instance-bound handles](#instance-bound-handles), and no
  per-signal wrappers or connect/emit policy. Connect through the descriptor
  forms, the `signal` method, or `Object.connect` directly. See
  [architecture.md#what-is-generated](architecture.md#what-is-generated).
- Argument types are the codegen spellings (`?*Node`, `builtins.String`, `i64`,
  `f64`, packed-array builtins, ...). An engine `float` argument is always
  `f64`: signal arguments travel as Variants, where the Godot API `float` is a
  double, so the ptrcall public `real_t` spelling does not apply. Object-pointer
  arguments are declared optional because engine callables reject non-optional
  object-pointer handler parameters; the engine still passes the object, so a
  typed handler receives `?*Node` and delivery fills it.
  ([conversion.md](conversion.md#variant-and-ptrcall-consequences)).
- The owner rule is the same as emit: a mutable `*T` engine or extension class
  instance, resolved through the Base chain, so a descriptor inherited on a
  derived class connects that derived instance. Connecting changes engine object
  state, so a `*const T` owner is rejected.
- Marker identity does not register a generated descriptor: discovery
  (`findSignals`) only scans extension classes, and Godot registers and emits its
  own engine signals. Typed emit and typed connect still work (see
  [Emit](#emit)); manual emission can also use `Object.emitSignal` with a
  `StringName`.

```zig
var connection = try godot.classes.core.Node.Renamed.connectClosure(self, allocator, .{
    .context = Counter{},
    .handler = onRenamed,
}, .{});
defer connection.deinit();
```

The raw bindgen class keeps typed signal argument fields; codegen resolves them
into the descriptor.

### `Connection`

`signal.Connection` is the handle type for one engine connection, re-exported to
marker users as `godot.annotations.Connection`; generated engine signals return
the same type. It is one non-generic `union(enum)`, so every signal shares one
storable handle type: exactly `plain` and `reference` variants, each carrying
the same private nested `Metadata` (the static signal `StringName`, the owner
instance id, and one owned callable). `reference` adds only the
`released: bool` gate (default false); it stores no flags bitpack and no
one-shot state; the engine owns the connect flags and the one-shot unit.
`Metadata` is private because it carries the owned callable and a raw copy does
not retain; Zig still exposes its fields, so treat the payload as opaque: use
`callable`, and never deinit a copied callable (deinit-once is a caller rule the
type cannot enforce).

- There is no comptime signal-name parameter and no `Connection("name")` factory:
  the handle borrows the descriptor's `[:0]const u8` literal and every connect
  form returns that same `Connection`. Inference is typical:
  ```zig
  var pinged: godot.annotations.Connection = try TestNode.Pinged.connectClosure(self, allocator, .{
      .context = Counter{},
      .handler = onPing,
  }, .{});
  defer pinged.deinit();
  pinged.disconnect(); // optional early disconnect
  _ = pinged.isConnected(); // raw engine liveness query
  ```
- Public surface: `disconnect`, `deinit` (the standard Zig cleanup), `detach`
  (release only this handle's callable reference), `callable`, `signalName`,
  `ownerId`, and `isConnected`. There is no public `isReleased`; `deinit` is the
  full cleanup, and `detach` deliberately skips the engine disconnect, so it is
  not a `release` duplicate. `signalName` returns the cached static `StringName`
  (never deinitialize it), and `ownerId` returns the owner `ObjectInstanceID`
  (never a pointer, so it stays valid after owner death). Accessor naming:
  [style.md#names](style.md#names).
- `detach` consumes the handle: it releases only this handle's callable
  reference and leaves the engine connection and its units live, so the owner
  keeps emitting after the local handle is gone. Never `deinit` or use a
  detached handle:
  ```zig
  var pinged = try TestNode.Pinged.connectClosure(self, allocator, .{
      .context = Counter{},
      .handler = onPing,
  }, .{});
  pinged.detach(); // handle consumed; the engine connection keeps firing
  ```
- `callable` returns a borrowed `*const Callable` into the handle's own
  metadata: no retain, no copy, so never `deinit` it and never keep it past
  the handle's move or consume (`detach`/`deinit`).
- `isConnected` is the raw engine liveness query, not a handle-state query: it
  resolves the owner by instance id and returns the engine `Object.isConnected`
  answer for this callable and signal, or false when the owner is gone. It does
  not consult `released`: a reference handle that released its own unit still
  reads connected while the slot holds another, and reads disconnected once the
  engine dropped the slot (a consumed one-shot) or the owner stops resolving.
- `plain` stores no liveness flag, so nothing can desync: an already-disconnected
  handle, a connection dropped outside the handle (`Object.disconnect` or engine
  teardown), a consumed plain one-shot slot, and repeated `disconnect` calls are
  all no-ops with no engine error print. `deinit` runs that disconnect and
  releases the callable exactly once. The engine matches the callable rather
  than the handle, so `plain` has no one-way release gate: after `disconnect`,
  reconnecting an equal callable on the same owner/signal makes the old handle's
  later `deinit` disconnect the new unit. Deinit a plain handle before
  reconnecting an equal callable; the type cannot enforce this.
- `reference` owns one engine reference unit, one-shot included: it sets
  `released` before the engine call, and that bool is the only handle-side gate,
  so `disconnect` + `deinit` cannot double-decrement from the same handle. Unit
  identity is not tracked, so after a one-shot emission the handle cannot tell
  whether its unit survived; a later disconnect decrements one surviving unit or
  silently no-ops when the slot is gone. `released` gates only this handle's own
  decrement; `isConnected` reports the slot, not the handle. The bool is plain
  state, not atomic: a handle is single-owner and not shared across threads.
- `disconnect` resolves the owner by instance id; a dead owner returns
  immediately, which is what makes `deinit` after owner death safe. Both
  variants then use the cached static name and call the engine `disconnect` only
  when the engine `isConnected` query reports the connection live; an
  already-gone slot is a silent no-op, where GDScript/gdext report an engine
  error. Each variant stores the cached static `StringName` for its comptime
  signal name and never destroys it; connect, emit, `disconnect`, and
  `isConnected` share the generated `StringName.fromComptimeLatin1` cache, and
  the handle builds no runtime name.

### Connect-time validation

| Form | Compile-time validation |
|---|---|
| `connect` | none (callable is opaque); every flag combination is passed through, and `persist` warns through `openConnection` when the shape cannot serialize |
| `connectOwned` | none (callable is opaque, and it transfers ownership); every flag combination is passed through, and `persist` warns through `openConnection` when the shape cannot serialize |
| `connectClosure` | closure options struct shape (required `.context`/`.handler`, optional `.object`/`.callable_options`, no `.allocator` field); arity and exact declared argument types; `void` return; with `append_source_object`, one extra trailing `?*godot.classes.core.Object`; `persist` is accepted (one `openConnection` warning plus an engine hint, never a compile error) |
| `connectMemberFunction` | same handler/method checks as `connectClosure` against the method parameters after the receiver |
| `connectMemberFunctionWithObject` | same as `connectMemberFunction`, with the positional `object` bound as the callable object target (this is where `.is_valid = .object_scoped` is accepted) |

The table applies to marker and generated descriptors alike; a mismatch is a
compile error naming the signal and argument.

## Argument rules

Emit converts each declared argument through the same internal conversion layer
properties and virtuals use; accepted forms and type mapping are the
declared-type rules in [variants.md](variants.md#declared-type-conversions) and
[conversion.md](conversion.md#variant-path). Emit adds no separate coercion, nil
rule, object reduction, or result transfer: a signal argument is a copy
destination, so the declared value keeps ownership. A converter argument carries
the declared Zig type; the engine representation comes from the marker for both
metadata and emit. A typed container wrapper argument stays an ordinary
`.array`/`.dictionary` Variant whose handle carries its own element typing; the
Variant path has no decoded wrapper reference to release.

## Receiving: no chain conversion back

The `connectClosure`/`connectMemberFunction`/`connectMemberFunctionWithObject`
forms validate a handler against the declaration or generated descriptor, so a
typed handler receives exactly the declared Zig argument types, decoded through
the call-argument rule as for methods (enforced by the call adapters). An opaque
`Callable` connected with `connect`/`connectOwned` (or `Object.connect`)
declares its own argument types and does not consult the `Signal` declaration,
so a mismatch is an engine call error at emit, not a compile error. See
[callables.md](callables.md#api) and [Connect](#connect).

Without a handler, a Zig receiver gets the engine argument `Variant` and extracts
it with `Variant.asDeclared(T)`, using the same declared-type rules as emit; no
automatic reverse registration exists. For a converter argument, decode the
engine representation with `Variant.asDeclared(Engine)` and call the marker's
`fromEngine`; the decode/encode operations are internal, and `godot.conversion`
exposes only read-only queries.

- `Variant.asDeclared(*X)` resolves an engine object back to the extension
  instance through `EngineBaseType(X).asInstance(X)`, which looks the binding up
  under a token derived from the Zig type (`EngineBaseType(X).typeToken(X)`) and
  installed by `attachInstance`.
- Resolution is exact-class for extension types. Asking for `*Y` on an `X`
  instance returns `null` rather than reinterpreting memory, so there is no
  unsafe cast to guard.
- Engine object pointers use `Object.isClass`, so a Variant holding a subclass
  is accepted for an engine-declared argument; the declared runtime class is
  checked. Converting an engine `Node` back to `X` requires the object to be an
  X instance and X to be registered.
- Because there is no chain cast, `Variant.typeFor(*X)` reports only `.object`;
  a declared surface derives the same Variant type from the engine
  representation and carries no per-class metadata or cast path.
- The Variant path runs a converter's `from_engine` on the Variant's owning
  decode; the declared type adopts the engine value or copies what it keeps, and
  no intermediate is released. A receiver that stores the result owns it as its
  declared type. See
  [conversion.md](conversion.md#ownership-direction).

## Not in this version

- Generated engine-class descriptors are not discovered or registered; marker
  identity has no registration effect for them.
- Opaque `connect`/`connectOwned` callables are not signature-checked; a wrong
  arity or type is caught at emit, not connect.
- `persist` cannot round-trip a typed connection: the
  typed forms accept the flag, but their custom callables have no serialized
  method form, so `openConnection` warns at connect time. Scene persistence
  needs `connect`/`connectOwned` with a standard Node method `Callable` (see
  [Persist policy](#persist-policy)).
- No per-unit connection tracking after a one-shot reference emission (see
  [`Connection`](#connection)).
- No named/struct argument form; `emit` takes a positional tuple.
- No generated per-signal connect policy or wrappers: codegen emits the
  `signal_mod.Signal` descriptor call and one shared `signal` method per class.
- No vararg signals (Godot signals have a fixed arity).
