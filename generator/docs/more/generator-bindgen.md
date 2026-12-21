# Generator bindgen backend

Bindgen emits the raw standalone bindings under the bindgen layer root by default.
It is independent of codegen, and every generated wrapper takes an explicit
`dispatcher: anytype`.

Bindgen resolves one render plan for the extension API plus a separate plan for
the `interface.zig` wrapper, verifies both against their inputs before the
output root exists, and then walks the plan's tagged declaration list in
`dispatch.zig`. Renderers emit planned facts and do not resolve types again.

## Output

```text
<output_dir>/
  interface.zig
  enums.zig
  constants.zig
  native.zig
  singletons.zig
  utility/
  builtins/
    traits.zig       # generated managed/packed/heap classification
  classes/
```

`interface.zig` comes from `gdextension_interface.json`; the rest comes from
`extension_api.json`. Three files there are hand-written and not generated or
overwritten by bindgen:

- `bindings.zig`: the module entry point and aggregator, importing `tests.zig`
  from its `test` block;
- `lazy.zig`: the atomic first-use entry-point caches (see
  [Entry-point resolution](#entry-point-resolution));
- `tests.zig`: the bindings-module test root, built by `zig build test-bindings`.
  It is maintainer-only; `lazy.zig` carries no test blocks.

## Responsibilities

- interface enums, handles, aliases, structs, and function typedefs
- class bindings with ptrcall method invocation; builtin bindings with
  `variant_get_ptr_builtin_method`
- utility category wrappers; global constants/enums; native structure aliases
- singleton aliases onto the hand-written lazy cache (`lazy.Singleton`)
- documentation comments, deprecation notes, and default reconstruction

## Custom code

Bindgen customization data lives in:

```text
generator/bindgen/custom/
  builtins/<snake>.zig
  classes/<api_type>/<snake>.zig
  classes/<snake>.zig              # classes without api_type
  constants.zig
  enums.zig
  interface.zig
  native.zig
  singletons.zig
  utility/<category>.zig
```

Files use the shared section grammar from `generator/overlay/custom.zig`:

```zig
// @section file
// @section artifact name
// @section extend Target[,true]
// @section replace generatedName
```

- `file` adds file-scope code.
- `artifact` appends code to the generated class or builtin; the name identifies
  the added member and is collision-checked.
- `replace` replaces a generated class method with the supplied code. The name is
  the generated Zig identifier (for example `getInstanceId`). Builtin custom
  files consume file/artifact/extend sections only; class replacements are the
  supported replacement path.
- `extend` appends raw declarations inside the generated declaration or scope
  named `Target`. Class files use it for the class namespace itself and generated
  scopes such as `Virtual`, `Required`, `Optional`, `Properties`, a signal type,
  a property type, or an options struct. Enum declarations use the generated Zig
  enum type name: global enums in `enums.zig`, class enums in the class file,
  builtin enums in the builtin file, and interface enums in `interface.zig`.
  `,true` keeps the class-scope inheritance behavior, so a child class receives
  the extension too. Enum extensions are emitted inside the enum/bitfield body
  and inherited by codegen aliases automatically.

Code is inserted as-is and never compiled from the custom tree; unused class
replacements are errors. Comments inside section code appear in the generated
file as written.

## Templates

Bindgen templates live under:

```text
generator/bindgen/custom/templates/{classes,builtins}/*.zig.tpl
```

They use the shared template grammar from `generator/overlay/templates.zig`:

```zig
// @templates_for Object:derived
// @section artifact helper
pub fn helper(self: *{{Class}}, dispatcher: anytype) void { ... }
// @section_end artifact helper
```

Bindgen templates support artifact additions only; method replacement is a
per-artifact custom section. Templates may declare private helpers as well as
public methods, and each section is inserted as-is inside the generated class or
builtin. Placeholders are `{{Class}}`, `{{Builtin}}`, `{{dispatcher}}`,
`{{api_type}}`, and `{{method}}`; the codegen-only `{{binding_class}}` and
`{{binding_builtin}}` are unavailable. Template code must use imports already
emitted for the target artifact. Class template text that mentions `interface`
adds the `interface` import, and builtin files import it unconditionally; every
other import a template uses must already be emitted. Bindgen's template loader
rejects `replace` templates, so a method replacement stays a per-artifact
`replace` custom section.

## Generated builtin conversion methods

Bindgen does not auto-generate `toBinding` / `fromBinding` for every builtin;
that is a codegen-facing concern. Some bindgen custom builtin files add helpers
(`String`, `StringName`, `NodePath`, `Variant`), generated builtins get
conversions from the codegen template, and hand-written codegen builtins
implement their own.

## Entry-point resolution

Every generated wrapper resolves its engine entry point on first use through the
hand-written `lazy.zig`; no generated file declares a mutable entry-point cache.

```zig
// class method (generated class file)
const method_bind = lazy.MethodBind("Object", "get_class", 201670096, &.{}).get(dispatcher);

// builtin method / constructor / operator / destructor
lazy.BuiltinMethod(.aabb, "abs", 1576868580, &.{}).get(dispatcher)
lazy.Constructor(.aabb, 2).get(dispatcher)
lazy.Operator(.aabb, .equal, .aabb).get(dispatcher)
lazy.Destructor(.array).get(dispatcher)

// utility function
lazy.UtilityFunction("abs", 933234221, &.{}).get(dispatcher)
```

`singletons.zig` instead emits one alias per singleton:

```zig
pub const Engine = lazy.Singleton(classes.core.Engine, "Engine");
```

The helper probes the primary engine hash first, then each `hash_compatibility`
value from `extension_api.json`, stopping at the first hit; a miss panics with
the class/method name. Imports are relative and conditional: a class file emits
`const lazy = @import("../../lazy.zig")` (or `../lazy.zig` without an api type)
and its `interface` import only when used; a builtin file emits
`const lazy = @import("../lazy.zig")` only when it probes; utility files and
`singletons.zig` always import it. Duplicate lookups publish the same
process-lifetime pointer; the wrapper caches nothing.

## Important bindgen rules

- `Variant` is a size-only builtin needing custom code, not in
  `builtin_classes`; `Object` is a class, never a builtin.
- Constructors leave the result `undefined`; nontrivial results are initialized
  before ptrcall.
- Normal enum ptrcall slots are `i64`; bitfields use their canonical `i64`
  width. GDExtension interface flag bitfields use the translated C backing type,
  with final padding derived from `@bitSizeOf`; API bitfields use `u32`/`u64`.
- Option defaults and ownership follow [generator-abi.md](generator-abi.md):
  compile-time-safe defaults are non-optional and passed in place, runtime-owned
  defaults stay optional and are deinitialized only when bindgen constructed
  them.
- Default string literals use the cached `fromComptimeLatin1` constructors and
  are never deinitialized.
- Class names, enum names and API type paths are deterministic.
- Planning fails closed: an unknown native member type or singleton type aborts
  the run before any output is written.
- Class `Virtual` metadata includes inherited virtuals, with the derived class as
  the callback self type.
- Generated spelling comes from the shared `naming.zig` module; generated classes and
  builtins declare `GodotClassName` with the exact engine spelling for
  reflection.

## Known bindgen caveats

- Vararg fixed arguments are converted by the raw-layer `Variant.borrow` helper
  (takes `dispatcher`; accepts pointers to scalars, enums, bitfields, class
  pointers and inline builtins; packed arrays and heap-backed builtins need the
  owning constructor and are rejected). It returns a raw binding Variant, not
  the public codegen `Variant.borrow` that returns `Variant.Borrowed`. The
  `vargs` of a bindgen wrapper is a tuple or comptime-known array of binding
  Variants, and bindgen builds the engine pointer array from it. The caller
  supplies those Variants. Bindgen validates fixed argument types before
  emitting, so an API bump fails with
  `error.UnsupportedVarargFixedArgument` instead of a lazy caller error.
- Vararg return conversion is limited to the cases generated today; unsupported
  types fail generation explicitly.
- Enum and bitfield slots are canonical; see
  [generator-abi.md](generator-abi.md).
- The hand-written builtins aggregate is not generated by bindgen.
