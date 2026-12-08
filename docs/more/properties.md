# Properties

`Property` is an opt-in field annotation that exposes a Zig field as an engine
property. Inspector hints derive from the declared value type, so enum,
bitfield, and object pointer fields need no hint options. The backend is static
ClassDB registration: one generated accessor method per field, then the static
property entries. The only `ClassCreationInfo6` property callbacks are the
optional inspector revert pair (`property_can_revert_func` /
`property_get_revert_func`), installed when a field declares `.revert`.
Bindgen/codegen play no part. Declared types, property metadata, and set/get
values go through the internal conversion layer; see
[conversion.md](conversion.md).

## Why a field type

`Property` is a **direct field type**, like `OnReady`, not a separate
`pub const` declaration:

```zig
health: godot.annotations.Property(i32, .{
    .usage = .exported,
    .hint = .range,
    .hint_string = "0,100",
}) = .init(100),
```

This keeps the property and its storage together and makes discovery a normal
struct-field scan; there is no naming dictionary or separate declaration.

Every field keeps an ordinary field default (`.init(...)`) where the value type
allows one; `reflect.initFieldsDefault` assigns it during instance creation.
Values that cannot be a comptime field default, such as runtime-constructed
builtins, use the `.init` option instead: `annotations.initPropertyFields` runs
those initializers eagerly during creation (see
[Creation-time initializers](#creation-time-initializers)).

## Type shape

```zig
pub fn Property(comptime T: type, comptime options: anytype) type
```

The returned wrapper:

- stores `value: T`
- exposes `init(value: T) Self`
- exposes Zig-side `get()`, `set(...)`, and `setRaw(value)` accessors for the
  stored value (not the engine accessors). `get()` returns a shallow copy: an
  owning handle or wrapper is aliased without retain or copy, so do not deinit
  the returned copy. `set` follows the declared `.set` mode: `.plain` assigns,
  `.best_effort` releases the stored value and takes the new one, and a custom
  `.set` takes `(owner, value)` and calls the hook. `setRaw(value)` is plain
  assignment with no convert, retain, or release, for values needing no cleanup.
- exposes `getPtr() *T` / `getPtrConst() *const T` for the stored address. Use
  them to pass a non-container owning wrapper or a managed builtin without
  copying (for example `Variant.borrow(T, field.getPtrConst()).get()`).
- exposes a `deinit` cleanup method derived from the `.deinit` mode: a custom
  hook's method takes the owner pointer (`field.deinit(owner_ptr)`), a
  `.best_effort` field's takes no arguments (`field.deinit()`), and a field with
  no mode has a no-op call.
- exposes `PropertyFor = T`
- exposes the original `options` plus normalized option constants (`name`,
  `usage`, `hint`, `hint_string`, `variant_type`, `read_only`, `index`,
  `has_custom_get`, `has_custom_set`, `has_custom_init`, `has_custom_deinit`,
  `revert_mode`)
- reports `has_custom_set` / `has_custom_deinit` as true only when the option
  holds a function value; `.best_effort` is a mode, not a custom accessor
- exposes `marker = marker.Kind.property` for discovery

Unknown option names, wrong option value types, a missing `.usage`, and invalid
accessor shapes are compile errors.

## Options

| Key | Type | Required | Meaning |
|---|---|---|---|
| `usage` | `enums.PropertyUsageFlags`, a named flag literal, or an anonymous struct of flags | yes | Engine property usage flags |
| `name` | `?[:0]const u8` | no | Exact engine property name; defaults from the field name |
| `hint` | `enums.PropertyHint` or an enum literal such as `.range` | no | Inspector hint; derived from the value type or container declarations/options when both `.hint` and `.hint_string` are omitted ([Property hints](#property-hints)), else `.none` |
| `hint_string` | `[]const u8` | no | Inspector hint string; derived for enum/bitfield/object types and container properties (wrapper declarations or options) when both `.hint` and `.hint_string` are omitted, else empty; copied at comptime |
| `type` | `interface.VariantType` or an enum literal such as `.object` | no | Explicit engine Variant type; defaults to the declared type's engine Variant type |
| `index` | non-negative integer literal | no | Fixed engine property index for the indexed registration path, exposed as `Property(T, options).index` and `PropertyDescriptor.index`; omitted means not indexed (`-1`). See [Indexed properties](#indexed-properties) |
| `element` | `type` | no | Element type of an `Array` property; derives the container hint. Requires the property's engine type to be `godot.builtins.Array`. Optional for a wrapper-typed property, which derives it from the wrapper's `Element` declaration; an explicit value overrides only that side. See [Typed container hints](#typed-container-hints) |
| `key`, `value` | `type` | no | Key/value types of a `Dictionary` property; derive the container hint. Require the property's engine type to be `godot.builtins.Dictionary`; either side may be declared alone. Optional for a wrapper-typed property, which derives them from `Key`/`Value`; explicit options override only their own side. See [Typed container hints](#typed-container-hints) |
| `get` | `fn (*Owner) T` or `fn (*const Owner) T` | no | Custom getter; defaults to reading the field value. The returned value is borrowed: the engine path copies it and the backend never releases it |
| `set` | `.best_effort` or `fn (*Owner, T) void` | no for trivial types; yes for non-trivial writable types | Write mode. `.best_effort` applies the type-driven preset; a function is a custom setter that returns void and takes ownership of the decoded value (there is no setter result). Omitted on a trivial type means plain assignment. A `read_only` field has no setter. See [Ownership modes](#ownership-modes) |
| `read_only` | `bool` | no | Rejects engine set dispatch while keeping the getter; cannot be combined with `.set` |
| `init` | `Init(T, func, args)` type from `annotations/init.zig` | no | Eager creation-time initializer for the stored value |
| `deinit` | `.best_effort` or `fn (*Owner, *T) void` | no for trivial types; yes for non-trivial types | Cleanup mode for the per-field `Property.deinit` method and `deinitPropertyFields`. `.best_effort` applies the type-driven preset; a function is a custom cleanup hook receiving the owner and a pointer to the stored value. Omitted on a trivial type is the `.none` mode: no cleanup, and `Property.deinit` is a no-op call. Omitted on a non-trivial type is a compile error. See [Ownership modes](#ownership-modes) |
| `revert` | `.default` or `fn (*const Owner) T` | no | Inspector revert value: `.default` materializes the field's comptime default, a function is the explicit hook. The hook result is borrowed and copied into the engine-owned Variant. Inspector metadata only; the engine owns the callbacks. See [Revert values](#revert-values) |

There is no `.export` key (`export` is a Zig keyword), no separate `.ownership`
option (`.set`/`.deinit`, with `.read_only` deciding writability, are the
ownership declaration), and no group option. Sections are declared once per class
with `PropertyGroups`; see [Property groups](#property-groups).

## Indexed properties

`.index` registers the property through the engine's indexed property path:

```zig
indexed_value: godot.annotations.Property(i32, .{
    .usage = .exported,
    .index = 9,
}) = .init(0),
```

- `.index` is a non-negative integer literal; omitting it means `-1` (not
  indexed). A negative value or a non-literal value is a compile error.
- The engine stores the fixed index with the property and passes it to the
  registered accessor. An indexed getter is `fn (*Owner, index: i64) Value`; an
  indexed setter is `fn (*Owner, index: i64, value: Value) void`. Non-indexed
  accessors take no index argument.
- `Object.set`/`Object.get` pass the fixed index to the accessor, so property
  set/get round-trips without the caller knowing the index. The generated body
  ignores the argument: the field is fixed storage, not an element table.
  A direct engine call must still pass the index first because that is the
  registered signature; any accepted integer reaches the same field.
- `.read_only` combined with `.index` registers the getter accessor and a
  getter-only property, so engine set dispatch reports false.
- The index is property metadata only. It does not make the field a container or
  add per-index storage; array/dictionary values remain one container field.
- It is not object array access. Godot's indexed properties are named
  properties that share an accessor with a fixed compile-time index (the native
  `ADD_PROPERTYI` pattern); the engine never exposes `obj[i]` element syntax.
  GDExtension also has no `add_property_array`/count API. For element access, use
  a typed `Array`/`Dictionary` property and index the value in script or Zig.

## Ownership modes

`.set`, `.deinit`, and `.read_only` are the ownership declaration. `.set` and
`.deinit` each accept `.best_effort` or a function; neither accepts `null` or a
default spelling.

The value type decides whether the modes are required. A type is **non-trivial**
when `godot.annotations.property.requiresExplicitOwnership(T)` is true:

- a managed builtin (`godot.builtins.isManaged`, generated from the engine
  `has_destructor` flag: `String`, `StringName`, `Array`, `Dictionary`, ...);
- `Variant`;
- a declared conversion type whose engine representation owns storage, or which
  declares a `.cleanup` hook; this covers `godot.ownership.Ref` and the
  `godot.collections` wrappers.

Everything else is **trivial**: scalars, enums, bitfields, plain value builtins
(`Vector2`, `Color`, ...), non-`RefCounted` object pointers, and conversion types
that own nothing after decode. Classification follows the declaration and its
marker capabilities, not a `deinit` declaration name.

A `RefCounted` value must be stored as `godot.ownership.Ref(T)`: a raw
`RefCounted` pointer is borrowed and is rejected as a property value type at
compile time. Non-`RefCounted` object pointers stay valid borrowed storage.
`godot.ownership.Owned(T)` is manual ownership for unparented objects, not
property storage: it has no `Conversion` marker. See
[Ownership](ownership.md#the-model).

Rules:

- Trivial type: both options may be omitted. Omitted `.set` writes `.value` by
  plain assignment; omitted `.deinit` is the `.none` mode: cleans nothing, and
  the wrapper's `deinit` method is a no-op call.
  `.best_effort` is accepted and behaves as the preset below.
- Non-trivial writable type: `.set` and `.deinit` are both required, each
  `.best_effort` or a function. Leaving either one out is a compile error.
- Non-trivial `.read_only = true`: there is no setter; `.deinit` is required.
  `.read_only` with any `.set` is a compile error.
- A setter never calls a `.deinit` function; cleanup runs only through the
  per-field `Property.deinit` method or a `deinitPropertyFields` pass (directly
  or via `ClassOptions.auto_property_cleanup`). Replacing the old value is
  entirely the `.set` mode's job. The `.best_effort` setter releases the
  previous value through the conversion layer's release helper (the marker
  `.cleanup` hook for a converter, `deinit` for a direct managed builtin or
  `Variant`) while replacing it; that is setter behavior, not the `.deinit`
  option.

A custom `.deinit` hook is a normal `fn (*Owner, *T) void`: it receives the owner
and a pointer to the stored value (`&field.value`). The owner is there for
cleanup that depends on sibling state; the value pointer is the storage to
release. The hook replaces the preset rather than running on top of it and is
available in the bulk `deinitPropertyFields` walk and through the wrapper's
mode-dependent `deinit` method (see [Explicit cleanup](#explicit-cleanup)).

The examples cover a scalar with both options omitted, plus `String` and `Ref`
properties with explicit best-effort modes. There is no implicit default for a
`Property` field; owning fields declare an owned initial value, normally
`.init(Ref(T).empty)` for a null wrapper:

```zig
const ResourceRef = godot.ownership.Ref(godot.classes.core.Resource);

// Trivial: no modes; writes are plain assignment, cleanup does nothing.
health: godot.annotations.Property(i32, .{
    .usage = .exported,
}) = .init(100),

// Managed builtin: writable and cleanup modes are explicit.
label: godot.annotations.Property(godot.builtins.String, .{
    .usage = .exported,
    .set = .best_effort,
    .deinit = .best_effort,
}).Init(.fromLatin1, .{"hero"}),

// RefCounted value: the preset releases the replaced wrapper through the marker cleanup.
target: godot.annotations.Property(ResourceRef, .{
    .usage = .exported,
    .set = .best_effort,
    .deinit = .best_effort,
}) = .init(ResourceRef.empty),
```

### `.best_effort`

The preset is a per-field opt-in. Its setter releases the previous value through
the conversion layer's release helper (the marker `.cleanup` hook for a
converter, `deinit` for a direct managed builtin or `Variant`) and takes
ownership of the new one; everything else is plain assignment. Cleanup applies
the same helper to the stored value; a value converter without `.cleanup` owns
nothing and does nothing.

The setter takes ownership: pass a separately owned value, never the currently
stored one (the engine setter always decodes a fresh owned value). A raw
`RefCounted` pointer field retains the replacement before releasing the old
reference. The setter and cleanup halves share one classification, so an owning
converter (including `Ref` and the container wrappers) is leak-free with no
custom functions. A converter that adopts engine storage must declare
`.cleanup`; descriptor validation rejects a storing converter without one.
Store `godot.ownership.Ref` or write custom functions when reference release is
wanted.

The public helpers behind the preset live in `godot.annotations.property`:

```zig
const property = godot.annotations.property;
property.setBestEffort(T, &field, value);
property.deinitBestEffort(T, &field);
if (property.requiresExplicitOwnership(T)) { ... }
```

`setBestEffort` and `deinitBestEffort` are the preset bodies. Use them directly
only when a function `.set`/`.deinit` needs the same behavior, or when tooling
must apply the same classification; the option values are the normal
declaration surface.

## Usage flags

Use the generated Godot flags directly. There is no separate usage enum or
mapping layer.

`enums.PropertyUsageFlags.exported` is the storage + editor preset.
`enums.PropertyUsageFlags.default` is engine `PROPERTY_USAGE_DEFAULT`, which
currently has the same bits. Arbitrary combined flags are allowed; the backend
does not pattern-match the presets.

Accepted forms:

```zig
.usage = .exported,                              // named flag literal
.usage = godot.enums.PropertyUsageFlags.exported, // generated value
.usage = .{ .storage = true, .editor = true },   // explicit flags
.usage = .none,                                  // hidden from the property list
```

Semantics:

- Every field is a static ClassDB member, so set/get dispatch works for every
  usage combination. Usage bits decide list visibility and engine consumers, not
  membership.
- Zero usage: the property is hidden. It is still a ClassDB member, so the raw
  `Object.get_property_list()` result includes it with `usage = 0`; the editor
  and serialization filter by usage bits, which is why it disappears from the
  inspector and storage. Do not rely on it being absent from the raw list.
- Non-zero usage: the engine's property list includes it; without a
  `PropertyGroups` marker the entries are in field declaration order, otherwise
  the marker's section order applies.
- Only the usage bits decide visibility. No other flag combination is special.

`Object.set`/`Object.get` dispatch through the class's ClassDB member table and
resolve a property member to its registered accessors; the property list is
introspection metadata, not the dispatch table. That is why a hidden property
stays reachable programmatically while staying out of the inspector and
serialization.

## Property groups

Inspector sections are declared once per class with a `PropertyGroups` marker,
not per field. The marker declaration name is free:

```zig
// The fields declare engine names matching the section prefixes below.
health: godot.annotations.Property(i32, .{
    .usage = .exported,
    .name = "combat/health",
}) = .init(100),

stamina: godot.annotations.Property(i32, .{
    .usage = .exported,
    .name = "vitals/stamina",
}) = .init(50),

pub const Groups = godot.annotations.PropertyGroups(.{
    .{
        .name = "Combat",
        .prefix = "combat/",                     // optional engine name prefix
        .depth = 0,                              // optional inspector indent override
        .fields = .{ "health" },                 // direct fields, listed order
        .groups = .{
            .{ .name = "Vitals", .prefix = "vitals/", .depth = 1, .fields = .{ "stamina" } },
        },
    },
});
```

- At most one marker is allowed per class, and it must declare at least one
  group.
- `.name` is required and must not be empty. `.prefix` and `.depth` are optional
  section options; `.fields` and `.groups` are optional tuples; unknown keys in
  a group declaration are compile errors.
- `.prefix` is a `[]const u8` engine name prefix for the section's fields,
  copied at comptime and empty by default. It must not contain `,` (the engine's
  prefix/depth separator) or NUL; those are compile errors. The engine uses it
  to trim the shared prefix from the section's labels and to decide when the
  section ends, so it must match the engine names of the fields below; a
  mismatch makes the inspector leave the section for those properties. It never
  changes a registered property name.
- `.depth` is a non-negative integer literal overriding the inspector indent
  depth; a negative, non-literal, or greater-than-`maxInt(i32)` value is a
  compile error (the engine parses the depth as a signed 32-bit integer).
  Omitted means the group's nesting level (top-level 0, its subgroups 1, and so
  on). It overrides only the indent: a nested section still registers as a
  subgroup, so `.depth = 0` does not turn it into a top-level group.
- `.fields` entries are Zig field names on the class, not engine property names.
- The marker is authoritative: every visible `Property` field (`usage != 0`)
  must be listed exactly once. Hidden properties may be omitted.
- Unknown field names, hidden properties, duplicate listings, and sections with
  no fields anywhere below them are compile errors.
- Ordering is the section entry, its direct `.fields` in listed order, then its
  child `.groups` depth-first. Direct fields therefore always precede child
  sections inside one section; field declaration order is not preserved across
  sections.
- Nesting sets the section family: a top-level group registers through
  `classdb_register_extension_class_property_group`, its child groups through
  `..._property_subgroup`, depth-first. There is no parent-name option; the tree
  position is the parent.
- Names are verbatim engine strings. No naming conversion or uniqueness check
  applies, so two sections may share a name.
- Each section is registered in `property.layout(T)` order. The engine appends
  the section to the class's ordered property list, between the field entries
  around it: `PROPERTY_USAGE_GROUP` or `PROPERTY_USAGE_SUBGROUP` exactly,
  `type = NIL`, `PROPERTY_HINT_NONE`, and a hint string built from the prefix
  and effective depth: `""`, `"<prefix>"`, `",<depth>"`, or
  `"<prefix>,<depth>"` (for example `"combat/"` and `"vitals/,1"`). A section is
  a list entry, not a class member: it never reaches set/get.
- The resolved registration order is available at comptime as
  `godot.annotations.property.layout(T)`; each `Section` carries `name`,
  `prefix`, `depth`, and `is_subgroup`.
- Without a marker, the visible fields are registered (and therefore listed) in
  field declaration order. Hidden properties follow the layout entries in
  declaration order; see [Static registration and ordering](#static-registration-and-ordering).

The marker declares `marker.Kind.property_groups`; discovery checks that
identity and applies every rule above. See
[annotations.md](annotations.md#marker-identity).

## Property hints

Hints derive from the declared Zig value type, or from the container options for
a container property, independently of `Constants`. A same-class `Constants`
declaration adds the registered enum/bitfield metadata (`class_name` and the
matching usage bit), and its `.labels` override the derived hint-string labels.

These rules apply to every type-derived hint:

- The hint applies to every property. A hidden property (`usage == 0`) keeps the
  derived hint/class name for its raw ClassDB entry but gets no added usage and
  stays hidden.
- Setting either `.hint` or `.hint_string` disables the type-derived hint and
  the registered enum/bitfield enrichment, even when the value is `.none` or an
  empty string. The explicit values are used verbatim.
- Scalar and plain builtin value types (`Vector2`, `Color`, `String`, ...) have
  no type-inherent hint. A container property derives its hint from the
  wrapper's `Element`/`Key`/`Value` declarations or from explicit
  `.element`/`.key`/`.value` options; a builtin-typed container property without
  options gets no hint.
- Hints change inspector UI and engine documentation, not storage, conversion,
  or registration.

### Enum and bitfield hints

| Zig value type | Hint | Hint string example |
|---|---|---|
| exhaustive `enum` with variants | `PROPERTY_HINT_ENUM` | `"Idle:0,Running:3"` |
| `bitpack struct` with bool flag fields | `PROPERTY_HINT_FLAGS` | `"First:1,Second:2"` |

- The hint comes from the type declaration itself, including generated Godot
  core enum and bitfield types. Labels are PascalCase from the Zig field names,
  and values are the declared enum values or bitpack masks, joined with commas.
  For a bitpack struct only `bool` fields contribute; `_`-prefixed and non-bool
  fields are ignored. A type with no variants or bool flag fields gets no hint.
- When the same class declares that exact type in one of its `Constants`
  markers, the property also gets `class_name = "<Class>.<Name>"` and
  `PROPERTY_USAGE_CLASS_IS_ENUM` or `PROPERTY_USAGE_CLASS_IS_BITFIELD`, which
  makes engine documentation typed. That marker's `.labels` option replaces the
  derived label text for the variants and flag fields it names; unlabeled items
  keep their PascalCase text, and a property `.hint`/`.hint_string` still wins.
  Label rules: [annotations.md](annotations.md#constantsdecls-options).
- An enum or bitpack type that is unregistered, or declared on another class,
  gets the hint string only: no `class_name`, no added usage bit, and engine
  docs show an int. The editor still gets the dropdown or flag checkboxes. A
  type declared (and labeled) on another class keeps its type-derived labels.
- The property stays an int in storage and conversion; `Constants` owns the
  registered enum/bitfield values.
- `Constants` declaration rules: [annotations.md](annotations.md#constantsdecls-options);
  registration decision: [classdb.md](classdb.md#d5-integer-constants-come-from-zig-enums-and-bitfields).

### Object pointer hints

The class behind an object pointer value type selects the picker hint, for
engine and extension classes:

| `C` in `*C` / `*const C` / `?*C` / `?*const C` | Hint | Hint string | `class_name` |
|---|---|---|---|
| inherits `Node` | `PROPERTY_HINT_NODE_TYPE` | class name | class name |
| inherits `Resource` | `PROPERTY_HINT_RESOURCE_TYPE` | class name | class name |
| any other class (plain `Object`, non-`Resource` `RefCounted`, ...) | none | empty | class name |

- The hint string and `class_name` are the class's registered name: the engine
  class name for an engine class, the registered extension class name for an
  extension class.
- A class that inherits neither `Node` nor `Resource` gets no picker hint;
  `class_name` is still set, and registration keeps its own class-name fallback.
- Optional and `const` pointer forms resolve the same way.
- An owning `godot.ownership.Ref(C)` property derives the same hint from its
  conversion engine pointer `?*C`: `Ref(Resource)` gets the resource picker and
  the `Resource` class name. Other owning wrappers resolve through their engine
  type the same way (`annotations/property_hint.zig` `resolveConverted`).

### Typed container hints

A container-valued property declares the engine element typing it describes. A
`godot.collections` wrapper-typed property derives it from the wrapper's
declarations:

```zig
numbers: Property(godot.collections.Array(i32), .{
    .usage = .exported,
    .set = .best_effort,
    .deinit = .best_effort,
}) = .init(undefined),

resources: Property(godot.collections.Array(?*godot.classes.core.Node), .{
    .usage = .exported,
    .set = .best_effort,
    .deinit = .best_effort,
}) = .init(undefined),

scores: Property(godot.collections.Dictionary(godot.builtins.String, i32), .{
    .usage = .exported,
    .set = .best_effort,
    .deinit = .best_effort,
}) = .init(undefined),
```

`builtins.Array`/`builtins.Dictionary` storage declares the same metadata with
the explicit container options:

```zig
plain_array: Property(godot.builtins.Array, .{
    .usage = .exported,
    .element = i32,
    .set = .best_effort,
    .deinit = .best_effort,
}) = .init(undefined),

plain_dict: Property(godot.builtins.Dictionary, .{
    .usage = .exported,
    .key = godot.builtins.String,
    .value = i32,
    .set = .best_effort,
    .deinit = .best_effort,
}) = .init(undefined),
```

Rules:

- Wrapper-typed property: the value type is the wrapper, a declared conversion
  type whose engine type is the container builtin. Hint resolution reads the
  wrapper's public `Element` (or `Key`/`Value`) declarations; no container option
  is needed. A missing dictionary side is untyped, a `Variant` side is untyped,
  and a non-type declaration is ignored. Contract:
  [collections.md](collections.md).
- Builtin-typed property: `.element` requires the property's engine type to be
  `godot.builtins.Array`; `.key`/`.value` require `godot.builtins.Dictionary`.
  Combining `.element` with `.key` or `.value` is a compile error.
- Explicit `.element`/`.key`/`.value` options are also allowed on a wrapper-typed
  property and merge per side: an explicit side wins, the other side keeps the
  wrapper's `Element`/`Key`/`Value`. They never replace the whole container
  resolution.
- Option values are types, not values. Each element or side must have Variant
  conversion support; a type without it is a compile error naming the property
  and option.
- `.key` and `.value` may be declared independently; a missing side is untyped.
  `Variant` on any side means untyped.
- Storage follows the declared value type: builtin storage keeps the container
  builtin, wrapper storage keeps the wrapper (which owns the handle).
  `PropertyInfo.type` is `.array` or `.dictionary` in both cases.

Hint derivation depends only on the element or side type, not on where it was
declared: wrapper declarations and explicit options resolve through the same
rules.

| Declared element/key/value type | Hint | Example hint string |
|---|---|---|
| scalar or plain builtin (`i32`, `String`, `Vector2`, ...) | `PROPERTY_HINT_ARRAY_TYPE` (31) | `Array(i32)` -> `"2/0:"` |
| enum / bitfield | 31 | `"2/2:Idle:0,Running:3"` / `"2/6:First:1,Second:2"` |
| `?*Node` | 31 | `"24/34:Node"` |
| `?*Resource` | 31 | `"24/17:Resource"` |
| another object class | 31 | `"24/17:<Class>"` |
| dictionary key and value typed | `PROPERTY_HINT_DICTIONARY_TYPE` (38) | `Dictionary(String, i32)` -> `"4/0:;2/0:"` |
| key typed, untyped value | 38 | `"4/0:"` |
| untyped key, value typed | 38 | `";2/0:"` |
| `Variant` element, or both dictionary sides `Variant` | none | empty |

- Each side is encoded as `<Variant.Type>/<PropertyHint>:<hint string>` using
  the engine numeric values: `INT` 2, `STRING` 4, `OBJECT` 24; hint values
  `NONE` 0, `ENUM` 2, `FLAGS` 6, `RESOURCE_TYPE` 17, `ARRAY_TYPE` 31,
  `NODE_TYPE` 34, `DICTIONARY_TYPE` 38. Dictionary sides are joined with `;`,
  and an empty side is untyped. This is the engine container type-string format
  documented on `PROPERTY_HINT_ARRAY_TYPE` and `PROPERTY_HINT_DICTIONARY_TYPE`.
- Object elements use the node picker hint for `Node` classes, the resource
  picker hint for `Resource` classes, and the resource hint with the class name
  for other object classes. The class name is the engine representation's class
  name; for an extension class it is the registered name.
- Enum and bitfield elements reuse the scalar enum/bitfield labels in the side's
  hint string, including a same-class `Constants` marker's explicit `.labels`
  (the owning class supplies them like a scalar enum property). A converter
  element or side resolves through its engine representation, so a converter
  whose engine type is an enum or bitfield keeps the enum/flags hint string
  instead of falling back to the struct's plain representation. Unlike a scalar
  enum property, the container property does not get the same-class
  `<Class>.<Name>` `class_name` or the enum/bitfield usage bit, because its
  declared value type is the container.
- Precedence follows [Property hints](#property-hints): explicit `.hint` or
  `.hint_string` disables all derivation, hidden properties still derive for
  their raw ClassDB entry, and an explicit container option overrides only that
  side.

The engine array editor reads the element spec and constrains element editors to
the declared type (node picker for `Node`, resource editor for `Resource`, a
resource picker with the class name otherwise, runtime type when untyped); the
dictionary editor uses the key and value specs. A custom per-element UI needs an
`EditorInspectorPlugin`; this repository provides none.

The hint does not type the stored container, retype a container assigned through
`Object.set`, or change conversion. Set engine typing on the container itself
with its generated `setTyped`/`setTypedAs` methods or the owning
`godot.collections` wrapper; see
[collections.md](collections.md#engine-metadata). A builtin
`Array`/`Dictionary` property is a managed builtin and a wrapper-typed property
is a declared conversion type whose engine representation owns storage, so both
still need explicit `.set`/`.deinit` modes; for a wrapper field `.best_effort`
overwrite and cleanup release the handle exactly once.

## Custom get/set

Custom accessors are direct function values in the options:

```zig
health: godot.annotations.Property(i32, .{
    .usage = .exported,
    .get = getHealth,
    .set = setHealth,
}) = .init(100),

fn getHealth(self: *@This()) i32 {
    return self.health.value;
}

fn setHealth(self: *@This(), value: i32) void {
    self.health.value = value;
}
```

- Accepted getter shapes: `fn (*Owner) T` and `fn (*const Owner) T`.
- A custom getter result is borrowed, like a custom revert value: the engine
  path copies it and the backend never releases it. For a `Ref(T)` property,
  return an existing wrapper alias such as `self.some_ref.value`; never return
  `Ref.clone(...)`, `Ref.init(...)`, or another freshly owned wrapper. The
  Variant copy takes its own reference, and the returned alias must not be
  deinit'ed.
- Accepted setter values: `.best_effort` or `fn (*Owner, T) void`.
- Accepted cleanup values: `.best_effort` or `fn (*Owner, *T) void`; the
  per-field `deinit` method and `deinitPropertyFields` dispatch it.
- A function form must be a normal runtime function, not a generic one.
- No getter: the default reads `.value`. No setter on a trivial field: plain
  assignment. A writable non-trivial field cannot omit `.set`; see
  [Ownership modes](#ownership-modes).
- A custom getter on a trivial field without `.set` reads through the getter and
  plain-assigns; add `.read_only = true` to reject engine writes. On a
  non-trivial field a custom getter does not remove the `.set` requirement. A
  custom setter without a custom getter keeps the default getter and stays
  writable.
- `.read_only = true` is the explicit read-only form; see
  [Read-only properties](#read-only-properties).
- `.value` is always the storage field; accessors do not replace it.
- The wrapper does not know the owner type, so owner-pointer shapes are
  validated when descriptors are collected for the owning class (compile time).

Fields with a function `.set` or `.deinit` are user-managed: a function `.set`
owns replacement of the engine value, a function `.deinit` owns cleanup, and the
backend does not manage their lifetime. `.best_effort` is the backend preset. A
custom `.deinit` is `fn (*Owner, *T) void` and receives the owner plus a pointer
to the stored value; a custom getter and a custom `.revert` hook are borrowed
read surfaces that never manage lifetime. See [Lifetime](#lifetime).

Accessor ownership is deliberately different from method ownership:

| Surface | Ownership |
|---|---|
| default getter | borrowed alias of `.value`; engine copies/retains its result |
| custom getter | borrowed result; backend never releases it |
| custom setter | owns the decoded value; it must store or release it |
| `.best_effort` setter | framework releases the old value and stores the decoded value |
| custom `.revert` | borrowed result; copied into the engine Variant, never released |
| method arguments | borrowed (the normal method contract) |
| method results | explicit `.take`/`.borrow` through `MethodResult` or the `.result` option |

A property set always receives an owned value because it becomes field storage;
a get or revert always returns a borrowed value because it is copied into an
engine result. Do not use method result tags on property accessors.

## Read-only properties

`.read_only = true` rejects engine set dispatch while keeping the getter active:

```zig
sealed: godot.annotations.Property(u32, .{
    .usage = .exported,
    .read_only = true,
}) = .init(9),
```

- The default getter still reads `.value`; a custom `.get` is used when
  declared.
- Registration resolves no setter for the field, so only the getter accessor and
  a getter-only property entry are registered. `Object.set` reports false for the
  property; the property still appears in `get_property_list` according to its
  `usage` bits.
- Descriptor validation for a read-only field requires the readable capability
  and, when `.deinit = .best_effort` is declared, the cleanable capability; it
  does not require the writable decode.
- An indexed read-only field keeps its `.index` and registers an indexed getter,
  so `Object.get` passes the fixed index as usual; see
  [Indexed properties](#indexed-properties).
- `.read_only` cannot be combined with `.set` (function or `.best_effort`); that
  combination is a compile error.
- `.read_only = true` is the only read-only form. It can be used alone or with a
  custom getter. A non-trivial read-only field must still declare `.deinit`; a
  trivial field may omit both modes.
- On a trivial field, a custom getter without a setter remains writable through
  plain assignment unless `.read_only` is set.
- `.read_only` is dispatch policy only. It does not set
  `enums.PropertyUsageFlags.read_only`; that flag is inspector and
  serialization metadata and stays whatever `.usage` declares.
- Zig-side access is unaffected: the wrapper's `set()` method and direct field
  writes still store values.

A non-trivial read-only property declares only `.deinit`:

```zig
sealed_label: godot.annotations.Property(godot.builtins.String, .{
    .usage = .exported,
    .read_only = true,
    .deinit = .best_effort,
}).Init(.fromLatin1, .{"sealed"}),
```

## Creation-time initializers

`.init = Init(T, func, args)` assigns a property value eagerly during instance
creation, before user `InitCallback` code runs:

```zig
name: godot.annotations.Property(godot.builtins.StringName, .{
    .usage = .exported,
    .set = .best_effort,
    .deinit = .best_effort,
    .init = godot.annotations.Init(
        godot.builtins.StringName,
        .fromLatin1,
        .{ "hero", false },
    ),
}) = .init(undefined),

label: godot.annotations.Property(godot.builtins.String, .{
    .usage = .exported,
    .set = .best_effort,
    .deinit = .best_effort,
    .init = godot.annotations.Init(godot.builtins.String, .fromLatin1, .{"Hero"}),
}) = .init(undefined),
```

The initializer can also be chained with `.Init(...)`:

```zig
the_name: godot.annotations.Property(godot.builtins.StringName, .{
    .usage = .exported,
    .set = .best_effort,
    .deinit = .best_effort,
}).Init(.fromLatin1, .{ "hero", false }),
```

`.Init(func, args)` appends the equivalent `.init = Init(T, func, args)` option.
The chain may be applied once; a property that already declares `.init` cannot
use `.Init(...)` again.

When the value type cannot be built at comptime, declare the wrapper default as
`.init(undefined)`; the creation-time initializer replaces it before
`InitCallback` runs.

The option value must be a type produced by `annotations.Init(T, func, args)`
whose `InitFor` is exactly the property value type `T`; any other value or a
mismatched `InitFor` is a compile error. `func` may be a function value or an
enum literal naming a method on `T` (such as `.fromLatin1`), must be a normal
runtime function (not generic), receives one parameter per element of `args`,
and must return `T` (or the child of `?T` when the property type is optional).
Initializers are infallible; fallible creation-time work belongs in
`InitCallback`.

`args` is a comptime tuple. Each element is one of:

- a plain value, passed through unchanged;
- `.owner` or `.base`, forwarding the owning instance (`*T`) or the engine base
  pointer;
- `.{ .field = "name" }`, reading an owner field;
- a function receiving owner/base pointers, whose return value is passed;
- another `Init(...)` type, called before the outer initializer.

Only fields declaring `.init` are written; every other property keeps its field
default, and a class without `.init` properties is a no-op. Initializers run in
field declaration order, after ordinary field defaults, the `OnReady` wrapper
reset, the `Base` marker, and the instance attach, and before `InitCallback`.

`initPropertyFields` runs after the engine instance binding is installed, so
engine calls from an initializer see the extension instance. Fields are still
assigned in declaration order: an initializer that reads, directly or through
engine dispatch, a later `Property` field whose value comes only from `.init`
can see `undefined`; fields with ordinary defaults are valid from the
field-defaults pass. A static-form `InitCallback` replaces the whole instance
and overwrites `.init` values; use the member form when they must survive.

`.init` is not engine dispatch and is not coupled to `OnReady`: it never runs on
`_ready` or any scene-tree event. Scene-dependent values use a custom getter or
an `OnReady` field instead. On hot reload, `.init` initializers and
`InitCallback` rerun for the recreated instance, then the engine restores
storage-usage property values; see [registration.md](registration.md#hot-reload).

### Initializer ownership

The initializer result is stored directly in `.value`; `.set`, a custom getter,
and conversion are not called, and the backend applies no retain or cleanup. The
returned value must be valid and owned according to the field's `.deinit` mode:

- managed builtins must come from owning constructors
  (`String.fromLatin1`, `StringName.fromLatin1(..., false)`, ...), never a cached
  `fromComptimeLatin1` literal;
- a `godot.ownership.Ref` must own the reference the field promises: move a
  typed `construct()` or generated engine-method `Ref` result into the field, or
  take a reference with `Ref.init(borrowed)`; `Ref(T).empty` owns nothing;
- a user struct value with `deinit` must be fully initialized; a
  `godot.collections` wrapper must come from `init`, `fromEngine`, `clone`, or
  another owning wrapper and must not be a moved-from copy.

Free-time cleanup stays explicit: the field's `.set` mode handles overwrite and
its `.deinit` mode (or none) handles cleanup when the instance is freed; both
apply to initialized values as usual (see [Lifetime](#lifetime)). A failed
`InitCallback` runs only the limited `.best_effort` pass described there.

## Revert values

`.revert` declares the value the Inspector offers through its revert icon. It is
inspector metadata, not an automatic reset: the engine calls
`property_can_revert` / `property_get_revert` on the extension instance, and the
editor uses the returned Variant. Nothing writes the field back.

```zig
health: godot.annotations.Property(i32, .{
    .usage = .exported,
    .revert = .default,
}) = .init(100),

stamina: godot.annotations.Property(f32, .{
    .usage = .exported,
    .revert = revertStamina,
}) = .init(50),

fn revertStamina(owner: *const LiveNode) f32 {
    return owner.max_stamina.value;
}
```

- An explicit hook is `fn (*const Owner) T`, where `T` is the declared value
  type (`PropertyFor`); it receives the owning extension instance and returns the
  revert value. The result is **borrowed** (one rule, see the
  [accessor ownership matrix](#custom-getset)): the framework copies it through
  the standard property conversion path into the engine-owned Variant and
  releases nothing. Return the stored field (a shallow copy is fine) or another
  stable value; never return an owned temporary (a freshly constructed
  `String`/`Array`/`Ref`, a `Variant` built for the call, or a collection
  wrapper created for the call), because nothing releases it and it leaks one
  reference per inspector query. Object pointers are borrowed; the Variant copy
  retains a `RefCounted` object and borrows an untracked one.
- `.default` is the declaring field's comptime wrapper default (`= .init(100)`).
  It is a compile error when the field has no default, when the options also
  declare the runtime `.init` initializer (the creation-time value is not the
  compiled default), or when the value type needs ownership/cleanup (a managed
  builtin, `Variant`, an owning wrapper such as `godot.ownership.Ref` or
  `godot.collections`, or a conversion type whose engine representation owns
  storage or declares `.cleanup`). Those types need an explicit hook. A
  wrapper default of `.init(undefined)` is not a meaningful revert value; give
  the field a real comptime initializer or a hook. The materialized default is
  likewise copied into the Variant and never released; the ownership restriction
  guarantees a trivial value type with no cleanup.
- The value type must be readable through the Variant conversion path; the owner
  pointer shape and the default presence are validated when the owning class's
  descriptor table is built (compile time).
- The engine property name is the descriptor's `.name` or the derived name. The
  generated callbacks compare that name, so another property (or an inherited
  one) returns false; a hidden (usage 0) field still supports `.revert`.
- The callback pair is property-backend policy: `revertCallbacks` returns both
  callbacks for a class with at least one revert field and both null otherwise
  (mirroring `CreateInstance`/`FreeInstance` layering); `Registry` composes the
  pair into the `ClassCreationInfo6` property callbacks. A class registered by
  hand with `classdb_register_extension_class6` must install them itself.
- Abstract classes have no instance callbacks and reject `Property` fields
  entirely, so `.revert` is unavailable there.

## Property type override

`.type` overrides the engine-facing `PropertyInfo` type:

```zig
value: Property(u32, .{
    .usage = .none,
    .type = .string, // enum literal
}),
```

The value must be a concrete `interface.VariantType` value or an enum literal
such as `.int`, `.string`, or `.object`. `.nil` and `.variant_max` are rejected.

This is a metadata override, not a conversion hook: storage and conversion still
follow the declared `PropertyFor` through the internal conversion layer,
including a `Conversion` marker. An explicit `.type` does not bypass the
required `.variant` support and does not change how a value is encoded. Use it
only when the declared type's engine representation and the desired engine type
are consistent; see [conversion.md](conversion.md).

## Engine property name

The default engine name comes from the field name through the naming layer:

```zig
naming.comptimeConvert(.godot, .property, field_name)
```

Examples: `health` -> `"health"`, `healthBar` -> `"health_bar"`.

An explicit `.name` is used verbatim and must not be empty. The class's own
engine property name and generated accessor names must be unique among its
engine members; collisions are compile errors (see
[Generated accessors](#generated-accessors)).

### Generated accessors

Each `Property` field generates one engine method per accessor direction:

- getter `get_<field>` for every field;
- setter `set_<field>` unless the field is `.read_only`.

The field name is converted by `naming.comptimeConvert(.godot, .method, field_name)`
before the prefix is added, so `healthBar` generates `get_health_bar` and
`set_health_bar`. The accessors are ordinary registered class methods: they
appear in the class method list, are visible to ClassDB introspection, and are
callable from GDScript. An indexed accessor takes the fixed `.index` as its
first argument; see [Indexed properties](#indexed-properties).

The generated bodies are the dispatch thunks:
`godot.annotations.property.getFieldValue` / `setFieldValue` call the declared
custom accessor or the `.best_effort`/plain setter behind the engine adapter, so
`.best_effort`, custom `.set`/`.get`, `.read_only`, and ownership modes behave
identically on `Object.set`/`get` and a direct accessor call. A setter accessor
decodes its argument as an owned value, because the engine property set path
hands it a Variant and the result becomes field storage.

A direct accessor call is a lower-level path than `Object.set`/`get`: it bypasses
the property decode's engine-class check for object values. Pass an object of
the declared class (or a subclass) explicitly; the property path performs the
`Object.isClass` validation, the direct accessor path does not.

Generated setters are the only method adapter that owns its argument; ordinary
`Method` markers keep the borrowed-argument contract. The accessor entry opts
into the owned-argument intent because its decoded value becomes field storage.

### Engine member namespace

ClassDB has one member namespace per class. A property's engine name and its
generated accessor names share it with the class's user `Methods` names,
`Signal` names, and constant/enum names. `registration/member_names.zig` checks
all declared names at compile time and rejects any duplicate involving a
property or accessor, naming the class, the field, and the colliding
declaration. The check is a class-level preflight:
`classdb.postRegistrationCallback` runs it before any registration family, so it
does not depend on which families a class declares.

Inherited engine members are not visible to that check: the annotations layer
does not query ClassDB. A same-arity inherited accessor can resolve silently and
dispatch the property to the inherited method; a duplicate property name or an
arity mismatch makes the engine report an error and drop the entry. This is a
runtime registration limitation, not a compile-time diagnostic. Choose field and
`.name` values whose engine name and accessors do not collide with inherited
members; `Nodes`/`Objects` already own many `get_*`/`set_*`/property names.

## Discovery and descriptors

The declaration and lifecycle API stays on the flat `godot.annotations` exports
(`Property`, `PropertyGroups`, `initPropertyFields`, `deinitPropertyFields`);
implementation and tooling introspection helpers live on the
`godot.annotations.property` submodule.

`godot.annotations.property.findPropertyFieldNames(T)` scans only fields
declared directly on `T`. Identity comes from `marker.Kind.property`. Marker
filtering keeps `Property` fields from being initialized as `OnReady` fields and
vice versa; lookalike structs without the marker are ignored. Inherited engine
properties come from ClassDB; inherited Zig fields are not scanned.

`godot.annotations.property.descriptors(T)` returns the per-class comptime
descriptor table in field declaration order. Building it also validates each
field's conversion capabilities, naming the field in the error text
(`Property '<Type>.<field>'`): every field must be readable through
`.to_engine` (when it is a converter); a writable converter must be decodable
through `.from_engine` and, when its engine representation owns storage,
cleanable through `.cleanup`; `.deinit = .best_effort` requires a cleanable
value. A read-only field validates readable and (when `best_effort` cleanup is
declared) cleanable, not writable. Container element/side types are validated
for Variant support when the container initializes; their decode and encode
capabilities are checked when element operations are instantiated. A missing
capability is a compile error at descriptor collection, even for a hidden field.

```zig
// godot.annotations.property.PropertyDescriptor
pub const PropertyDescriptor = struct {
    field_name: [:0]const u8,
    godot_name: [:0]const u8,
    value_type: type,
    usage: enums.PropertyUsageFlags,
    hint: enums.PropertyHint,
    hint_string: [:0]const u8,
    class_name: ?[:0]const u8,
    type: ?interface.VariantType,
    /// Fixed engine index for an indexed property, or -1 when not indexed.
    index: i64,
    /// Declared revert mode of the field: `.none`, `.default`, or `.custom`
    /// (a custom value is borrowed).
    revert_mode: RevertMode,
};
```

`godot.annotations.property.findRevertFields(T)` filters that table to fields
that declare `.revert` and returns one `RevertField`
`{ field_name, godot_name, mode }` per field in declaration order;
`revertCallbacks` builds the class-level callback pair from it. The wrapper
exposes only the normalized `revert_mode` (`.none`, `.default`, or `.custom`);
`hasCustomRevert`, `revertFn`, and `revertValue` are the introspection helpers.
A custom hook result is borrowed, so `revertValue` only invokes the hook and
returns its value. `.revert = .default` is validated here too: the declaring
field must have a comptime default, and the descriptor keeps the mode.

Accessors are not part of the descriptor. Registration resolves generated
accessor names through `godot.annotations.property.accessorName`, and their
bodies call `getFieldValue`/`setFieldValue`, which dispatch the
`godot.annotations.property.getterFn`/`setterFn` helpers. These validate
owner-pointer shapes, derive read-only status, and resolve `.best_effort` and
function setters; a read-only field resolves no setter, so engine set dispatch
returns false. `setBestEffort` is the preset body; `hasCustomSetter` and
`has_custom_set` stay false for `.best_effort`. `hasCustomDeinit`/`deinitFn`
check the function-valued `.deinit` only: `deinitFn(Owner, field_name)` resolves
the `fn (*Owner, *Value) void` hook; `deinitPropertyFields` branches on the
declared mode and uses `deinitBestEffort` for the preset, and the wrapper's
mode-dependent `deinit` forwards the same way. `requiresExplicitOwnership` is
the value-type classification behind the required-mode compile errors;
`godot.annotations.property.hasCustomInitializer` reports `.init`, and
`initPropertyFields` runs it.

## Static registration and ordering

`registration/property.zig` registers the property surface from the per-class
post-registration callback; [classdb.md](classdb.md#registration-pipeline) owns
the family order (constants, signals, methods, then properties). Within the
property step:

1. `registerAccessors` registers one getter method per field and a setter method
   unless the field is read-only. Accessors must exist first: the engine
   resolves the setter/getter method names when it registers a property and
   drops the property when one is missing.
2. `registerProperties` walks `property.layout(T)` in order. A top-level section
   registers through `classdb_register_extension_class_property_group`, a nested
   one through `..._property_subgroup`; a visible field registers through
   `classdb_register_extension_class_property`, or
   `..._property_indexed` when `.index >= 0`. Hidden properties register after
   the layout entries in declaration order.

The backend is registration-only: `revertCallbacks` returns the revert pair only
when a class declares a `.revert` field, `Registry` composes it into the creation
info, and no dynamic set/get/property-list callbacks are installed. A class with
at least one `Property` field gets the post-registration callback even without
other class-level metadata. The Zig-side accessors (`get`, `set`, `setRaw`), the
`.init`/`.deinit` lifecycle, and the ownership modes are unchanged.

- `ClassCreationInfo6` `set_func`, `get_func`, `get_property_list_func`,
  `free_property_list_func`, and `validate_property_func` stay null; dispatch is
  engine-native. `property_can_revert_func` and `property_get_revert_func` are
  installed only for a class with a revert field (see
  [Revert values](#revert-values)) and are inspector queries: they never reset a
  field or change set/get dispatch.
- `PropertyInfo` contents come from the descriptor and are built as stack
  temporaries for the registration call; the engine copies them. `type` is
  `.type` or the declared value type's engine Variant type (hidden properties
  included, because they still dispatch), `name` is the engine property name,
  `class_name` the descriptor's object class or same-class enum qualifier, and
  `hint`, `hint_string`, `usage` the descriptor values. A read-only field passes
  an empty setter name and registers a getter-only property entry.
- The engine owns the property entries: they live in the class's `GDType`,
  leaked until process exit on unregister; there is no process-lifetime table of
  our own and no free callback.
- List order is registration order: `PropertyGroups` sections interleaved with
  visible fields in `layout(T)` order, then hidden properties in declaration
  order. `Object.get_property_list()` returns every ClassDB property, including
  usage-0 ones; the editor and serialization filter by usage bits. Groups are
  list entries, not class members.
- Dispatch is engine-native: `Object.set`/`get` find the property member in the
  class's member table and call the registered setter/getter `MethodBind`, with
  the fixed index first for an indexed property. A setter decode is owned (a
  Variant arrives and the generated setter stores through the declared `.set`
  mode); a getter result aliases the stored field and the engine copies or
  retains it. There is no descriptor scan per set/get.
- The engine validates the registration: a setter must take `1 + (index >= 0)`
  arguments and a getter `index >= 0` arguments, and a duplicate member name is
  rejected. A missing accessor or duplicate name drops the property with an
  engine error; see [Engine member namespace](#engine-member-namespace).
- Hot reload re-registers the class and repeats accessor and property
  registration; the engine restores storage-usage values through the setters;
  see [registration.md](registration.md#hot-reload).

`PropertyInfo` derivation at comptime:

- `type` from `.type` when provided, otherwise the declared value type's engine
  Variant type for every descriptor, including zero-usage ones: hidden properties
  still dispatch, so a value type with no Variant type (for example `Variant`
  itself, whose transparent storage has no tag) is a compile error unless an
  explicit `.type` is supplied. `Property(Variant)` is supported with an explicit
  `.type`; because `Variant` is non-trivial it also needs `.set` and `.deinit`
  (or just `.deinit` when read-only). The `.best_effort` setter deinitializes the
  previous Variant on overwrite; a custom setter owns it. A type with no
  conversion support is rejected before this fallback, and an explicit `.type`
  does not rescue it. Supported default values: scalars, enums, packed
  bitfields, codegen builtins, engine/extension object class pointers, custom
  types with a `Conversion` marker whose engine type is one of those, and the
  `godot.collections` wrappers (their engine types are the container builtins).
- `name` from the engine property name, or the verbatim section name for a
  `PropertyGroups` entry. `class_name` for an object property is the class
  behind the engine representation (a custom converter contributes its `.engine`
  class; extension classes use their registered name); a same-class registered
  enum/bitfield hint contributes its `<Class>.<Enum>`/`<Class>.<Flags>`
  qualifier; empty otherwise. `hint`, `hint_string`, and `usage` come from the
  descriptor.
- A `PropertyGroups` entry uses `type = NIL`, `hint = NONE`, the prefix/depth
  hint string described in [Property groups](#property-groups), and exactly
  `PROPERTY_USAGE_GROUP` or `PROPERTY_USAGE_SUBGROUP` as its usage.

## Lifetime

Property values are not cleaned up automatically when an instance is freed. Each
field's `.set` and `.deinit` modes are the whole policy; cleanup never infers a
mode from the value type, and the `.best_effort` preset takes its release hook
from the declared type's conversion marker rather than from a `deinit` name.

### Setter modes

A writable field has exactly one write path:

- a function `.set` is a custom setter: the backend decodes the engine value and
  hands it over; the function owns replacement and any reference transfer.
- `.set = .best_effort` is the type-driven preset from
  [Ownership modes](#ownership-modes): a managed builtin, `Variant`, or owning
  converter (including `Ref` and the container wrappers) releases the previous
  value through the conversion layer (the marker `.cleanup` hook for a
  converter, `deinit` for a direct managed builtin or `Variant`), then assigns;
  everything else is plain assignment.
- no `.set` is allowed only on a trivial type and is plain assignment.

A non-trivial writable type cannot omit `.set` or `.deinit`. `.deinit` never
participates in the write path, even when it is a function. `Property(Variant)`
is non-trivial: it needs an explicit `.type`, `.set`, and `.deinit` (a read-only
Variant needs `.type` and `.deinit`, no `.set`).

A field managed by `.best_effort` must hold a valid owned value on every set: a
`Ref` field must hold an owning wrapper (or a null one) before replacement, and
the backend hands the setter an already decoded, owned value that the field
stores. Engine builtin fields cannot use a normal field default because builtin
construction is a runtime dispatcher call; initialize them with `.init` or in
`InitCallback` with owned constructors
(`String.fromLatin1`, `String.fromUtf8`, `StringName.fromLatin1(..., false)`,
...). A wrapper-typed field follows the same rule: build the wrapper with
`init`, `fromEngine`, or `clone`, then move it into `.value`, or use
`.Init(godot.collections.Array(T).init, .{})`. There is no implicit empty
default: declare `= .init(Ref(T).empty)` and move a generated `construct()` or
engine-method `Ref` result into `.value`; a borrowed pointer needs
`Ref(T).init(pointer)`. Never store a cached `fromComptimeLatin1` literal in a
`.best_effort` field: the setter deinitializes the previous value on overwrite
and cleanup deinitializes it on free, and cached literals must never be
deinitialized. A custom `.set` must make the same guarantee.

The preset lives in `godot.annotations.property` and uses
`godot.builtins.isManaged` for managed builtins plus value `deinit` for
`Ref`/wrappers. The low-level `godot.ownership` retain/release helpers are for
hand-written internals; property storage uses `Ref` and its `.best_effort` deinit
instead of manual reference counting.

### Custom accessors

A custom `.get` overrides only the read path; a function `.set` overrides only
the write path; `.best_effort` and an omitted setter are backend modes. With only
`.get`, a trivial field still uses plain assignment and a non-trivial field still
requires `.set`. The three hooks have different ownership directions:

- a custom `.set` returns void and takes ownership: it receives the value decoded
  with the owned intent and must store, transfer, or release it; there is no
  setter result. For a `Ref` field the decoded value owns one reference, so
  storing it in the field transfers it;
- a property value is never a raw `RefCounted` pointer, so a custom setter is
  never handed a bare borrowed reference for one. Non-`RefCounted` object
  pointers from the Variant path are borrowed;
- a custom getter must return a borrowed handle for owning types: return the
  stored value (a shallow copy is fine), not a freshly constructed owned
  `String`/`Array`/`Ref`. The Variant path copies the returned value and the
  backend does not deinit it, so returning a fresh owned value leaks one
  reference per read;
- a custom getter for a non-`RefCounted` object pointer returns a borrowed
  pointer; the object must stay valid for the returned Variant.
- a custom `.revert` hook follows the custom-getter rule: its returned value is
  borrowed, the framework copies it into the engine Variant, and nothing is
  released; see [Revert values](#revert-values).

### Explicit cleanup

`annotations.deinitPropertyFields(T, instance)` runs each field's declared
`.deinit` mode; it never falls back to the value type. Per `Property` field, in
order:

1. a custom `.deinit` function is called with the owner and the stored value:
   the hook shape is `fn (*Owner, *T) void`, and the second argument is
   `&field.value`;
2. `.deinit = .best_effort` runs the preset: release the stored value through the
   conversion layer (the marker `.cleanup` hook for a converter, `deinit` for a
   direct managed builtin or `Variant`), and do nothing for a value that owns
   nothing;
3. no `.deinit` mode: nothing happens, even for a managed builtin, `Variant`,
   `Ref`, or owning converter.

The same policy is available per field through the wrapper's mode-dependent
`deinit` method: a custom hook's method takes the owner pointer, a
`.best_effort` field's takes no arguments, and a field with no `.deinit` mode
has a no-op call:

```zig
// Cleanup from `DeinitCallback`, where `self: *@This()`.
// Custom hook field: `fn (*@This(), *godot.builtins.String) void` receives the
// owner plus a pointer to `title.value`.
self.title.deinit(self);

// `.deinit = .best_effort`: releases the stored value.
self.label.deinit();

// A field with no `.deinit` mode has a no-op `deinit()`.
self.count.deinit();
```

The per-field method and the bulk helper dispatch the same hook and preset; the
method is for selected fields or a caller already holding the owner, and
`deinitPropertyFields` is the normal all-fields route. A custom hook receives
the owner for cleanup that needs owner state and `&field.value` so it releases
exactly the stored value. Its shape is validated when the `Property` is declared
(two parameters, `*T` second, void return) and its owner pointer when the field
is resolved for the owning class (`godot.annotations.property.descriptors` or
cleanup). It runs only when cleanup is requested (the per-field method, a manual
`deinitPropertyFields` call, or the opt-in class flag), never on engine set: a
`.deinit` function is cleanup only. It is the field's entire cleanup policy,
with no automatic fallback.

The helper walks the declared fields directly, ignoring custom accessors, usage
flags, and engine dispatch. It does not free the instance or its storage and does
not track what was already cleaned, so call it once per instance, on fields that
hold valid values (never while a field holds `undefined`). A class without
`Property` fields is a no-op; a non-struct type is a compile error.

Nothing calls the helper automatically unless the class opts in:

- default (`ClassOptions.auto_property_cleanup = false`, passed to `FreeInstance`
  as `false` by `Registry`): after the optional `DeinitCallback`, the instance
  memory is destroyed and property values are left as-is. Release them in
  `DeinitCallback`, either via `deinitPropertyFields` or by releasing the fields
  directly:

  ```zig
  pub const Deinit = godot.annotations.DeinitCallback(@This(), deinit);

  fn deinit(self: *@This()) void {
      godot.annotations.deinitPropertyFields(@This(), self);
  }
  ```

- `ClassOptions.auto_property_cleanup = true` (passed to `FreeInstance` as a
  comptime parameter): the free-instance callback calls
  `annotations.deinitPropertyFields(T, instance)` after `DeinitCallback`, then
  destroys the instance. Do not also clean those fields manually in
  `DeinitCallback` when the flag is on, or they are cleaned twice.

Failure order during creation, including which values are assigned when
`InitCallback` returns an error, is in
[registration.md](registration.md#instance-lifecycle). The framework does not
run `deinitPropertyFields` there (fields without a default or `.init` may still
be undefined, so a blanket walk is unsafe). Instead, while the instance is still
attached, it releases the `.best_effort` values of fields with a custom `.init`
initializer. Custom `.deinit` hooks are skipped (the owner may be partially
initialized), and values `InitCallback` created or assigned are not tracked;
`InitCallback` owns its failure cleanup. `.init` values on a field whose cleanup
is a custom hook still leak on this rare path: a known limitation of the
init-failure path, not a cleanup guarantee.

## Non-goals

- no dynamic `ClassCreationInfo6` set/get/property-list callbacks; the static
  backend is the only one, with the metadata-only revert pair as the exception
  ([classdb.md](classdb.md#d1-the-static-classdb-property-backend-is-the-only-property-backend))
- no extension method declarations here; accessors reuse the `Methods`
  registration path but not `Method` markers
  ([classdb.md](classdb.md#d4-methods-are-declared-in-one-methods-container))
- no per-index storage or container semantics: `.index` is the engine's fixed
  property index, and array/dictionary fields stay one container value
- no signals from the property backend; see [signals.md](signals.md)
- no per-instance or computed property lists; the list is the engine-owned
  per-class ClassDB list
- no inheritance of annotation fields: only fields declared directly on the
  class are scanned, and engine-inherited members are not namespace-checked
- no `OnReady` coupling: `.init` is creation-time only, and scene-dependent
  values use custom getters or `OnReady` fields
- no lazy or per-access property initializers
- no implicit ownership inference for non-trivial types; explicit `.set`/
  `.deinit` modes are required and `deinitPropertyFields` never falls back to
  the value type
- no raw `RefCounted` property storage; store `godot.ownership.Ref` so the
  owner of the reference is in the type
- no automatic value tracking; cleanup runs only through an explicit `.deinit`
  mode (see [Lifetime](#lifetime))
- no automatic engine typing of container values; typing is set on the
  container itself (`setTyped`/`setTypedAs` or `godot.collections`)
- no per-element custom inspector UI; the default container editors use the
  hint metadata
- no bindgen/codegen changes for extension properties
