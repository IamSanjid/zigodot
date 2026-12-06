# Typed collections

`godot.collections` provides typed handles over the engine `Array` and
`Dictionary` builtins:

```zig
godot.collections.Array(T)
godot.collections.Dictionary(K, V)
```

A wrapper owns one engine container handle and converts elements through the
internal conversion layer ([conversion.md](conversion.md)). It is a **declared
conversion type**: a `Conversion` marker maps it to `builtins.Array`/
`builtins.Dictionary` on both the Variant and ptrcall paths. It serves as a
**borrowed view** in call positions (a call-scoped alias usable as a method or
virtual argument) and as an **owning handle** in storage and result positions,
where it adopts or transfers the handle. It declares `Element` (or
`Key`/`Value`) so container hints derive automatically.

## Representation

Each wrapper is a normal Zig value type in
[src/godot/collections.zig](../../src/godot/collections.zig) with one public
`inner: builtins.Array`/`builtins.Dictionary` handle, an `Element` (or
`Key`/`Value`) type declaration for the plain element types, and a private
`Conversion` marker whose declaration name is free (`GodotConversion` here).
`annotations/property_hint.zig` reads the declarations for hints; conversion
itself needs only the marker.

- A wrapper value owns exactly one engine handle when it is owned. Copying an
  owned wrapper aliases that handle; only one copy may be deinitialized. Move it
  by assignment and leave the source alone.
- A call-scoped wrapper is a borrowed view aliasing the engine handle for the
  call; do not store or deinitialize it. The position selects the intent; there
  is no separate view type.
- The wrapper has no engine object identity or class name. On a conversion path
  it is the engine container value; otherwise it never appears in the engine
  ABI. `init()` returns it by value, `deinit()` takes `*Self`.
- `T`, `K`, and `V` are declared Zig types for element conversion: they describe
  the elements the wrapper converts, not a compile-time guarantee about the
  engine handle (see [Typing](#typing)). `Variant` as an element type or
  dictionary side means untyped.

## Declared conversion type

The wrapper's marker makes it a first-class declared type for the internal
conversion layer:

- Both paths are supported: the Variant path carries the ordinary
  `.array`/`.dictionary` Variant, and the ptrcall path carries the engine
  container handle. `Dictionary(K, V)` reports `.dictionary`, `Array(T)`
  `.array`.
- The engine type is the directly supported engine container builtin, and the
  engine class name is empty because a container is not an object. There is no
  chain: the wrapper is one declared type and the builtin is its engine
  representation.
- The marker hooks are private adapters; user code keeps the explicit
  `init`/`fromEngine`/`toOwnedEngine`/`clone` surface. The intents are the
  conversion model's:
  - view intent: `.from_borrowed` aliases the engine handle for a call-scoped
    argument; the view is writable reference storage but must not be stored or
    deinitialized, and the engine owns the handle through the call;
  - copy intent: `.to_engine` returns a borrowed view of `inner` and keeps the
    wrapper's reference; a Variant copy destination copies it;
  - storage intent: `.from_engine` adopts the engine container value the decode
    hands over, so a decoded wrapper owns that handle and `.cleanup` releases it;
  - transfer intent: `.take_to_engine` moves `inner` out for a transferred
    method result.
- A method signature accepts a wrapper argument through the view intent: the
  call adapter decodes the engine container into the call-scoped wrapper alias,
  calls the implementation, and releases nothing. The implementation must not
  store or deinitialize that view. See
  [conversion.md](conversion.md#the-conversion-marker).

## Ownership

| Member | Contract |
|---|---|
| `init()` | Creates a new empty engine container and types it; the returned wrapper owns it. |
| `deinit()` | Releases the owned handle. The wrapper is invalid afterwards. |
| `fromEngine(engine)` | Takes over an already owned handle. The caller must not release it separately. Other handles to the same container may exist; they are reference-counted separately. The wrapper does not change the handle's typing and adds no reference. |
| `toOwnedEngine()` | Returns another owned handle to the same container. The caller releases it (`builtins.Array.deinit`/`builtins.Dictionary.deinit`) or hands it to another owner, such as a builtin-typed property assignment. |
| `clone()` | New owning wrapper over an independent shallow copy (`duplicate`). |
| `.inner` | The owned handle. Do not release it while the wrapper is alive. |

Engine `Array` and `Dictionary` values are reference types: assigning or copying
a handle shares the same container, and mutations through one handle are visible
through every handle.

- `Array.fromArray` and `Dictionary.fromDictionary` are the engine copy
  constructors that add a reference: `toOwnedEngine()` shares contents with the
  wrapper while giving the caller a separately released handle, and releasing
  either handle leaves the other valid.
- `clone()` is the independent-copy operation: it uses `duplicate(.{})`, which
  copies the outer container (and its typing) while nested containers and
  objects stay shared. `clone()` is not `toOwnedEngine()`.
- The engine `array_ref` operation is deprecated since Godot 4.5 and missing
  from `disable_deprecated` builds, so no `Array.ref` is exposed; the copy
  constructor replaces it.

`toOwnedEngine` is the hand-off operation for builtin-typed property storage; a
wrapper-typed field takes the wrapper itself (see
[Property values](#property-values)):

```zig
// Builtin-typed storage: hand over another owned handle.
var numbers = godot.collections.Array(i32).init();
defer numbers.deinit();
numbers.append(1);
self.numbers_builtin.value = numbers.toOwnedEngine();

// Wrapper-typed storage: move the wrapper; do not deinit it afterwards.
var owned = godot.collections.Array(i32).init();
owned.append(1);
self.numbers.value = owned;
```

## Typing

`init()` creates the empty engine container and applies the typing metadata
before returning. `fromEngine`, `toOwnedEngine`, the conversion adapters, and
`clone()` never retype a container.

- Array: the element's engine Variant type is the array element type, and its
  engine class name the class name for object elements. A `Variant` element is
  untyped, so no `set_typed` call is made.
- Dictionary: the key and value sides are handled independently. A `Variant`
  side is untyped; when both sides are `Variant`, no `set_typed` call is made at
  all.

The engine accepts `set_typed` only on a container that is empty, not read-only,
not shared with another user, and not already typed; the type cannot change
afterwards.

Element and side types are validated at compile time by the conversion layer, so
only Variant-convertible types are accepted. Because the metadata comes from the
same declared type, a custom type with a `Conversion` marker works as an element
or side type.

Typing is engine container state, not part of the wrapper's declared type. The
lazy `get() ?T` contract is unchanged: no path verifies a taken-over handle's
element typing against `T`/`K`/`V`. An element `get` returns null when decoding
fails; `append`/`set`/`put` encode through the declared type and leave
engine-side validation to the engine.

## Property values

A wrapper is a declared conversion type whose engine representation owns
storage, so it is non-trivial for
[property ownership](properties.md#ownership-modes): a wrapper-typed `Property`
declares `.set` and `.deinit` explicitly. `.best_effort` on both is the
leak-free preset, because the setter releases the replaced wrapper through the
marker `.cleanup` hook and the cleanup mode releases it at free time.

```zig
numbers: godot.annotations.Property(godot.collections.Array(i32), .{
    .usage = .exported,
    .set = .best_effort,
    .deinit = .best_effort,
}) = .init(undefined),
```

- The field stores the wrapper itself (`value: godot.collections.Array(i32)`),
  not the bare builtin. `PropertyInfo.type` is `.array`/`.dictionary` from the
  wrapper's engine type, and the property class name is empty.
- Container hints derive automatically from `Element`/`Key`/`Value`; no
  `.element`/`.key`/`.value` options are needed. Explicit container options
  remain available for `builtins.Array`/`builtins.Dictionary` storage and merge
  per side with a wrapper's declarations (an explicit side wins, the other side
  keeps the wrapper's).
- Moving a wrapper into the field transfers the handle:
  `self.numbers.value = numbers;` leaves `numbers` moved-from, so it must not be
  deinitialized afterwards. `.Init(godot.collections.Array(i32).init, .{})` also
  works: initializers store an owned value directly.
- On engine set, the property backend's owning decode adopts the engine handle
  and the declared `.set` mode stores it, releasing the previous wrapper. On
  engine get, the borrowed `to_engine` view is copied into an owning Variant
  through the container constructor; the field keeps its handle. The hint never
  retypes an assigned container, so create typed containers with `init()` or
  `setTyped`/`setTypedAs`.
- Free-time cleanup is opt-in per class: call
  `annotations.deinitPropertyFields` from `DeinitCallback` or enable
  `ClassOptions.auto_property_cleanup`. A wrapper field left `undefined` must not
  reach cleanup.

## `Array(T)`

| Member | Contract |
|---|---|
| `init() Self` | Empty array, typed from `T`. |
| `deinit(*Self)` | Release the handle. |
| `fromEngine(builtins.Array) Self` | Takes over an already owned handle without changing its typing or adding a reference. |
| `toOwnedEngine(*const Self) builtins.Array` | Another owned handle to the same array (shared reference semantics). |
| `clone(*const Self) Self` | New wrapper over an independent shallow copy (`duplicate`). |
| `len(*const Self) usize` | Engine size. |
| `append(*Self, value: T)` | Convert `value` to a temporary Variant and append it. The temporary is released; the caller keeps `value`. |
| `get(*const Self, index: usize) ?T` | Engine copy at `index`, decoded as `T`; null when decoding fails. For an optional `T` the result is doubly optional: outer null is a decode failure, inner null is a nil value. `get` uses the owning decode intent: a managed builtin comes back owning, an object pointer borrowed, and a converter adopts the engine value its `from_engine` receives. |
| `set(*Self, index: usize, value: T)` | Convert and write the slot; the engine keeps its own copy. |

## `Dictionary(K, V)`

| Member | Contract |
|---|---|
| `init() Self` | Empty dictionary, typed from the `K` and `V` sides. |
| `deinit(*Self)` | Release the handle. |
| `fromEngine(builtins.Dictionary) Self` | Takes over an already owned handle without changing its typing or adding a reference. |
| `toOwnedEngine(*const Self) builtins.Dictionary` | Another owned handle to the same dictionary (shared reference semantics). |
| `clone(*const Self) Self` | New wrapper over an independent shallow copy (`duplicate`). |
| `len(*const Self) usize` | Engine size. |
| `put(*Self, key: K, value: V) bool` | Set an entry; false when the engine rejects the key or value. |
| `get(*const Self, key: K) ?V` | Decode the value for `key`; null when the key is missing or decoding fails. For an optional `V` the result is doubly optional: outer null is missing/mismatch, inner null is a nil value. |
| `contains(*const Self, key: K) bool` | Engine `has`. |
| `erase(*Self, key: K) bool` | Engine `erase`. |

The wrappers expose only the common operations above. While the wrapper is
alive, use the public `inner` handle for the rest of the generated builtin API
(`duplicate`, `keys`, `merge`, `resize`, ...).

## Engine metadata

The generated builtins expose these metadata operations as methods, also usable
directly on a container you create:

```zig
var array = godot.builtins.Array.init();
array.setTyped(i32, null);
array.setTypedAs(.int, null, null);

var dict = godot.builtins.Dictionary.init();
dict.setTyped(godot.builtins.String, i32, null, null);
dict.setTypedAs(.string, null, null, .int, null, null);
```

- `setTyped` is the typed Zig form. It uses `godot.builtins.Variant.typeFor(T)`
  and `reflect.classNameOf(T)`, so it covers directly supported types only: a
  type with a `Conversion` marker is not followed. A type without a Variant
  representation is a compile error; `Variant` means untyped, so an array
  `setTyped(Variant, ...)` is a no-op and a dictionary with both sides `Variant`
  is a no-op. The optional `script` argument is forwarded only for an `object`
  element/side; it is ignored otherwise.
- `setTypedAs` is the raw engine form. The collection wrappers use the declared
  type's engine Variant type and engine class name through the internal
  conversion layer, so they do follow converters. The wrappers pass no script; a
  script class is not part of their metadata.
- The C interface dereferences every metadata pointer, so null `class_name` and
  `script` arguments become an empty `StringName` and a nil Variant.
- The same engine constraints apply: empty, not read-only, unshared, and
  untyped; a class name is only valid with the `object` Variant type, and a
  script is only valid together with a class name.
- The generated builtins also read the metadata back:
  `Array.getTypedBuiltin`, `Array.getTypedClassName`, `Array.getTypedScript`,
  and the `Dictionary` key/value variants of those.

## Not in this version

- No owning wrapper call argument: an argument is a borrowed view. A method
  result transfers the wrapper via `take_to_engine` with `.result = .take` (or a
  wrapper `.take` tag) or copies it via `to_engine` with `.result = .borrow`; the
  adapter releases nothing. Virtual parameters and plain virtual returns are
  engine-defined, so a wrapper reaches a virtual only as the payload of a
  `MethodResult(T)` return whose engine type is the container builtin.
- No separate borrowed-view wrapper type: one wrapper type serves the view and
  owning intents, and the call or storage position selects the conversion hooks.
- No automatic typing of a container assigned through an engine property set:
  the hint is metadata, and the stored container keeps its own typing. Create
  typed containers with `init()` or `setTyped`/`setTypedAs`.
- No per-element inline inspector UI. The engine's default array and dictionary
  editors use the property hint metadata; custom inline editing needs an
  `EditorInspectorPlugin`.
- No iterator, sort, or batched element-conversion helpers; element conversion is
  lazy per access. Use `.inner` for the rest of the generated builtin API.
- No chain conversion: the wrapper's engine type must stay the engine container
  builtin. Container element conversion is composed by the wrapper, not by the
  conversion layer.

## Related

- [properties.md](properties.md#typed-container-hints) - the wrapper-typed
  `Property` form, the container options, and the hint strings they derive.
- [properties.md](properties.md#ownership-modes) - why wrapper fields declare
  `.set`/`.deinit`.
- [conversion.md](conversion.md) - the declared-type conversion model, the
  wrapper's hook contract, and copy vs transfer encoding.
- [ownership.md](ownership.md) - the `Ref`/`Owned`/borrow model; a decoded
  wrapper owns one reference like a `Ref`.
- [variants.md](variants.md#typed-containers) - Variant ownership and the engine
  metadata relationship.
- [build.md](build.md#live-godot-tests) - the live Godot test.
