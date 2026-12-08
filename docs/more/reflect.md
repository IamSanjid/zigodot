# Reflection

`reflect/` is hand-written support code. It generates no declarations and
registers no classes.

## Rules

- `initFieldsDefault` initializes ordinary Zig field defaults after
  `allocator.create`. It is generic and not annotation-specific.
- `hierarchy.zig` is the pure `Extends` primitive: `inheritsFrom` follows the
  chain, `extendsType` reports a declaration's direct parent. It applies to
  engine and extension classes and carries no generated-class or object policy;
  `objects.zig` and `extension.zig` layer that on top. Generated `upcast` uses
  the same rule; generated `downcast` asks the engine at runtime (`isClass`)
  instead.
- `objects.zig` classifies engine object classes (opaque generated classes such
  as `classes.core.Node`) and extension classes (Zig structs whose `Extends`
  chain reaches one); `isClassType` is either. Zero-field extension declarations
  are valid extension classes; use `isLikelyNamespace` with an `Extends` check
  to tell namespaces apart. `isNodeClass` and `isResourceClass` report whether a
  class type's `Extends` chain reaches `Node` or `Resource`; object pointers and
  non-class types return false.
- `objectTarget` classifies `*C`, `*const C`, `?*C` and `?*const C` as engine or
  extension object pointers; class values, arrays, many-pointers, and slices are
  not object pointers. `isOptionalPointer` recognizes only `?*T` and `?*const T`;
  optional many-pointers and slices are not pointer optionals.
- `isRefCounted` follows the `Extends` chain to `RefCounted`.
  `isRefCountedPointer` resolves the class behind `objectTarget`, so it accepts
  only a single-item pointer/optional pointer to a class type descending from
  `RefCounted`. Arrays, many-pointers, slices, and class values are rejected.
- `base.zig` discovers Base marker fields structurally (a normal struct declaring
  `BaseFor` plus `get`/`getConst`/`set` accessors), so `Variant` and registration
  can use them without importing annotations. `basePointer` uses the marker's
  mutable `get`; `basePointerConst` uses `getConst` for read-only walks.
- `extension.zig` resolves an extension class to the ultimate engine object it
  wraps (`EngineBaseType`) and walks the marker chain
  (`engineBasePointer`, or `engineBasePointerConst` for read-only views). Every
  extension level needs one
  `Base(<direct parent>)` marker field; the terminal engine class needs none.
  Missing or mismatched markers are compile errors.
- `className` returns `GodotClassName` when present, otherwise the exact short
  Zig type name. Registration and instance attachment use the same helper.
- `classNameOf` returns the engine class name of an object pointer type (`*C`,
  `?*C`, `*const C`, `?*const C`), empty otherwise. It composes `objectClassOf`
  and `className`, and backs the internal conversion layer's engine-class-name
  query. Engine-facing surfaces (properties, signal registration) ask that layer
  so a `Conversion` marker's engine type is followed; they never call
  `classNameOf` on the declared type. Enum/bitfield hints carry no class name
  unless the type is declared in the class's `Constants`, which supplies its own
  `<Class>.<Name>` qualifier.
- Reflection is query-only: it never owns instances, calls registration
  callbacks, or carries conversion policy. Declared-type support, metadata, and
  value conversion rules live in [conversion.md](conversion.md); `reflect`
  supplies the predicates and lookups that layer composes.

Annotations are separate. Use `annotations.initAnnotFieldsDefault` for
annotation fields and `registration` for lifecycle wiring.
