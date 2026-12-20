# ClassDB surfaces

Godot learns about an extension class from two places: the
`ClassCreationInfo6` callback table received at registration, and the
`classdb_register_extension_class_*` calls a library makes afterwards. This page
covers the class-level surfaces (methods, signals, integer constants, static
properties, property groups) plus the class flags `is_virtual`/`is_abstract`,
which look symmetric in the header but behave differently.

## Two families

| Family | Mechanism | Needs a live Zig instance |
|---|---|---|
| instance surfaces | `ClassCreationInfo6` callbacks | yes |
| class-level metadata | `classdb_register_extension_class_*` after the class | no |

Instance surfaces are creation, recreation on hot reload, free, notifications,
and virtual overrides. They are installed once per class and dispatched against
an instance the extension created. The property revert pair
(`property_can_revert_func` / `property_get_revert_func`) is the only property
callback in this family; `revertCallbacks` selects it only when the class
declares a `.revert` field, and it only answers inspector queries.

Class-level metadata is registered separately, per class, after
`classdb_register_extension_class6` returns. It describes the type, not a value:
method signatures, signal arguments, the enum a constant belongs to, and the
methods backing a property. Static property registration belongs here; see
[Static properties](#d1-the-static-classdb-property-backend-is-the-only-property-backend).
An abstract class (D6) uses only this family and registers only static methods,
signals, and integer constants.

The distinction explains the marker split: an annotation that needs an instance
is a field marker; one that describes the type is a declaration marker.

## Engine contract

These are engine properties the design has to respect, as of Godot 4.8.

- The class must exist first. Every metadata call fails with
  `"Attempt to register extension method 'm' for unexisting class 'C'."` (or the
  corresponding `extension constant` / `extension class signal` /
  `extension class property` form) unless the same `ClassLibraryPtr` already
  registered the class.
- Signals, integer constants, and methods require the main thread (the one that
  registered the class) and a still-mutable class `GDType`. Registering a
  subclass finalizes the parent, so a class must register its metadata
  immediately after itself, before anything derives from it. Extension classes
  cannot derive from each other, so this only constrains order inside one
  `initialize` callback: never defer metadata to a later initialization level.
- The engine copies `MethodInfo`/`PropertyInfo` payloads. Argument arrays,
  names, and hint strings only have to be alive for the duration of the call,
  so registration builds them as stack temporaries per signal, constant, or
  method. The exceptions are `method_userdata` and `class_userdata`: both are
  stored verbatim and must outlive the registration.
- A property registered through `classdb_register_extension_class_property` or
  `..._property_indexed` resolves its setter and getter method names at
  registration time, so the accessor methods must be registered first. A missing
  accessor fails the registration and drops the property with an engine error.
  The engine also validates accessor argument counts: a setter takes
  `1 + (index >= 0)` arguments and a getter takes `index >= 0` arguments.
- Every class has one engine member namespace (`GDType`): property names,
  method names, signal names, and constant/enum names share it, and a duplicate
  name is rejected at registration, whether it is the property name or an
  accessor method name. The compile-time namespace check sees the class's own
  declarations only; an inherited member is not checked. A same-arity inherited
  accessor can resolve silently (dispatching to the wrong bind), while a
  duplicate property name or arity mismatch makes the engine report an error
  and drop the entry. Avoid inherited `get_*`/`set_*`/property names.
- A signal that is not registered cannot be connected or emitted:
  `Object::connect` and `Object::emit_signal` check the class's signal map and
  fail with "nonexistent signal".
- Group and subgroup entries are static ClassDB property entries: the engine
  appends them to the class's ordered property list. It only inspects `name`
  (label), `hint_string` (a field-name prefix with an optional `,<depth>`
  suffix), and `usage` (`PROPERTY_USAGE_GROUP` or `PROPERTY_USAGE_SUBGROUP`
  exactly; no other flag ORed in).
- Integer constants are grouped by `enum_name`. An empty enum name makes a
  loose constant; a non-empty one creates or reuses a named enum. `is_bitfield`
  is last-registration-wins per enum, and a dotted enum name is truncated after
  the dot.
- A method's `call_func` and `ptrcall_func` are both optional at registration
  and both mandatory in practice. GDScript compiles validated-call opcodes for a
  non-vararg native method with matching argument types, and `validated_call`
  falls through to `ptrcall_func` unconditionally: there is no
  ptrcall-to-call fallback in 4.7, so a method registered with only `call_func`
  crashes from a validated call site. `validated_call_func` is never needed;
  registration leaves it null.
- `is_virtual` is stored but never consulted during instantiation;
  `ClassDB::is_virtual()` returns `can_instantiate(class) && class->is_virtual`.
  See [D6](#d6-is_virtual-is-a-tooling-flag-only-is_abstract-removes-instances).
- `is_abstract` is consumed at registration: it suppresses inheritance of the
  parent's creation function, and `ClassDB::is_abstract()` derives abstractness
  from the resulting null creation function; passing a creation function with
  `is_abstract = true` is therefore broken. `Registry` registers an abstract
  class with the flag and no creation function
  ([D6](#d6-is_virtual-is-a-tooling-flag-only-is_abstract-removes-instances)).
- Editor-only engine classes such as `EditorPlugin` exist in ClassDB only in an
  editor process, and only after the engine raises the `.editor` initialization
  level. An editor-only class (a plugin or a plain helper) must register at that
  level and only inside the editor; a game process must not register it (D8).
- `classdb_unregister_extension_class` removes the class from ClassDB, but the
  engine leaks its `GDType` until process exit (`gdtype_leaked_autorelease_pool`),
  so property/method metadata is not reclaimed. No per-surface unregistration
  exists; cached `method_bind` handles become dangling. The leaked GDType is why
  hot-reload re-registration creates new property entries rather than mutating
  the old ones.

## Decisions

### D1. The static ClassDB property backend is the only property backend

Properties are static ClassDB members. Each field generates `get_<field>` /
`set_<field>` accessor methods, registered as class methods first; then the
property entry resolves those method names
(`classdb_register_extension_class_property`, or `..._property_indexed` when
`.index` is set). `Registry` installs no dynamic set/get/property-list callbacks
in `ClassCreationInfo6`; the only property callbacks are the optional revert
pair, installed for a class whose field declares `.revert` (see
[properties.md](properties.md#revert-values)).

Rationale:

- Engine-native dispatch: `Object::set`/`get` look the property member up in
  the class's `GDType` and call the registered setter/getter `MethodBind`; no
  per-class dynamic callback and no per-call descriptor scan.
- Indexed properties: `classdb_register_extension_class_property_indexed` is the
  only engine API that passes a fixed index to the accessors; a dynamic
  callback would have to reproduce that convention by name.
- Method namespace: accessors are ordinary methods, visible through ClassDB
  introspection, callable from GDScript, and validated at registration. They
  share the class member namespace with user methods/signals/constants, checked
  by `registration/member_names.zig`.
- One source of truth: the static property entry derives from the same
  descriptor that drives the accessors, and groups and properties register in
  one post-registration pass, so there is no second metadata table.
- Introspection before instances: ClassDB exposes the property surface for the
  class type, not only for a live instance.

The tradeoffs: accessor methods must exist before the property entry, and names
already owned by an inherited engine class cannot be checked at compile time
(see the [engine contract](#engine-contract)). The static calls stay reachable
through `godot.dispatch`; `registration/property.zig` wraps them.

### D2. Groups and subgroups are static registrations

`PropertyGroups` is a class-level declaration, not a per-field option:
[properties.md](properties.md#property-groups) owns the contract.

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
        .prefix = "combat/",
        .fields = .{ "health" },
        .groups = .{
            .{ .name = "Vitals", .prefix = "vitals/", .depth = 1, .fields = .{ "stamina" } },
        },
    },
});
```

- The marker is a class declaration: no per-field `.group`/`.subgroup` option,
  and the declaration name is free. `.prefix` and `.depth` are optional
  per-section options on the class-level tree: the prefix must match the engine
  names of the fields below the section, and the depth overrides only the
  inspector indent, never the registration family. One class-level tree keeps
  section order and membership in one declaration instead of deriving them from
  field order and repeating the name on every field.
- The marker is authoritative when present: every visible `Property` field must
  be listed exactly once. Unknown fields, hidden fields, duplicate listings, and
  sections with no fields anywhere below them are compile errors.
- Top-level sections register through
  `classdb_register_extension_class_property_group`; nested sections through
  `..._property_subgroup`, in `property.layout(T)` order before their fields, so
  the engine's ordered property list matches the layout. The family comes from
  the tree, not `.depth`: a nested section is a subgroup even at `.depth = 0`. A
  section entry is a static ClassDB entry: `PROPERTY_USAGE_GROUP` or
  `PROPERTY_USAGE_SUBGROUP` exactly, `type = NIL`, `hint = NONE`, and the
  prefix/depth hint string (`""`, `"<prefix>"`, `",<depth>"`, or
  `"<prefix>,<depth>"`; for example `"combat/"` and `"vitals/,1"`). No field is
  added and set/get never sees a section.
- Field entries take their `type` from `.type` or the declared type's engine
  Variant type, and their class name from the declared-type hint or the declared
  type's engine object representation; sections add no conversion. See
  [properties.md](properties.md#property-groups).
- Names are verbatim engine strings and need not be unique; duplicate section
  labels are legal.
- Field order inside a section is the listed order, and a section emits its
  direct fields before its child sections. Without the marker, fields register
  in declaration order. Hidden properties register after the layout entries.

### D3. Signals are required, not optional metadata

An extension class cannot emit a signal GDScript can connect unless the signal
is registered, because the engine only resolves signals from the class signal
map. Registration costs no callback and no allocation: the annotation carries a
name and an argument list, and the engine copies it.

The argument list is declared in Zig types. The internal conversion layer
validates `.variant` support when the `Signal` marker is declared, derives each
argument's Variant type and engine class name for registration, and drives emit
through the same path (borrowed Variant view where possible, owning otherwise).
The declaration is the only support gate; naming, the exact-class receive
contract, and unsupported cases are in [signals.md](signals.md).

### D4. Methods are declared in one `Methods` container

Zig has no declaration attributes, so a method needs a companion declaration
that cannot share the implementation's name (`pub fn ping` and `pub const ping`
cannot coexist); markers live in a `Methods` tuple whose declaration name is a
free handle. A class may split them across containers:

```zig
pub const RegMethods = godot.annotations.Methods(.{
    godot.annotations.Method(.ping, .{ .arg_names = .{"target"}, .result = .take }),
    godot.annotations.Method(.version, .{ .is_static = true, .result = .take }),
    godot.annotations.Method(helperImpl, .{ .name = "helper", .arg_names = .{"value"} }),
});

pub fn ping(self: *@This(), target: ?*godot.classes.core.Node) i32 { ... }
pub fn version() i32 { ... }
fn helperImpl(self: *@This(), value: i32) void { ... }
```

- `Methods` takes a tuple of `Method` markers; discovery flattens every
  container in declaration order. A `Method` marker outside a container is not
  discovered.
- `Method(method, options)` has two implementation forms:
  - an enum literal names the class declaration (resolved through
    `@hasDecl`/`@field`), with the tag converted by
    `naming.comptimeConvert(.godot, .method, ...)` as the default engine name;
    only `pub fn` declarations are visible across modules, so it must be public;
  - a direct function reference keeps that value and requires `.name` (there is
    no declaration name to convert) and may be private.
- Options: `.name` is the verbatim engine name; `.arg_names` is an optional
  tuple of engine argument names in engine order and must match the engine
  argument count; `.is_static` defaults to false; `.result` selects the explicit
  result ownership described below. An omitted `.arg_names` registers `"arg0"`,
  `"arg1"`, ... instead, and the resolved entry's `argName(index)` applies that
  fallback.
- An instance method takes `*T` or `*const T` first; `*const T` sets `is_const`,
  and self is excluded from the engine argument list. A static method takes only
  engine arguments, so a static entry that still receives a self pointer is a
  compile error. Registration derives `METHOD_FLAG_STATIC` from the marker and
  `METHOD_FLAG_CONST` from the self parameter.
- Functions must be non-generic and non-varargs. The engine-facing return and
  argument types come from the Zig signature; a default wrapper unwraps
  `MethodResult(T)` to `T`. The marker supplies the names Godot needs for
  GDScript keyword arguments and the `.result` mode.
- Every engine parameter and non-void return must support both the Variant and
  ptrcall paths through the internal conversion layer; the compile error names
  the method and the argument, return value, or missing conversion hook. Custom
  types with a `Conversion` marker are accepted where both paths are supported,
  but an argument must also have a call-scoped view.
- Method arguments are **call-scoped borrowed**, a call-surface policy enforced
  by the call adapters in `call.zig` (not by conversion). A directly supported
  type crosses as a borrowed engine view, and the adapter releases nothing it
  decodes. A custom converter is accepted only with `.from_borrowed` (a borrowed
  view over its engine representation) or as a value converter (borrow-like
  engine representation, no `.cleanup`); an owning converter without a view is a
  compile error. `Ref(T)` deliberately has no `.from_borrowed`: declare the
  borrowed raw pointer and take ownership inside the method with `Ref.init`.
  Object pointer arguments must be optional (`?*Class`), because a validated
  call can pass null for a nil Variant. A typed container wrapper's borrowed
  view aliases the engine container handle for the call, which the engine owns
  through the call; the argument must not be stored or deinitialized. Owning
  wrappers stay valid for results, properties, and generated engine-method
  results. Generated property setters are the one internal exception: their
  registration entry declares `argument_ownership = .owned` (checked by
  `call.zig`) because the value becomes field storage; user `Methods` remain
  borrowed. The same rule validates arguments of handlers created by
  `godot.builtins.Callable.fromClosure` ([callables.md](callables.md#api)).
- `findMethods(T)` returns one resolved entry type per method: engine name,
  implementation function value and `Fn` type, the engine-facing `Return` type
  (a wrapper payload is unwrapped), `result_mode`, `is_static`, `is_const`,
  engine `arg_count`, the explicit `arg_names`, and `argName(index)`. Duplicate
  engine names are compile errors. `findMethods` is the declaration surface; the
  registration stage consumes the entries and adds the two callbacks.
- Vararg methods and default arguments are not supported. Zig function types do
  not carry parameter names, and comptime `Variant` construction is limited to
  scalars and nil, so default arguments would need a deferred registration-time
  Variant table.

Registration writes one `GDExtensionClassMethodInfo` per resolved entry through
`classdb_register_extension_class_method`. `registration/methods.zig` owns the
ClassDB metadata, flags, and registration call, and wires the two engine adapters
in `call.zig`: `call.variant` for `call_func` and `call.ptrcall` for
`ptrcall_func` (low-level slot rules stay in `ptrcall.zig`):

- `method_userdata` is null: the adapters are non-capturing and the class
  instance arrives as `p_instance`.
- `name` is the engine name; `method_flags` is the normal-method flag plus
  `METHOD_FLAG_CONST` when the self parameter is `*const T` and
  `METHOD_FLAG_STATIC` when the marker says static.
- Each argument's `PropertyInfo` carries its registered name (`argName`), the
  declared type's engine Variant type and engine class name from the internal
  conversion layer, an empty hint string, and `.none` metadata. A `Variant`
  argument or result registers as untyped `.nil` with
  `PROPERTY_USAGE_NIL_IS_VARIANT` (131072); without that usage bit GDScript reads
  the slot as `void` instead of `Variant`.
- Return metadata comes from the entry's engine-facing `Return` type (a
  `MethodResult` payload is already unwrapped) and exists only when the method
  returns a non-void value; it is `.none`. `default_argument_count` is zero and
  `default_arguments` is null (see the vararg/default-argument rule above).
- The engine copies the method name and every metadata table during the call, so
  registration builds stack temporaries and allocates nothing.

Both call paths are mandatory and registered together:

1. `call_func` is the Variant path used by `Object.call`/`callv`, `Callable`,
   signals, and dynamic GDScript dispatch. It checks the argument count
   (`GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS`/`..._TOO_MANY_ARGUMENTS` with
   `expected` set to the method's engine argument count), then the instance (a
   null `p_instance` on an instance method reports
   `GDEXTENSION_CALL_ERROR_INSTANCE_IS_NULL`), then decodes one Variant per
   argument. A null argument pointer or a Variant holding the wrong
   representation reports `GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT` with the
   argument index and expected Variant type. The return slot is reset to
   `Variant.nil` before dispatch, releasing any payload it already owns (the
   custom-callable path passes a caller-owned slot), and receives the encoded
   result on success.
   Arguments are borrowed decodes, so an early return needs no cleanup.
2. `ptrcall_func` is the path a validated GDScript call uses. It decodes one raw
   slot per argument and writes the return slot, reporting no errors because the
   engine only compiles the validated call after matching the signature. A null
   slot is a nil Variant: `Variant` arguments decode as `Variant.nil` and optional
   pointers as null; non-optional types are rejected when the method is
   declared. The engine has no ptrcall-to-call fallback, so both adapters are
   always registered. `validated_call_func` stays null: the engine falls back to
   `ptrcall_func`, the path a validated call takes.

The adapters release nothing they decode: a method argument is **borrowed for
the call**, and an implementation must not store, deinit, or transfer one. The
argument rule already rejects converters without a call-scoped view, so every
argument crossing is a call-scoped borrowed view. To keep something, take the
borrowed direct argument and own it explicitly:

```zig
// Field: resource: Property(godot.ownership.Ref(Resource), .{ ... })
pub fn track(self: *@This(), resource: ?*godot.classes.core.Resource) void {
    self.resource.value = godot.ownership.Ref(godot.classes.core.Resource).init(resource);
}
```

#### Result ownership

This section is the canonical result-ownership policy for registered methods;
other pages state the rule in one line and link here. A non-void method uses
either the default wrapper form or a `.result` annotation mode:

| Form | Implementation returns | Engine destination |
|---|---|---|
| absent or `.result = null` | `godot.annotations.MethodResult(T)` | adopts a `.take` payload, copies a `.borrow` payload |
| `.result = .take` | plain owned `T` | adopts the value |
| `.result = .borrow` | plain `T` the implementation keeps | copies or retains the value |

- The `.result` modes keep ordinary Zig-to-Zig call sites returning plain
  values, with ownership recorded once in the marker. The default wrapper records
  it in the return value, so every non-void return states `.take` or `.borrow`
  at the engine boundary.
- `.take` transfers an owned value: the destination owns it and the
  implementation must not use it after returning. `.borrow` keeps ownership in
  the implementation, which must keep the source alive through the call; the
  destination copies or retains it and the adapter never deinits the
  implementation result. It is safe only when the result aliases a field or
  caller-owned value that another owner keeps alive and releases. A fresh owned
  temporary (`.borrow = Ref(T).init(...)`, `.borrow = String.fromLatin1(...)`,
  `.borrow = Class.construct()`, or a plain `.result = .borrow` result created
  only for the call) leaks its handle or reference because nothing releases it.
  Compile time cannot tell the two apart: a field borrow and a fresh temporary
  have the same value type, and the adapter sees only the `.borrow` tag. Rule:
  return `.borrow` only for a value owned elsewhere; use `.take` for a fresh
  value. A borrowed raw object pointer has no owned source and is safe.
- A wrapper's `.take` tag behaves like `.result = .take`; its `.borrow` tag
  behaves like `.result = .borrow`. A wrapper over a raw object pointer declares
  only `.borrow`.
- A raw `?*T` result is always borrowed: the engine slot takes its own reference
  to a `RefCounted` object, so return an object you keep alive elsewhere with
  `.get()`. Use `.result = .borrow` (or the wrapper's `.borrow` tag); `.take`
  with a raw object pointer is a compile error. `Ref` is not the return form for
  a borrowed object.
- An owned `RefCounted` result is declared as `godot.ownership.Ref(T)`: `.take`
  moves the reference out and the engine destination adopts it, so nothing is
  released afterwards and the handle does not leak. `.borrow` retains or copies
  the reference and the implementation keeps its own.
- `.result` on a void method is a compile error; void implementations take
  neither the option nor a wrapper.
- Per path: the Variant destination adopts a `.take` result (a direct managed or
  packed builtin handle, a direct `Variant` payload, or a converter's
  `take_to_engine` value) and copies or retains a `.borrow` result with the
  ordinary Variant copy. The ptrcall destination transfers a `.take` result's
  bytes or owned object reference; for `.borrow` it copies managed and packed
  builtins, clones `Variant`s, takes the object-slot reference, and copies
  converter `to_engine` values. The adapter never deinits a result.
- An implementation must return an owned value for `.take` and not use it after
  returning; the engine destination owns it. Clone a borrowed argument rather
  than returning the borrow.
- `.cleanup` is the storage release hook, not a result hook. A transfer
  destination adopts the result and no adapter runs `.cleanup`; a `.borrow`
  source stays owned by the implementation, which releases it through its own
  lifecycle (for example property cleanup), while the destination copies or
  retains it. `.cleanup` never participates in a method result encoding.

Owning wrappers are valid in the result position (and as `Property` storage and
generated engine-method results); only the argument position is call-scoped
borrowed. Callables created by `godot.builtins.Callable.fromClosure` or the
member-method constructors use the same result policy (shared through
`annotations/method_result.zig`) and argument rule
([callables.md](callables.md#api)); the typed `Signal.connect` forms compile-check
a handler and own a `Connection` for both markers and generated descriptors
([signals.md#connect](signals.md#connect)), while opaque
`connect`/`connectOwned` have no signature validation. A virtual override states
the same choice with `MethodResult(T)` but has no `.result` option
([virtuals.md](virtuals.md#result-ownership)). Encoding mechanics:
[conversion.md](conversion.md#encode-destinations); ownership model:
[ownership.md](ownership.md#the-model).

Static methods need `METHOD_FLAG_STATIC` because the engine nulls the instance
handle for static calls and dereferences it otherwise. The marker records
staticness explicitly and signature validation checks the self parameter agrees;
registration derives the engine flag from the marker.

### D5. Integer constants come from Zig enums and bitfields

A `Constants` marker wraps a struct of declarations, and the declaration shape
says what to register:

```zig
pub const ClassConstants = godot.annotations.Constants(struct {
    pub const MAX_HEALTH = 100;                        // loose constant
    pub const State = enum(i32) { idle, running = 3 }; // State.IDLE, State.RUNNING
    pub const Flags = bitpack struct(u32) {            // bitfield: Flags.FIRST = 1
        first: bool = false,
        second: bool = false,
        _pad0: u30 = 0,
    };
}, .{
    .labels = .{ .State = .{ .running = "Run" } },
});
```

- The marker's declaration name is free; discovery collects every `Constants`
  marker on the class, appending entries in declaration order. The declaration
  shapes, name conversion, and compile-error rules are in
  [annotations.md](annotations.md#constantsdecls-options).
- The required second `options` argument takes `.labels`, explicit inspector
  hint text keyed by declaration and variant/flag field name. Labels are hint
  metadata only: registered names and values never change, missing keys keep
  their derived PascalCase label, and an explicit property
  `.hint`/`.hint_string` still wins. Rules:
  [annotations.md](annotations.md#constantsdecls-options).
- The inspector hint for a `Property` comes from its Zig value type, not this
  marker: an exhaustive enum with variants becomes `PROPERTY_HINT_ENUM` with
  `hint_string = "Idle:0,Running:3"`, and a bitpack struct with bool flag fields
  becomes `PROPERTY_HINT_FLAGS` with `"First:1,Second:2"`. A same-class
  declaration's `.labels` replace the derived label text in that hint string.
  Full rule: [properties.md](properties.md#property-hints).
- When the same class declares that exact enum/bitpack type in a `Constants`
  marker, the property additionally gets `class_name = "<Class>.<Name>"` and
  `PROPERTY_USAGE_CLASS_IS_ENUM` / `PROPERTY_USAGE_CLASS_IS_BITFIELD` (typed
  engine docs). An enum/bitfield declared on another class, or not declared at
  all, gets the hint string only: no `class_name`, no added usage bit.
- An explicit `.hint` or `.hint_string` wins and leaves the property without
  the automatic hint and enrichment. A hidden property keeps the derived
  hint/class name for its raw ClassDB entry, but visible-usage class bits are
  not added.
- The hint registers nothing and adds no conversion rule. `Constants` owns the
  enum/bitfield values; the property's `PropertyInfo.type` is still `.type` or
  the declared type's engine Variant type, and storage stays the declared
  int/enum/bitfield type. The hint only marks it for the inspector and docs.
  Contract: [properties.md](properties.md#enum-and-bitfield-hints).

### D6. `is_virtual` is a tooling flag; only `is_abstract` removes instances

The header treats the two flags alike; only `is_abstract` changes instantiation.

`is_virtual` does not change creation behavior. The engine stores it, never
consults it during instantiation, and reports `ClassDB::is_virtual()` as
`can_instantiate(class) && is_virtual`; only editor and docs consumers (Create
Node dialog, resource picker, default-value probing) skip such classes. A
virtual class is still fully instantiable by code, including GDScript. Two
consequences:

- `.is_virtual` is a plain `ClassOptions` field. It needs no callback
  suppression and no annotation rejection.
- It requires a creation function and `is_exposed = true`: `can_instantiate`
  needs both. With `create_instance_func == null` the class stops reporting as
  virtual and `instantiate()` falls through to the parent's native creation
  function, producing an object of the wrong class. `Registry` always provides a
  creation function, so a compile error rejects `.is_virtual = true` with
  `.is_exposed = false`.

`is_abstract` is the real no-instance mode: `ClassOptions.is_abstract` (default
`false`) sets `ClassCreationInfo6.is_abstract` and suppresses inheritance of the
parent's creation function at registration; the engine then derives abstractness
from the resulting null creation function:

- `create_instance_func`, `free_instance_func`, `recreate_instance_func`,
  `notification_func`, and `get_virtual_func` are null. No instance exists, so
  no instance callback is ever called: no notification dispatch, no virtual
  lookup, and no property accessor or static property registration.
- Annotations that need an instance are compile errors: `Property` fields,
  `OnReady` fields, `Base` markers, `PropertyGroups` markers, `InitCallback`,
  `DeinitCallback`, `NotificationCallback`, `Override`, and any `Methods` entry
  not marked `.is_static = true`. Because `ClassOptions` applies to a whole
  `addClasses` call, an abstract class needs its own group.
- `.is_abstract` is also a compile error with `.is_virtual`, `.auto_onready`, or
  `.auto_property_cleanup`: `is_virtual()` needs `can_instantiate`, and the two
  lifecycle options need an instance to initialize or clean up.
- What remains is the static surface: static methods, integer constants, and
  signals. A GDScript class that `extends` the abstract extension class inherits
  that static surface, and `new()` is rejected at analysis time exactly as for a
  native abstract class.
- A creation function is never installed together with `is_abstract = true`. The
  engine would keep the class non-instantiable *and* stop reporting it as
  abstract, which is strictly worse than either mode alone. `Registry` therefore
  sets the flag and leaves every creation-related callback null, and the flag
  combinations that would break that pairing are compile errors.

`classdb_register_extension_class_virtual_method` is not part of this. It
registers a *new* virtual that script classes may override, and its engine body
is debug-only, so it adds no runtime behavior. GDScript overrides need that call
plus `get_virtual_func` for instances, and extension classes providing the
overrides cannot be registered descendants. Treat it as a separate feature.

### D7. No generator changes

Codegen emits metadata for *engine* classes: `Virtual.{Required,Optional,Meta}`,
`MemberFunctions`, `StaticFunctions`, enum/constant aliases, and engine-signal
descriptors. None of it describes a user extension class, and the extension API
does not need it. Method, signal, constant, and property-group metadata is
authored in the user class and read at comptime by the registration layer,
exactly like `Property` descriptors. Bindgen and codegen stay untouched for user metadata;
codegen only emits engine-class descriptors from the engine API. See
[architecture.md](architecture.md).

### D8. Editor-only classes use two editor-only registry lists

Editor tooling needs classes that exist only in the editor. An editor plugin is
still an extension class, but its parent `EditorPlugin` exists only in the
editor. Plain helpers (dock `Control`s, `EditorInspectorPlugin`,
`EditorImportPlugin`, `EditorExportPlugin`, gizmo helpers) derive from ordinary
engine classes but are equally meaningless in a game. `Registry` keeps two
editor-only lists and three public entry points:

| List | Public method | Runtime behavior |
|---|---|---|
| `Registry.classes` | `addClasses` (`ClassOptions`) | register/unregister at the class's level in game and editor |
| `Registry.editor_classes` | `addEditorClasses` (`EditorClassOptions`) | register/unregister only inside the editor; no plugin dispatch |
| `Registry.editor_plugin_classes` | `addEditorPluginClasses` (`EditorClassOptions`) | register/unregister and `editor_add_plugin`/`editor_remove_plugin` only inside the editor |

- The two editor-only methods take `EditorClassOptions`, a flat option set with
  only the states those classes can have: it forces `is_runtime = false` (the
  editor uses the real extension instance, not the runtime placeholder) and
  `is_abstract = false` (the editor instantiates the class), so neither field
  exists. Fields: `auto_onready`, `auto_property_cleanup`, `is_exposed`,
  `icon_path`, `is_virtual`, `depth`, with the same defaults as `ClassOptions`;
  there is no `ClassOptions.editor_plugin` field.
- Both groups need `register_at_level = .editor`: the lifecycle handles them only
  at that level, and a plugin's `EditorPlugin` parent exists only there.
  `addEditorClasses` returns
  `error.InvalidEditorClassRegistrationLevel` and `addEditorPluginClasses`
  returns `error.InvalidEditorPluginRegistrationLevel` at any other level; the
  methods do not log, so the entry symbol reports it.
- `addEditorPluginClasses` is a compile error unless `is_exposed = true` and
  every class inherits `EditorPlugin` through `Extends`/`Base`: the engine
  instantiates and adds a plugin by class name. `addEditorClasses` applies no
  base restriction. One call registers one kind, so a group cannot mix plugins
  with plain helpers or ordinary classes; register separate groups.
- Runtime lifecycle: initialization registers the ordinary list at each class's
  level, then runs the editor-only loops at the `.editor` level only when
  `Engine.is_editor_hint` is true. A tools-enabled binary raises that level even
  in a game run, so the hint is required in addition to the level; it is queried
  on demand and never cached because a process may switch modes. Inside the
  editor it registers `editor_classes` (ClassDB + post-registration callback, no
  plugin call), then `editor_plugin_classes` (ClassDB + post-registration
  callback, then `editor_add_plugin(class_name)`).
- Deinitialization unregisters ordinary classes, then removes each plugin
  (`editor_remove_plugin` *before* `classdb_unregister_extension_class`: the
  plugin has to leave the editor while its class still exists) and finally
  unregisters the editor helper classes. The hint gates the same paths, so a
  game run touches neither editor-only list even when its tools-enabled binary
  reached the `.editor` level. Handled entries are removed from the registry
  lists, so the minimum-level fallback cannot unregister them twice and covers
  ordinary classes only.

`src/example/TestEditorPlugin.zig` is the minimal plugin
(`example_editor.TestEditorPlugin`, no explicit `GodotClassName`): it extends
`EditorPlugin`, declares a `Base` marker and `_enter_tree`/`_exit_tree`
overrides, and owns an `Owned(TestEditorDock)` dock plus a
`Ref(TestInspectorPlugin)` helper. `_enter_tree` installs both
(`addControlToDock`, `addInspectorPlugin`); `_exit_tree` removes and releases
both. `src/entrypoint.zig` registers it with `addEditorPluginClasses` at the
`.editor` level. Helper examples: `src/example/TestEditorOnly.zig`
(`example_editor.TestEditorOnly`, extends `Node`), `src/example/TestEditorDock.zig`
(extends `Control`; `_enter_tree` adds a `Label` through the `take()` handoff),
and
`src/example/TestInspectorPlugin.zig` (extends `EditorInspectorPlugin`; only
`_canHandle` is declared, claiming `TestNode`). `src/entrypoint.zig` registers
all three in one `addEditorClasses` group, so they exist in the editor and are
never added as plugins.

## API surface

```zig
// implemented
godot.annotations.Signal("engine_name", .{ .{ "arg", i32 } }) // one flat signal declaration
godot.annotations.findSignals(T)         // signal discovery
godot.annotations.Constants(struct { ... }, .{ ... }) // one constants marker
godot.annotations.findConstants(T)       // constants discovery
godot.annotations.ConstantEntry          // one discovered integer constant
godot.annotations.PropertyGroups(.{ ... }) // one property-section tree
godot.annotations.Methods(.{ ... })       // one class-level method container
godot.annotations.Method(impl, options)   // one method declaration
godot.annotations.MethodResult(T)         // explicit result ownership; methods and virtuals
godot.annotations.findMethods(T)          // method discovery, one entry type per method
godot.registration.classdb.postRegistrationCallback(T)
godot.registration.PostRegistrationCallback
godot.registration.ClassOptions.is_virtual
godot.registration.ClassOptions.is_abstract      // no-instance class mode (D6)
godot.registration.EditorClassOptions            // shared editor-only group options (D8)
godot.registration.Registry.addEditorClasses     // editor-only helper classes (D8)
godot.registration.Registry.addEditorPluginClasses // editor-only plugin classes (D8)
godot.registration.Registry.editor_classes
godot.registration.Registry.editor_plugin_classes
```

The metadata queries these calls need come from the internal conversion layer:
it derives a declared type's engine Variant type and class name (following a
`Conversion` marker's engine representation) and is the only place that decides
value conversion. Registration passes declarations in and receives metadata; it
does not compose a class-name lookup at the call site.

Discovery follows one shape: a `find*` function scans the class's type
declarations, filters on `marker.Kind`, re-derives the family type, validates
its shape, and returns a comptime slice in declaration order. Every declaration
marker uses that identity: `signal`, `methods`, `constants`,
`property_groups`, and `override` for class-level declarations, plus the
callback kinds; `Conversion` is the type-attached `conversion` marker and
`MethodResult` is the `method_result` value-wrapper kind used by method
validation. `Init` is not a marker. Identity and the 14-kind table:
[annotations.md](annotations.md#marker-identity).

## Registration pipeline

`Registry` stores one entry per class with an optional erased callback,
specialized per class, that performs the class-level registration:

```zig
pub const RegisteredClass = struct {
    creation_info: interface.ClassCreationInfo6,
    data: *ClassRegistration,
    class_name: builtins.StringName,
    parent_class_name: builtins.StringName,
    post_registration_callback: ?PostRegistrationCallback,
};
```

`PostRegistrationCallback` is
`*const fn (interface.ClassLibraryPtr, *const builtins.StringName) void`. It
lives in `registration/classdb.zig`, next to the code that produces it, and is
re-exported. One callback body composes the families internally, so adding one
never changes the field. Before it checks whether any family exists,
`postRegistrationCallback` runs the compile-time member-namespace preflight from
`registration/member_names.zig`; conflicts fail the build before any engine
registration call.

`godot.lifecycle.initialize` calls it directly after `classdb_register_extension_class6`,
for the same class, in the same initialization level:

```zig
dispatch(.classdb_register_extension_class6, .{ library(), &class.class_name, &class.parent_class_name, &class.creation_info });
if (class.post_registration_callback) |post_registration| {
    post_registration(library(), &class.class_name);
}
```

Order inside the per-class function:

1. integer constants (`..._integer_constant`)
2. signals (`..._signal`)
3. methods (`..._method`)
4. generated property accessors (`..._method`, one getter and optional setter
   per `Property` field)
5. property groups (`..._property_group` / `..._property_subgroup`) and static
   properties (`..._property` / `..._property_indexed`) in `property.layout(T)`
   order, then hidden properties in declaration order

Constants, signals, methods, and property accessors are independent
registrations; the order is the family list in `registration/classdb.zig`. The
accessors must precede the properties because the engine resolves the accessor
method names when it registers a property. Argument names, Variant types, and
engine class names are expanded at comptime through the internal conversion
layer, and the engine copies the resulting metadata, so no per-value conversion
happens during registration.

The property revert callbacks are not part of that post-registration order:
they live in the class creation info, so `classdb_register_extension_class6`
installs them with the class. `registration/property.zig` owns the pair
(`revertCallbacks`, both null unless a field declares `.revert`); `Registry`
only composes it into the creation info, like `CreateInstance`/`FreeInstance`.
See [properties.md](properties.md#revert-values).

`classdb_unregister_extension_class` removes the class from ClassDB, so
deinitialization needs no per-surface calls. The engine owns the property
entries through the class `GDType`, which leaks until process exit; registration
creates new entries on the next load rather than reusing them.

Registration adds no allocation: the tables are comptime values, and the engine
copies each `StringName`/`PropertyInfo`/`String` during the call.

## Non-goals

- no dynamic `ClassCreationInfo6` set/get/property-list callbacks; the static
  property backend is the only one (D1). The revert callback pair is
  inspector-only metadata and never changes set/get dispatch
- no per-instance property list; the list is the engine-owned per-class ClassDB
  list
- no generator or bindings changes (D7)
- no vararg methods or default arguments (D4)
- no `validated_call_func` registration; the engine falls back to `ptrcall_func`
- no `classdb_register_extension_class_virtual_method` (D6)
- no extension-to-extension inheritance, which Godot 4 does not support
- no automatic registration of a class's Zig methods, enums, or signals:
  discovery is declaration-marker driven, never inferred from the class body
