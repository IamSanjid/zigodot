# Generator ABI and conversion rules

Both backends follow this contract: Godot GDExtension ABI compatibility first,
then the codegen-facing convenience types.

## Primitive mapping

| Godot API type | Public binding/codegen type | Ptrcall slot |
|---|---|---|
| `int` | per `meta`: `i8`/`u8`/`i16`/`u16`/`i32`/`u32`/`i64`/`u64`/`u32` (`char32`); no meta -> `i64` | `i64`, except `meta:"uint64"` -> `u64` |
| `float` (`meta` absent/`float`) | `real_t` (`f32`/`f64` by `build_configuration`) | `f64` |
| utility `float` | `f64` | `f64` |
| `float` (`meta:"double"`) | `f64` | `f64` |
| `bool` | `bool` | `u8` |
| `void`, `Nil` | `void` | none |
| normal enum | binding enum alias | `i64` |
| bitfield | bitpack struct | `i64` |
| `Variant` | binding/codegen Variant | pointer to the value |
| class pointer | `?*Class` return, `*Class` arg | pointer-to-pointer |
| builtin | binding/codegen builtin extern struct | pointer to the value |
| native struct | `bindings.native.X` / `native.X` | pointer to the value |
| `Object` | class pointer | pointer-to-pointer |

`real_t` comes from `build_configuration`: `float_32`/`float_64` -> `f32`,
`double_32`/`double_64` -> `f64`. It selects public float precision and builtin
struct layout, not the ptrcall slot width: a public `f32` float is converted to
an `f64` slot at the binding boundary, and `meta:"double"` is a public `f64`.

Builtin struct members use the selected configuration's `meta` spelling
directly: `meta:"float"` is always C++ `float` (`f32`) and `meta:"double"` is
always C++ `double` (`f64`). `real_t` members are emitted as `float` in
single-precision configurations and `double` in double-precision ones. Fixed
C++ floats such as `Color` stay `meta:"float"`/`f32` in both.

Utility functions are C++ `double` operations, so their public `float`
signatures are `f64` in both backends regardless of `build_configuration`.

Engine-class signal descriptors are not ptrcall signatures: signal arguments
travel as Variants, so an API `float` signal argument is always `f64` regardless
of `real_t` (see
[generator-codegen.md#engine-signal-descriptors](generator-codegen.md#engine-signal-descriptors)).

## Ptrcall argument slots

Class methods use `object_method_bind_ptrcall`; builtin methods use
`PtrBuiltInMethod`.

| Argument kind | What is passed in `ConstTypePtr` |
|---|---|
| `int` | pointer to an `i64`, except `meta:"uint64"` -> `u64` |
| `float` / `double` | pointer to an `f64` |
| `bool` | pointer to a `u8` (`0`/`1`) |
| normal enum | pointer to an `i64` backing slot |
| bitfield | pointer to a canonical `i64` slot |
| builtin value | pointer to the builtin value |
| class pointer | pointer to the class pointer (pointer-to-pointer) |
| `RefCounted` in a virtual | `Ref<T>` storage, not a raw object pointer |
| `Variant` | pointer to the Variant value |

Canonical slot width is independent of `build_configuration`: normal enums and
packed bitfields use the canonical `i64` slot regardless of public 32/64-bit
backing width.

Plan surfaces record the canonical slot as an `abi.Scalar` fact on the arguments
and returns that cross the ptrcall ABI, and plan verification checks that fact
against the resolved type before output. Codegen builtin plans keep public
spellings only and leave the slot unrecorded, so those renderers use the public
type.

Hand-written code applies the same rule in `src/godot/abi.zig`: `readArgument` /
`writeReturn` marshal a value from its Zig type, while generated bindings keep
their own inline conversions and stay independent of the hand-written layer.

## Return values

- Class pointer returns are optional `?*Class`; builtin returns are values.
- `Variant` returns are initialized with `.nil` before the engine call.
- Constructors leave the destination `undefined` because the engine constructor
  initializes it.
- Non-trivial returned builtins (`String`, `StringName`, `NodePath`, `Array`,
  `Dictionary`, `Callable`, `Signal`, packed arrays) are initialized with
  `.init(dispatcher)` before the engine call.
- Primitive, POD builtin, pointer and enum results stay `undefined` until the
  engine writes them.

Codegen converts returns at the binding boundary:

- class pointer -> conditional `@ptrCast`
- builtin -> `fromBinding`
- `Variant` -> `Variant.fromBinding`
- float return -> `f64` slot converted to public `f32`/`f64`
- bool return -> `u8` slot converted to `bool`
- ints -> canonical slot; narrow public ints use `@intCast` and `uint64` uses the `u64` slot
- enums/native -> direct

## Optional arguments and defaults

Compile-time defaults are stored directly in the options struct as non-optional
fields: primitives, enums, bitfields, `Color`, `Vector2`/`2i`, `Vector3`/`3i`,
`Vector4`/`4i`, `Rect2`, and `Rect2i`. Bindgen uses `opt.field` in place instead
of reconstructing an `actual_*` copy; enum and bitfield fields are still
converted to their ptrcall slots. Codegen keeps the same options shape and its
`toBinding()` assigns those fields directly, calling `toBinding()` only for
builtin values such as Color/Vector/Rect.

`model/defaults.zig` parses each default once into `ParsedDefault` facts. Bindgen
plans store `value`, `inline_default`, `needs_deinit` and `empty_constructor`,
and record binding-call result initializers as `TypeUse.result_init`; codegen
plans record `inline_default` and the options shape. Renderers emit those facts
and do not re-read the raw declaration text for them; verifiers compare the
facts with the declared type and literal.

Runtime-owned defaults (`String`, `StringName`, `NodePath`, `Array`,
`Dictionary`, `Callable`, `Signal`, packed arrays, `Variant`, `RID`, class/native
pointers) stay optional and are reconstructed by bindgen when needed.
`Transform2D`/`Transform3D` defaults also stay optional: their layouts are
ABI-correct, but binding-facing fields (`x`/`y`/`origin`, `Basis.x/y/z`) and
hand-written storage fields (`columns`, `Basis.rows`) do not match.

Default ownership:

- `String` / `StringName` / `NodePath` literals, and empty `String()`,
  `StringName()`, and `NodePath()` values, use cached `fromComptimeLatin1`
  values and must not be deinitialized.
- `Array`, `Dictionary`, `Callable`, `Signal`, packed arrays, and typed
  containers are deinitialized after the binding call only when bindgen
  constructed the default itself.
- Caller-provided option values remain caller-owned; generated bindings do not
  deinitialize them.
- `Variant` defaults use `.nil` and need no deinit.

`String` has no static-buffer constructor, so `String.fromComptimeLatin1` copies
once and caches for the process lifetime; `StringName` uses `is_static = true`
and reuses the literal buffer; `NodePath.fromComptimeLatin1` builds one NodePath
per unique literal and caches it for the process lifetime, deinitializing its
temporary `String.fromLatin1` input right after construction because NodePath
copies the parsed contents. `String.fromLatin1` is the owned runtime constructor
for dynamic Latin-1 data; cached values are intentionally never deinitialized.

`String` and `NodePath` literals are built from the cached constructors:

```zig
String.fromComptimeLatin1(dispatcher, "...")
NodePath.fromComptimeLatin1(dispatcher, "...")
```

These caches are lazy process-lifetime globals. First initialization is
thread-safe (one caller constructs while others wait) and values are never
destroyed; construction is short and must not re-enter the same
`fromComptimeLatin1` cache.

Returned `String`/`NodePath` values from engine calls are caller-owned and still
require deinit when done.

## Variant object access

A class returned inside a `Variant` is not automatically downcast:

```zig
const object = variant.as(*Object) orelse return null; // borrowed *Object
const node: *Node = @ptrCast(object);
```

Typed extraction is `Variant.as(T)` / `Variant.as(*T)` on the hand-written
codegen Variant: `null` on a tag mismatch, no conversion. The raw binding Variant
keeps internal `asInt`/`asCallable` accessors for generated vararg returns. The
ABI allows no subclass inference, so the caller must use the correct class type.

## Virtual methods

- Required virtuals are metadata only (no convenience wrapper); optional
  virtuals get wrappers.
- Inherited optional virtuals forward through the binding class to the parent
  wrapper.
- Virtual `self` follows `method.is_const`.
- Registration callback casting belongs to the library layer, not codegen.

## Varargs

The two backends split the contract. Codegen wrappers take `vargs: anytype` and
accept a tuple or comptime-known array of supported Zig values. The hand-written
`variant_args.zig` encodes each value into a codegen Variant, either a
call-scoped borrowed view or an owned copy, and the wrapper bridges the encoded
array into binding Variants for the binding call:

```zig
var encoded_vargs = variant_args.varArgs(vargs);
defer encoded_vargs.deinit();

var binding_vargs: [vargs.len]bindings.builtins.Variant = undefined;
inline for (encoded_vargs.get(), 0..) |value, i| {
    binding_vargs[i] = value.toBinding();
}
```

`deinit` releases the owned encoded entries after the synchronous binding call;
borrowed entries stay untouched. `toBinding` copies the codegen Variant bytes
into the binding Variant array, so the encoded array must stay alive through the
bridge loop.
Scalars, object pointers, optionals with a borrowable child, and plain inline
builtins are borrowed; managed and packed builtins passed by value, Zig vectors,
and values that need an owning converter form are copied. Raw arrays and enum
literals are compile errors. The public contract is in
[variants.md#vararg-calls](../../../docs/more/variants.md#vararg-calls).

This applies to class, generated-builtin, and utility varargs. Fixed arguments
use the same conversions as non-vararg wrappers.

Bindgen wrappers take `vargs: anytype` where every element is already a raw
binding Variant. Class and builtin wrappers convert fixed typed arguments with
the raw `Variant.borrow` helper and append pointers to the caller's `vargs`
after them, where `fixed_count` is the number of fixed arguments:

```zig
inline for (0..vargs.len) |i| {
    if (@TypeOf(vargs[i]) != builtins.Variant) @compileError("vargs: should only contain 'Variant' types.");
    args[fixed_count + i] = @constCast(&vargs[i]);
}
```

Utility wrappers write fixed arguments as ptrcall slots and store pointers to the
caller's binding Variants in the same `ConstTypePtr` array.

Unsupported vararg return types fail generation with
`error.UnsupportedVarargReturn`. Bindgen validates fixed argument types against
the raw `Variant.borrow` subset up front, so an unsupported future API type
fails generation with `error.UnsupportedVarargFixedArgument` rather than a lazy
compile error. A defaulted fixed argument on a vararg method fails the lowered
verifier with `error.UnsupportedVarargDefault`; a virtual hook argument with a
default fails with `error.UnsupportedVirtualDefault`.
