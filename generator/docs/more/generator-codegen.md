# Generator codegen backend

Codegen emits the automatic-dispatch layer: its wrappers call
`dispatcher.default()` and convert between codegen-facing types and binding
types. `--out-dir` / `--output-dir` is required, `--out-dir` being canonical;
there is no fixed output path.

Codegen resolves and verifies its render plan before creating the output root,
then `dispatch.zig` walks the plan's tagged declaration list. Renderers emit
planned facts (types, defaults, return ownership, class metadata) and do not
resolve types or traverse the schema again. Unknown singleton types fail
planning.

## Output

```text
<out_dir>/
  classes/
    classes.zig
    <api_type>/<api_type>.zig
    <api_type>/<snake>.zig
  utility/
    utility.zig
    <category>.zig
  builtins/generated/<snake>.zig
  constants.zig
  enums.zig
  native.zig
  singletons.zig
```

Codegen does not generate `builtins/builtins.zig`, the hand-written
`dispatcher.zig`, `lifecycle.zig`, `variant_args.zig`, or the public facade
`godot.zig`.

## Import contract

- bindings: a module named `bindings` by default (`--bindings-module` renames it).
- dispatcher: the hand-written file at `<out_dir>/dispatcher.zig`, imported
  relatively: `../../dispatcher.zig` from `classes/<api_type>/` and
  `builtins/generated/`, `../dispatcher.zig` from `classes/` and `utility/`, and
  `dispatcher.zig` from `singletons.zig`.
- reflect: the hand-written file at `<out_dir>/reflect/reflect.zig`, imported as
  `reflect` with `../../reflect/reflect.zig`. Every generated class file imports
  it; of the generated builtins only the ones whose custom sections need it
  (`Array`, `Dictionary`, `StringName`) do.
- builtins: through the hand-written aggregate; classes use
  `../../builtins/builtins.zig`, utility uses `../builtins/builtins.zig`, and
  generated builtins use `../builtins.zig`.
- `variant_args.zig`: class, generated-builtin, and utility files import the
  hand-written `<out_dir>/variant_args.zig` only when a vararg wrapper renders;
  `../../variant_args.zig` from class files with an api type and from generated
  builtins; `../variant_args.zig` from class files without an api type and from
  utility.
- `ownership.zig`: class files import it only when a signature references
  `ownership.Ref` (`constructLegacy` or a `RefCounted` engine-method result);
  `../../ownership.zig` with an api type, `../ownership.zig` without.
- `construct.zig`: class files import it for the class-level `construct` alias
  (see [Classes](#classes)); `../../construct.zig` with an api type,
  `../construct.zig` without.
- `enums.zig`: class files import it when a signature references an engine enum
  type; `../../enums.zig` with an api type, `../enums.zig` without.
- `signal.zig`: class files import it as `signal_mod` whenever they declare any
  signal, own or inherited, because they also carry the shared `signal` method
  (see [Engine signal descriptors](#engine-signal-descriptors)); a class with no
  signals imports neither. `../../signal.zig` with an api type, `../signal.zig`
  without.
- the generated `Callable` builtin also aliases the hand-written
  `<out_dir>/callable.zig` as `../../callable.zig` (see
  [Hand-written callable aliases](#hand-written-callable-aliases)); no other
  generated builtin imports hand-written code.
- `interface`: C spellings that leak out of `extension_api.json` resolve through
  `gdextension_interface.json` when `--interface-json` is supplied. The shared
  resolver renders them as `bindings.interface.<Type>` (the `bindings` import
  already exists) and `[*c]` chains for raw multi-level pointers; an unknown C
  type fails generation instead of being guessed.
- `naming` supplies the shared naming policy; generated classes and builtins
  expose `GodotClassName`, used by `StringName.fromType`.

## Classes

Each class is a codegen-owned `opaque` type with:

- `Extends` pointing at the codegen base class or `void`
- class constants and enums as binding aliases
- a class-level `construct` alias for instantiable non-singletons:
  `pub const construct = construct_mod.Construct(@This())` from the hand-written
  `construct.zig` sends `NOTIFICATION_POSTINITIALIZE` after construction and
  returns the class's typed handle: `ownership.Ref(Class)` for a `RefCounted`
  class, `ownership.Owned(Class)` otherwise.
- `constructLegacy()` for instantiable non-singletons, also returning the typed
  handle: it calls the deprecated raw binding constructor, which sends
  `NOTIFICATION_POSTINITIALIZE` internally and needs the explicit `initRef` for
  `RefCounted`. Its result is moved into the handle with the generated struct
  literal `.{ .ptr = if (value) |ptr| @ptrCast(ptr) else null }`, taking over the
  creation pointer/reference instead of retaining again. `constructLegacy()` is
  omitted under `--strip-deprecation`.
- `Virtual.Required` / `Virtual.Optional` codegen-typed callbacks, including
  inherited virtuals. Argument and return types stay raw borrowed pointers,
  including `RefCounted` returns (`?*Class`), because a virtual return slot is
  engine `Ref` storage written through the ptrcall rule, never an
  `ownership.Ref`. A user override may wrap the result in `MethodResult(T)`; the
  generated signature is unchanged (see
  [virtuals.md#result-ownership](../../../docs/more/virtuals.md#result-ownership)). Required
  virtuals are metadata only; optional wrappers forward to the binding virtual
  wrappers and follow the engine-method return rule (`ownership.Ref` for a
  `RefCounted` result).
- one `signal_mod.Signal` descriptor per own engine class signal with resolved
  argument declarations (the same unified descriptor `godot.annotations.Signal`
  declares), plus one `Extends.<Name>` alias per inherited signal
- a shared `signal` method, `pub const signal = signal_mod.signal;`, emitted once
  after all descriptors and aliases, so `self.signal(.Sig)` returns the
  instance-bound `signal_mod.SignalInstance` handle for own and inherited
  signals; a class with no signals emits no signal declarations and imports
  neither `signal_mod` nor the alias
- a `Properties` namespace with codegen `Type`, getter, setter and index
- methods and options structs

Methods:

- wrappers acquire the dispatcher with `dispatcher.default()`
- a `RefCounted` class return becomes `ownership.Ref(Class)`: the wrapper moves
  the binding's raw owning pointer into a `Ref` struct literal with no extra
  retain, and other object returns stay raw pointers.
- class self is `@ptrCast(self)` at the binding boundary; class pointer args use
  `@ptrCast`
- builtins use `toBinding` / `fromBinding`; enums and native types are already
  aliases
- optional arguments use a generated options struct with field-wise
  `toBinding()`: compile-time defaults (primitives, enums, bitfields,
  Color/Vector/Rect types) are non-optional fields converted directly,
  runtime-owned defaults stay optional via the `if (self.field) |value|` path,
  and caller-provided values stay borrowed with only binding-constructed
  defaults deinitialized
- varargs take `vargs: anytype` over a tuple or comptime-known array of supported
  Zig values: `variant_args.varArgs` encodes them into codegen Variants, each is
  bridged with `toBinding` into a binding Variant stack array, and owned encoded
  entries are released after the synchronous binding call

Inherited methods and optional virtuals are forwarded through the binding class
so parent virtual behavior remains reachable.

## Generated builtins

One file is generated per non-primitive `builtin_classes` entry at
`<out_dir>/builtins/generated/<snake>.zig`. It contains:

- `extern struct` layout using the selected build configuration
- size/offset/alignment checks
- constructors, operators, methods, varargs and custom-method support
- `toBinding` / `fromBinding` from
  `generator/codegen/custom/templates/builtins/conversions.zig.tpl`
- `from<GodotClassName>(value)`: the self copy constructor for every managed and
  packed builtin. The hand-written layer uses it where it needs another owned handle
  (`godot.collections` `toEngine`, `.borrow` method and virtual results); a
  transferred method or virtual result (`.take` or a plain virtual result) moves
  the implementation handle instead of copying. See
  [conversion.md](../../../docs/more/conversion.md).

Neither `Object` (a class) nor `Variant` (not in `builtin_classes`) gets a
generated builtin file.

### Hand-written callable aliases

`builtins/generated/callable.zig` is the one generated builtin that aliases a
hand-written policy module. `generator/codegen/custom/builtins/callable.zig`
contributes five alias-only artifact sections to the hand-written
`<out_dir>/callable.zig`: `fromClosure`, `fromClosureWithObject`,
`fromMemberMethod`, `fromMemberMethodWithObject`, and `MemberContext`. Each
section is a `pub const <name> = @import("../../callable.zig").<name>;` line.

The implementation and policy stay in the hand-written `<out_dir>/callable.zig`;
the generated file carries aliases only. Because `callable.zig` imports the
builtins aggregate, this is a deliberate file-level cycle: generated builtins ->
`callable.zig` -> builtins aggregate -> generated builtins. Keep it alias-only:
no implementation, option validation, or conversion policy in the custom file,
and no other generated builtin may import hand-written policy.

### Engine signal descriptors

Engine class signals use the unified `signal_mod.Signal` descriptor
`godot.annotations.Signal` declares:

```zig
pub const ChildEnteredTree = signal_mod.Signal("child_entered_tree", .{
    .{ "node", ?*Node },
});
```

- The generated side carries the comptime engine name and the resolved argument
  declarations, plus one shared `signal` method
  (`pub const signal = signal_mod.signal;`): `self.signal(.Sig)` forwards to
  `signal_mod.signal(self, .Sig)` and returns the instance-bound handle. The
  method is emitted after the own descriptors and inherited aliases for every
  class that declares a signal, so a class with only inherited signals still
  binds them through `self.signal(.InheritedSig)`.
  `signal.zig` supplies the descriptor surface (`name`, `args`,
  `ConnectOptions`, marker identity, typed emit, typed connect, compile-time
  validation, the connect flag policy, and the `Connection` handle), so
  generated output has no connect or emit policy and no per-signal wrappers.
- Codegen resolves argument types through the same class/type mapping as method
  signatures; object-pointer arguments are optional (`?*Node`) because engine
  callables reject non-optional handler parameters, though the engine still
  passes the object. Other arguments keep their resolved spelling (`i64`,
  `builtins.String`, `builtins.PackedStringArray`, ...).
- Engine `float` arguments are the exception: always `f64` regardless of the
  build's `real_t` (`f32` in the default configuration), because signal
  arguments travel as Variants where the Godot API `float` is a double. The
  ptrcall `real_t` spelling does not apply, and typed emit/connect use `f64`
  handlers and values. See
  [signals.md#generated-engine-signals](../../../docs/more/signals.md#generated-engine-signals).
- A class file with own or inherited signals imports `<out_dir>/signal.zig` as
  `signal_mod` (relative to the class file), forming a deliberate file-level
  cycle with the `classes` aggregate that `signal.zig` imports; keep generated
  class files to the descriptors, the inherited aliases, the shared `signal`
  method, and that import. Classes without signals emit none of them.
- The canonical contract, registration caveat, and live coverage are in
  [signals.md#generated-engine-signals](../../../docs/more/signals.md#generated-engine-signals).
- Generator tests (`zig build test-gen`) pin the descriptor shape, import,
  shared `signal` method and its single occurrence for own-only and
  inherited-only classes, the absence of both for classes without signals, the
  `?*Node` object argument, the `f64` mapping of `float` arguments regardless of
  `real_t` or input `meta` (`int` stays `i64`), and the absence of connect
  policy.

### Hand-written builtins

These builtins are hand-written under `src/godot/builtins/`:

```text
AABB Basis Color Plane Projection Quaternion Rect2 Rect2i RID
Transform2D Transform3D Vector2 Vector2i Vector3 Vector3i Vector4 Vector4i
```

For these, codegen emits top-level functions only; it does not emit an
`extern struct` declaration. Instead the generated file imports:

```zig
const builtins = @import("../builtins.zig");
```

and qualifies every builtin type reference:

```zig
pub inline fn angle(self: *const builtins.Vector2) f32 {
    const result = bindings.builtins.Vector2.angle(
        @ptrCast(self),
        dispatcher.default(),
    );
    return result;
}
```

Templates, replacements and method additions still apply unchanged, and template
`{{Builtin}}` resolves to `builtins.<Name>` for these files. Layout checks and
the extern struct declaration are skipped because the hand-written type remains
the single declaration. The generated file is a top-level function library, not
an aggregate entry; the aggregate still points at the hand-written
implementation, which keeps one authoritative type declaration while
hand-written code imports the generated file as a namespace.

Update the hand-written table in `generator/codegen/plan/imports.zig` when a
builtin is added or removed.

## Utility

`utility/<category>.zig` contains static wrappers:

```zig
pub inline fn sin(angle: f64) f64 {
    return bindings.utility.math.sin(dispatcher.default(), angle);
}
```

Class pointers use `@ptrCast`; builtins use `toBinding` / `fromBinding`; enums and
native values are direct. Vararg functions take `vargs: anytype`, encode the
values through `variant_args.varArgs`, and pass the bridged binding Variant
array to the binding call.

## Artifacts

- `constants.zig`: global constant values as literals (the bindings aggregate
  does not expose `bindings.constants`)
- `enums.zig`: aliases to `bindings.enums`, so bindgen enum-body extensions like
  `PropertyUsageFlags.exported` are inherited
- `native.zig`: aliases to `bindings.native`
- `singletons.zig`: high-level singleton accessors delegating to the bindings
  lazy cache; each `get()` returns
  `@ptrCast(bindings.singletons.<Name>.get(dispatcher.default()))`, with no local
  instance global.

## Function metadata

Every generated class, generated builtin struct, and top-level hand-written
builtin namespace gets:

```zig
pub const MemberFunctions = struct {
    pub const methodName = Owner.methodName;
};

pub const StaticFunctions = struct {
    pub const staticMethodName = Owner.staticMethodName;
};
```

These alias the actual generated functions rather than storing standalone
signature types, so reflection sees a real function value; how consumers
(including hand-written code) use them is a library concern.

Rules:

- `MemberFunctions` holds non-static methods and `StaticFunctions` static
  methods; class and builtin constructors, builtin destructors and operators are
  excluded.
- Class `Virtual` metadata includes inherited virtuals, with the child class as
  the callback `self` type; optional virtual wrappers are ordinary generated
  member functions and appear in `MemberFunctions`.
- `Virtual.Meta` carries the engine hash, staticness, and the exact
  `godot_name` from `extension_api.json`, so registration need not repeat a name
  conversion.
- Inherited methods appear in the derived class metadata because the wrappers
  exist there.
- Metadata is generated after API methods, so custom/template replacements keep
  their entry; helper additions are not Godot API methods.
- Zig-keyword method names are escaped in both the field and alias.

For hand-written builtins the metadata is top-level and aliases through the file
module:

```zig
const _self = @This();

pub const MemberFunctions = struct {
    pub const angle = _self.angle;
};
```

## Custom overlays

Codegen custom data lives under:

```text
generator/codegen/custom/
  classes/<api_type>/<snake>.zig
  classes/<snake>.zig
  builtins/<snake>.zig
  utility/<category>.zig
  templates/classes/*.zig.tpl
  templates/builtins/*.zig.tpl
```

`--custom-root` relocates the whole tree (default `generator/codegen/custom`):
custom section reads and the unsupported-overlay probe resolve under it, and
templates load from its `templates/` subdirectory.

Codegen custom files use the shared section grammar from
`generator/overlay/custom.zig`:

```zig
// @section file
// @section artifact name
// @section replace methodName
```

- `file` adds file-scope code.
- `artifact` appends a new member and collision-checks its name.
- `replace` replaces a generated method.

Section code is inserted verbatim, so comments written in `custom/` files or
`templates/` `.zig.tpl` files appear in the generated output as written.

`extend` sections are bindgen-only and rejected by codegen. Codegen global,
class and builtin enums alias the binding enums, so bindgen enum-body extensions
flow through automatically; there is no separate enum body to insert into.

Templates use the same grammar from `generator/overlay/templates.zig` with a
file-level target directive. Codegen supports `replace` and `artifact`; bindgen
supports `artifact` additions only, and class replacement is a per-artifact
`replace` custom section.

```zig
// @templates_for Node:derived, Control, Button
// @section replace process
// @section_end replace process

// @section artifact helper
// @section_end artifact helper
```

- `@templates_for` is optional (omitted or `*` means every type) and applies to
  every block in the file; split files for different targets.
- `Node` is exact; `Node:derived` also applies to descendants.
- `replace` targets generated Zig identifiers (`do_thing` -> `doThing`); an
  artifact's Zig identifier is the section name.
- Builtins cannot use `:derived` and must be generated, non-primitive types.
- Unknown targets and duplicate method names are errors; a missing replacement
  target is a no-op.
- Use per-artifact custom overlays for a one-class replacement.

Placeholders: `{{Class}}`, `{{Builtin}}`, `{{binding_class}}`,
`{{binding_builtin}}`, `{{api_type}}`, `{{dispatcher}}`, `{{method}}`. The
`{{method}}` value is the raw API name for replacements and the declared name
for additions.

Substitution is literal; the renderer does not add prefixes.

- `{{Builtin}}` is a bare `Name` for generated struct builtins and already
  `builtins.Name` for hand-written top-level builtins.
- `{{binding_builtin}}` is always `builtins.Name`; templates normally write
  `bindings.{{binding_builtin}}`.

Do not write `builtins.{{Builtin}}` in a template that must work for hand-written
builtins; it would render as `builtins.builtins.Name`.

Precedence:

1. per-artifact `replace` section
2. template replacement
3. generated method

Template additions are emitted after generated methods and before per-artifact
`artifact` additions. Names must not collide.

## Unsupported overlays

These overlays are intentionally unsupported; codegen warns and ignores them if
present:

```text
generator/codegen/custom/constants.zig
generator/codegen/custom/enums.zig
generator/codegen/custom/native.zig
generator/codegen/custom/singletons.zig
```

Utility templates are also unsupported.
