# Virtual methods

Virtual registration is metadata-driven. Users write normal Zig methods with the
generated virtual signature; [registration/virtuals.zig](../../src/godot/registration/virtuals.zig)
supplies the C callback. No wrapper per virtual is required.

## Generated metadata

Codegen emits two signature groups plus metadata:

```zig
pub const Virtual = struct {
    pub const Required = struct {
        pub const _getWidth = *const fn (self: *const Texture2D) callconv(.c) i32;
    };

    pub const Optional = struct {
        // Engine-defined types: object pointers are raw borrowed pointers;
        // builtins/Variant travel by value as borrowed aliases. The return slot
        // takes its own reference to a returned `RefCounted` object.
        pub const _getImage = *const fn (self: *const Texture2D) callconv(.c) ?*Image;
    };

    pub const Meta = struct {
        pub const _getWidth = .{ .hash = 123, .static = false, .godot_name = "_get_width" };
        pub const _getImage = .{ .hash = 456, .static = false, .godot_name = "_get_image" };
    };
};
```

- `Required` and `Optional` are the registration categories.
- `Meta` supplies the engine hash, staticness, and exact `godot_name` from the API JSON.
- No binding-level function types are emitted.
- The generated signature uses public Zig types matching the engine ABI: object
  pointers are raw borrowed pointers (`?*Class`), builtins and `Variant` travel
  by value, and `RefCounted` returns are `?*Class`.
- The generated callable wrappers that invoke a virtual from Zig are ordinary
  generated methods, so a `RefCounted` engine result comes back as
  `ownership.Ref(Class)`. Only user override signatures stay raw pointers.
- The ABI slot width is inferred from the Zig type, not stored per virtual.

## User declaration

```zig
pub const Extends = godot.classes.core.Texture2D;

pub fn _getWidth(self: *const @This()) i32 {
    return 64;
}
```

Rules:

- Required virtuals must be declared; missing is a compile error.
- Optional virtuals are registered only when declared; otherwise the engine uses
  the base implementation.
- Non-static virtuals must take `*T` or `*const T` as the first parameter.
- Remaining parameter types must match the generated virtual type. Object
  pointers stay raw borrowed; by-value builtins/`Variant` arguments are borrowed
  aliases. A non-void return is either the exact generated type (`RefCounted`
  stays `?*Class`, not `godot.ownership.Ref(Class)`) or `MethodResult(T)` whose
  engine type equals it; see [Result ownership](#result-ownership).
- Functions must not be generic.
- Static virtuals have no self parameter.
- An alternate Zig declaration name may be provided with
  `godot.annotations.Override("_engine_name", fn)`. That marker declares
  `marker.Kind.override`; discovery checks the kind and still validates the
  function against the generated virtual signature
  ([annotations.md](annotations.md#marker-identity)).

## Lookup

`Virtuals.collect(T, Base)` returns the declared entries with a specialized
callback:

```zig
pub const Entry = struct {
    name: [:0]const u8,        // Zig declaration name
    godot_name: [:0]const u8,  // engine-facing name
    hash: u32,
    callback: interface.ClassCallVirtual,
};
```

The result is a comptime static slice: the entry table and its specialized
callbacks are produced during analysis, not allocated per class or instance.

`get_virtual_func` compares `p_name` and `p_hash` against these entries. `entry.godot_name` comes directly from `Virtual.Meta`; registration does not re-run a naming conversion:

```zig
if (p_hash == 0 or p_hash == entry.hash) {
    if (name.opEqlStringName(&StringName.fromComptimeLatin1(entry.godot_name))) {
        return entry.callback;
    }
}
```

`get_virtual_func` selects by name and hash. The engine queries it once per
virtual name and object, then caches the returned function pointer in that
object's `_gdvirtual_*` slot; later dispatches call the cached pointer and do
not re-enter the name lookup.

## Inherited virtuals

Generated `Virtual.Required`, `Virtual.Optional`, and `Virtual.Meta` include
inherited virtuals, and the callback self type is the derived class even when the
declaration originated in a base class. Required inherited virtuals must still
be declared on the concrete class; optional ones are registered only when
declared.

## Callback ABI

Godot calls:

```zig
fn callback(
    p_instance: interface.ClassInstancePtr,
    p_args: [*c]const interface.ConstTypePtr,
    r_ret: interface.TypePtr,
) callconv(.c) void
```

- `p_instance` is the user extension instance (`T`), not the engine base pointer.
- `p_args` excludes self.
- For static virtuals, `p_instance` is unused and `p_args[0]` is the first
  argument.

All virtual argument/return marshalling goes through the internal conversion
layer's ptrcall path: the callback decodes each argument as a borrowed view and
encodes the implementation result into the engine slot (transferred for a plain
value or `.take`; a plain object result is borrowed and the slot takes its own
reference; `.borrow` copies or retains), and nothing is released after the
callback. The canonical slot layout comes from
[abi.zig](../../src/godot/abi.zig), the dependency-free helper also available as
`godot.abi`, which decides the slot from the Zig type:

- `float` / `real_t` -> `f64` slot + `@floatCast`
- normal integers -> `i64` (or `u64` when the integer is u64)
- enums -> their canonical integer slot (`i64`; `u64` for a 64-bit unsigned backing)
- packed bitfield structs -> canonical `i64` slot
- `bool` -> `u8`
- everything else -> its declared layout

This mapping is not virtual-specific: registration validates ptrcall support for
every parameter and non-void return, and `virtuals.zig` supplies only the
callback shape.

`Variant` parameters and returns travel here as ptrcall slot values (a pointer to
Variant storage), never through the Variant call path; real virtuals such as
`Control._getDragData() -> Variant` and
`AnimationMixer._post_process_key_value(..., Variant) -> Variant` do this. The
Variant call path exists only for registered extension methods.

## Result ownership

A virtual result is encoded into the engine return slot and the callback releases
nothing. Scalar, plain, and heap-backed builtin results copy into the slot;
managed or packed builtins and `Variant` transfer their handle or payload
(below). A raw object return is borrowed only: the slot takes its own reference
to a returned `RefCounted` object, so the implementation must keep the object
alive elsewhere and a fresh object cannot be transferred this way. The marker's
`.cleanup` hook is a storage release hook, not a result hook: a transferred
result belongs to the engine destination, so no callback runs `.cleanup` for it.

A plain managed or packed builtin or `Variant` result (and a `.take` wrapper
payload) is a transfer: the adapter moves its handle or payload into the slot,
which owns it; do not use it after returning. Return an owned value. Returning
a field's `String`, `Array`, or `Variant` by value transfers a handle the field
still owns, so the slot and the field both release it, corrupting the refcount
or double-freeing the payload; the same applies to returning a borrowed
by-value argument. Compile time cannot distinguish a field or argument alias
from an owned copy because both have the same value type. Make an owned value
with an owning constructor or copy: `String.fromString(field)`,
`Array.fromArray(field)` (new owning handle) or `Array.duplicate(.{})`
(independent copy), or `Variant.clone()`.

A non-void virtual may instead declare `MethodResult(T)` to state the choice at
the return site. `T` must be non-void, `conversion.engineType(T)` must equal the
generated virtual return type, and `T` must support the ptrcall path:

- `MethodResult(godot.ownership.Ref(Class))` is valid where the generated return
  is `?*Class`; the wrapper's `.take` moves the owned reference into the slot and
  `.borrow` lets the slot take its own. A managed return accepts
  `MethodResult(builtins.PackedStringArray)` and the like.
- `.take` transfers the payload; `.borrow` keeps it owned by the implementation
  and the slot copies or retains it. A wrapper over a raw object-pointer `T` has
  only `.borrow`. The adapter never deinits a borrowed result; the `.borrow`
  temporary rule (safe vs leaking cases and the user rule) is canonical in
  [classdb.md#result-ownership](classdb.md#result-ownership).
- The adapter encodes `.take` with the ptrcall transfer path, `.borrow` with the
  copy path, and a plain return with the encoder for its type (value results
  transfer; a plain raw object result uses the borrowed slot reference rule). It
  never deinits the implementation result. Mechanics:
  [conversion.md](conversion.md#encode-destinations).
- Virtual parameters are unchanged: exact generated types, borrowed for the
  call. Virtuals have no `.result` option; the wrapper is the declaration form.

```zig
pub fn _instantiate(_: *@This()) godot.annotations.MethodResult(
    godot.ownership.Ref(godot.classes.core.AudioEffectInstance),
) {
    return .{ .take = godot.classes.core.AudioEffectInstance.construct() };
}
```

## RefCounted arguments and returns

The virtual ABI stores `RefCounted` values differently: arguments arrive as
engine reference pointers and returns are written into engine-owned reference
storage. The internal ptrcall layer handles that: an argument slot is borrowed
engine-owned reference storage, so the decoded argument is a borrowed pointer; a
return slot is engine-owned reference storage, so writing gives the slot its own
reference. A `construct()` result is already referenced, so the write adds a
second reference instead of adopting the creation reference. See
[ownership.md](ownership.md#engine-boundary).

For the generated signature and for user code this means:

- Arguments stay raw and borrowed (`?*Class` or `*Class`), valid for the call;
  take `godot.ownership.Ref(Class).init(pointer)` before keeping one.
- A plain return stays raw and borrowed: declare `?*Class` (or `*Class`) and
  return an object you keep alive elsewhere. The callback's conversion write
  gives the engine slot its own reference; the implementation keeps its own and
  releases nothing afterwards.
- A plain raw return cannot hand over a fresh object (see
  [Result ownership](#result-ownership)): `construct()` owns the creation
  reference, the slot's write adds another, and returning `construct().take()`
  raw leaks it. Wrap the return: `MethodResult(Ref(Class))` with `.take` moves
  the owned reference into the slot; `.borrow` lets the slot take its own.
- Return a borrowed pointer you keep alive elsewhere (for example `.get()` of a
  stored `Ref`): your reference is untouched and the slot takes its own. To keep
  a newly constructed object too, store the `Ref` (or the `Owned` for a
  non-`RefCounted` class) in your state and return `.get()`, and do not hand the
  same creation reference out twice. The ownership model is stated in
  [ownership.md](ownership.md#the-model).

Registered extension methods are the other side of the same boundary; their
result policy is canonical in [classdb.md](classdb.md#result-ownership). Only
plain virtual override signatures are fixed to raw pointers; `MethodResult(T)`
states take/borrow explicitly.

## Do not use upcast/downcast here

`upcast`/`downcast` are user-facing conveniences; virtual slots already have the
static ABI type, so a `downcast` would add an engine class lookup for no ABI
benefit.

## Variant and non-trivial builtins

Every virtual argument is a borrow: object pointers are borrowed pointers, and
by-value builtins/`Variant` are borrowed value aliases. The engine owns the
storage and cleans it up after the callback. Never deinitialize or store an
argument value; copy it if it must outlive the call (`String.fromString`,
`Variant.clone`, etc.). A stored alias is a use-after-free/double-release bug,
not a leak: the callback acquired no reference.

Return values move into the engine slot. Godot's virtual thunk default-constructs
the return temp before calling the extension, so the callback writes directly
into `r_ret` and does not deinitialize it afterwards. Managed or packed builtins
and `Variant` have their handle/payload bytes moved into the slot; scalars, plain
builtins, and heap-backed builtins are value copies; object pointers follow the
reference-slot rule above (a plain raw object return is borrowed and the slot
takes its own reference). A `.borrow` wrapper result is the copy case. The
callback never releases the result; ownership rules, including field-alias
transfers and `.borrow` temporaries, are in
[Result ownership](#result-ownership) and [ownership.md](ownership.md).
`RefCounted` plain returns are raw borrowed pointers: the slot takes its own
reference and the callback has no wrapper to release.
