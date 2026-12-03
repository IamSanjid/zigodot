//! Declared Zig value <-> engine value conversion. Not public API: Variant and
//! declared-type rules live here, ptrcall slot rules in `ptrcall.zig`. Decode
//! intents are call-scoped borrowed or storing owned; encode intents are the
//! copy destination and the transferred method/virtual result. See
//! docs/conversion.md.

pub const Path = enum { variant, ptrcall };

pub const Support = struct {
    /// A Variant representation exists. `variantType` may still be null for
    /// `Variant` itself, which stores transparently.
    variant: bool,
    /// A ptrcall representation exists.
    ptrcall: bool,
};

/// Borrowed engine form of a converter's engine type. `to_engine` and
/// `from_borrowed` exchange this form; conversion never owns or releases it.
pub const BorrowedForm = conversion_marker.BorrowedForm;

/// Conversion support for `T`, following one `Conversion` marker.
pub fn support(comptime T: type) Support {
    return SupportCache(T).value;
}

/// The engine type `T` converts to: `T` for a directly supported type, the
/// marker's `Engine` for a converter, and null when neither applies.
pub fn engineType(comptime T: type) ?type {
    return EngineTypeCache(T).value;
}

/// The Variant type of `T`'s engine representation. Null for `Variant` itself
/// (transparent storage) and for types with no Variant representation.
pub fn variantType(comptime T: type) ?interface.VariantType {
    return VariantTypeCache(T).value;
}

/// Variant type for one engine value; `void` and `Variant` are `.nil`.
pub fn variantTypeOrNil(comptime T: type) interface.VariantType {
    if (comptime T == void or T == builtins.Variant) return .nil;
    return comptime variantType(T) orelse @compileError(std.fmt.comptimePrint(
        "engine value type '{s}' has Variant support but no Variant type; " ++
            "declare a custom Conversion marker for it.",
        .{@typeName(T)},
    ));
}

/// The engine class name of `T`'s engine representation, or empty when it is
/// not an object pointer. Follows a converter's engine type.
pub fn engineClassName(comptime T: type) [:0]const u8 {
    const Engine = engineType(T) orelse return "";
    return reflect.classNameOf(Engine);
}

fn SupportCache(comptime T: type) type {
    return struct {
        const value: Support = computeSupport(T);
    };
}

fn computeSupport(comptime T: type) Support {
    const info = comptime markerInfo(T) orelse return directSupport(T);
    return directSupport(info.engine);
}

fn EngineTypeCache(comptime T: type) type {
    return struct {
        const value = computeEngineType(T);
    };
}

fn computeEngineType(comptime T: type) ?type {
    if (comptime markerInfo(T)) |info| return info.engine;
    const direct = comptime directSupport(T);
    return if (direct.variant or direct.ptrcall) T else null;
}

fn VariantTypeCache(comptime T: type) type {
    return struct {
        const value = computeVariantType(T);
    };
}

fn computeVariantType(comptime T: type) ?interface.VariantType {
    const Engine = engineType(T) orelse return null;
    return builtins.Variant.typeFor(Engine);
}

/// Compile-checks that `T` has `path` support, with an error that names
/// `context`. No conversion is a context error; a malformed marker points at
/// the marker field instead.
pub fn checkSupported(comptime T: type, comptime path: Path, comptime context: []const u8) void {
    const available = comptime support(T);
    const ok = comptime switch (path) {
        .variant => available.variant,
        .ptrcall => available.ptrcall,
    };
    if (comptime !ok) @compileError(noConversionMessage(T, path, context));
}

/// `checkSupported` for both the Variant and ptrcall paths.
pub fn checkBoth(comptime T: type, comptime context: []const u8) void {
    checkSupported(T, .variant, context);
    checkSupported(T, .ptrcall, context);
}

/// Checks that `T` can be read into an engine value for `path`: a direct type
/// needs `path` support, and a converter needs its `.to_engine` borrowed view.
pub fn checkReadable(comptime T: type, comptime path: Path, comptime context: []const u8) void {
    checkSupported(T, path, context);
    const info = comptime markerInfo(T) orelse return;
    requireHook(
        T,
        "to_engine",
        conversion_marker.hasHook(info.marker.toEngine),
        context,
        "a readable surface needs a borrowed engine view",
    );
}

/// Checks that `T` can be decoded into storage for `path`: a direct type needs
/// `path` support, and a converter needs `.from_engine` plus, when its engine
/// representation owns storage, `.cleanup`.
pub fn checkWritable(comptime T: type, comptime path: Path, comptime context: []const u8) void {
    checkSupported(T, path, context);
    const info = comptime markerInfo(T) orelse return;
    requireHook(
        T,
        "from_engine",
        conversion_marker.hasHook(info.marker.fromEngine),
        context,
        "a storing surface needs an owned decode",
    );
    checkCleanable(T, context);
}

/// Checks that a stored `T` can be released: a converter that adopts engine
/// storage needs `.cleanup`. Direct managed values and `Variant` deinit; plain
/// values and pointers need no release.
pub fn checkCleanable(comptime T: type, comptime context: []const u8) void {
    const info = comptime markerInfo(T) orelse return;
    if (comptime engineRepresentationIsBorrowed(info.engine)) return;
    requireHook(
        T,
        "cleanup",
        conversion_marker.hasHook(info.marker.cleanup),
        context,
        "the stored value adopts engine storage",
    );
}

/// Checks that `T` can be transferred to an engine destination for `path`: a
/// converter needs `.take_to_engine`.
pub fn checkTransferable(comptime T: type, comptime path: Path, comptime context: []const u8) void {
    checkSupported(T, path, context);
    const info = comptime markerInfo(T) orelse return;
    requireHook(
        T,
        "take_to_engine",
        conversion_marker.hasHook(info.marker.takeToEngine),
        context,
        "a transfer destination needs an owned engine value",
    );
}

/// True when a declared type owns storage that its lifecycle must release. A
/// direct `RefCounted` pointer is included for surface lifecycle selection;
/// `releaseValue` leaves that release to the property surface.
pub fn requiresOwnership(comptime T: type) bool {
    if (comptime markerInfo(T)) |info| {
        if (!engineRepresentationIsBorrowed(info.engine)) return true;
        return conversion_marker.hasHook(info.marker.cleanup);
    }
    return builtins.isManaged(T) or T == builtins.Variant or reflect.isRefCountedPointer(T);
}

/// True when `releaseValue` can release a decoded `T`: a direct `Variant` or
/// managed builtin deinits and a converter runs its `.cleanup` hook. A direct
/// `RefCounted` pointer and a storage-owning converter without `.cleanup` are
/// released by their surface instead. Values that own nothing release nothing
/// and qualify.
pub fn canReleaseValue(comptime T: type) bool {
    if (comptime markerInfo(T)) |info| {
        if (comptime conversion_marker.hasHook(info.marker.cleanup)) return true;
        return comptime engineRepresentationIsBorrowed(info.engine);
    }
    if (comptime T == builtins.Variant or builtins.isManaged(T)) return true;
    return comptime !reflect.isRefCountedPointer(T);
}

/// Decodes `T` from a Variant without taking ownership. Direct managed, packed,
/// and `Variant` values alias the payload; a converter calls `.from_borrowed` on
/// the borrowed engine view when present, and otherwise a value converter calls
/// `.from_engine` on a borrow-like engine value.
pub fn decodeBorrowed(comptime T: type, value: *const builtins.Variant) ?T {
    checkSupported(T, .variant, "decodeBorrowed");
    if (comptime markerInfo(T)) |info| {
        if (comptime conversion_marker.hasHook(info.marker.fromBorrowed)) {
            if (comptime engineBorrowedByPointer(info.engine)) {
                const engine_pointer = value.getInternalPtrConst(info.engine) orelse return null;
                return callFromBorrowed(T, info, engine_pointer, "decodeBorrowed");
            }
            const engine_value = value.asDeclared(info.engine) orelse return null;
            return callFromBorrowed(T, info, engine_value, "decodeBorrowed");
        }
        checkCallScopedEngine(info.engine, T, "decodeBorrowed");
        const engine_value = value.asDeclared(info.engine) orelse return null;
        return callFromEngine(T, info, engine_value, "decodeBorrowed");
    }
    if (comptime T == builtins.Variant) return value.*;
    if (comptime engineBorrowedByPointer(T)) {
        const pointer = value.getInternalPtrConst(T) orelse return null;
        return pointer.*;
    }
    return value.asDeclared(T);
}

/// Decodes `T` for a storing surface. Direct types use `asDeclared`'s owning
/// decode; a converter receives the owned engine value and `.from_engine` takes
/// it over. The storing surface releases the result through `releaseValue`.
pub fn decodeOwnedVariant(comptime T: type, value: *const builtins.Variant) ?T {
    checkSupported(T, .variant, "decodeOwnedVariant");
    if (comptime markerInfo(T)) |info| {
        checkCleanable(T, "decodeOwnedVariant");
        const engine_value = value.asDeclared(info.engine) orelse return null;
        return callFromEngine(T, info, engine_value, "decodeOwnedVariant");
    }
    return value.asDeclared(T);
}

/// Decodes `T` from one ptrcall argument slot. Slots are engine-owned for the
/// call; decodes are borrowed and nothing is released.
pub fn decodePtrcallSlot(comptime T: type, raw: ?*const anyopaque) T {
    checkSupported(T, .ptrcall, "decodePtrcallSlot");
    if (comptime markerInfo(T)) |info| {
        const engine_value = ptrcall.decodeDirectPtr(info.engine, raw);
        if (comptime conversion_marker.hasHook(info.marker.fromBorrowed)) {
            if (comptime engineBorrowedByPointer(info.engine)) {
                // The slot is a by-value engine copy; `.from_borrowed` sees a
                // call-scoped pointer to it and must not keep the pointer.
                const borrowed = engine_value;
                return callFromBorrowed(T, info, &borrowed, "decodePtrcallSlot");
            }
            return callFromBorrowed(T, info, engine_value, "decodePtrcallSlot");
        }
        checkCallScopedEngine(info.engine, T, "decodePtrcallSlot");
        return callFromEngine(T, info, engine_value, "decodePtrcallSlot");
    }
    return ptrcall.decodeDirectPtr(T, raw);
}

/// Decodes `T` from one ptrcall argument slot into a stored, owning value. The
/// slot is engine-owned: a managed or packed engine value is copied, a converter
/// adopts that copy through `.from_engine`, and plain values stay by value. Used
/// by generated property accessors, whose argument becomes field storage.
pub fn decodeOwnedPtrcallSlot(comptime T: type, raw: ?*const anyopaque) T {
    checkSupported(T, .ptrcall, "decodeOwnedPtrcallSlot");
    if (comptime markerInfo(T)) |info| {
        var engine_value = ptrcall.decodeDirectPtr(info.engine, raw);
        if (comptime engineBorrowedByPointer(info.engine)) {
            engine_value = copyManagedBuiltin(info.engine, engine_value);
        }
        checkCleanable(T, "decodeOwnedPtrcallSlot");
        return callFromEngine(T, info, engine_value, "decodeOwnedPtrcallSlot");
    }
    if (comptime T == builtins.Variant) {
        return ptrcall.decodeDirectPtr(T, raw).clone();
    }
    if (comptime builtins.isManaged(T)) {
        return copyManagedBuiltin(T, ptrcall.decodeDirectPtr(T, raw));
    }
    return ptrcall.decodeDirectPtr(T, raw);
}

/// Releases one stored declared value. A converter runs its `.cleanup` hook;
/// direct managed, packed, and `Variant` values deinit. Values that own nothing
/// need no call.
pub fn releaseValue(comptime T: type, value: *T) void {
    if (comptime markerInfo(T)) |info| {
        if (comptime conversion_marker.hasHook(info.marker.cleanup)) {
            info.marker.cleanup(value);
        }
        return;
    }
    if (comptime T == builtins.Variant or builtins.isManaged(T)) {
        value.deinit();
    }
}

/// Replaces a stored value and takes ownership of `new_value`. The caller passes
/// a separately owned value; the engine property decode always does.
pub fn replaceValue(comptime T: type, value: *T, new_value: T) void {
    releaseValue(T, value);
    value.* = new_value;
}

/// True when `T` is a valid call-scoped borrowed value: direct types qualify; a
/// converter needs `.from_borrowed`, or a value converter (borrow-like engine,
/// `.from_engine`, no `.cleanup`). Call-surface diagnostics live in `call.zig`.
pub fn supportsCallScoped(comptime T: type) bool {
    const info = comptime markerInfo(T) orelse return true;
    if (comptime conversion_marker.hasHook(info.marker.fromBorrowed)) return true;
    return conversion_marker.hasHook(info.marker.fromEngine) and
        engineRepresentationIsBorrowed(info.engine) and
        !conversion_marker.hasHook(info.marker.cleanup);
}

/// Compile-checks that a call-scoped converter engine representation is
/// borrow-like. Managed, heap, and packed builtins and `RefCounted` object
/// pointers own engine storage; those converters are storage/result types.
fn checkCallScopedEngine(
    comptime Engine: type,
    comptime T: type,
    comptime context: []const u8,
) void {
    if (comptime engineRepresentationIsBorrowed(Engine)) return;
    @compileError(std.fmt.comptimePrint(
        "{s}: type '{s}' has engine representation '{s}', whose borrowed form owns storage; " ++
            "call-scoped converter decode accepts only plain/scalar or non-RefCounted object engines",
        .{ context, @typeName(T), @typeName(Engine) },
    ));
}

/// True when `Engine` owns no storage: a canonical scalar, a plain builtin, or a
/// non-`RefCounted` object pointer. Managed, heap, and packed builtins and
/// `RefCounted` object pointers own storage.
fn engineRepresentationIsBorrowed(comptime Engine: type) bool {
    if (comptime reflect.objectTarget(Engine) != null) return !reflect.isRefCountedPointer(Engine);
    if (comptime builtins.Variant.typeFor(Engine) == null) return true;
    return comptime bindings.builtins.traits.kindOf(Engine) == .plain;
}

/// Copy destination: `value` stays owned and the Variant gets its own copy.
/// See docs/conversion.md#encode-destinations.
pub fn encodeVariant(comptime T: type, value: anytype, out: *builtins.Variant) void {
    checkSupported(T, .variant, "encodeVariant");
    if (comptime markerInfo(T)) |info| {
        const declared: T = exactValue(T, value);
        const borrowed = callToEngine(T, info, &declared, "encodeVariant");
        const engine_value = engineBorrowedValue(info.engine, borrowed);
        out.* = builtins.Variant.initDeclared(info.engine, engine_value);
        return;
    }
    out.* = builtins.Variant.initDeclared(T, value);
}

/// Transfer destination: the owned result moves into the Variant; nothing is
/// deinited. See docs/conversion.md#encode-destinations.
pub fn encodeResultVariant(comptime T: type, value: *T, out: *builtins.Variant) void {
    checkSupported(T, .variant, "encodeResultVariant");
    if (comptime markerInfo(T)) |info| {
        const engine_value = callTakeToEngine(T, info, value, "encodeResultVariant");
        out.* = adoptEngineVariant(info.engine, engine_value);
        return;
    }
    if (comptime T == builtins.Variant) {
        out.* = builtins.Variant.moveFrom(value);
        return;
    }
    if (comptime reflect.objectTarget(T) != null) {
        out.* = builtins.Variant.initDeclared(T, value.*);
        return;
    }
    if (comptime bindings.builtins.traits.isManagedBuiltin(T)) {
        out.* = builtins.Variant.initOwnedBuiltin(T, value.*);
        return;
    }
    out.* = builtins.Variant.initDeclared(T, value.*);
}

/// Builds an owning Variant that adopts one `take_to_engine` value.
fn adoptEngineVariant(comptime Engine: type, engine_value: Engine) builtins.Variant {
    if (comptime reflect.objectTarget(Engine) != null) {
        return builtins.Variant.initOwnedObject(Engine, engine_value);
    }
    if (comptime bindings.builtins.traits.isManagedBuiltin(Engine)) {
        return builtins.Variant.initOwnedBuiltin(Engine, engine_value);
    }
    return builtins.Variant.initDeclared(Engine, engine_value);
}

/// Transfer destination: the owned result moves into the ptrcall slot; nothing
/// is deinited. See docs/conversion.md#encode-destinations.
pub fn encodePtrcallSlot(comptime T: type, value: *T, raw: ?*anyopaque) void {
    checkSupported(T, .ptrcall, "encodePtrcallSlot");
    if (comptime markerInfo(T)) |info| {
        const engine_value = callTakeToEngine(T, info, value, "encodePtrcallSlot");
        if (comptime reflect.objectTarget(info.engine) != null) {
            ptrcall.writeOwnedObject(info.engine, engine_value, raw);
        } else {
            ptrcall.encodeDirectPtr(info.engine, engine_value, raw);
        }
        return;
    }
    ptrcall.encodeDirectPtr(T, value.*, raw);
}

/// Copy destination: the implementation keeps `value`; the slot copies or
/// retains. See docs/conversion.md#encode-destinations.
pub fn encodeBorrowedPtrcallSlot(comptime T: type, value: T, raw: ?*anyopaque) void {
    checkSupported(T, .ptrcall, "encodeBorrowedPtrcallSlot");
    if (comptime markerInfo(T)) |info| {
        const borrowed = callToEngine(T, info, &value, "encodeBorrowedPtrcallSlot");
        if (comptime engineBorrowedByPointer(info.engine)) {
            const engine_value = copyManagedBuiltin(
                info.engine,
                engineBorrowedValue(info.engine, borrowed),
            );
            ptrcall.encodeDirectPtr(info.engine, engine_value, raw);
        } else {
            ptrcall.encodeDirectPtr(info.engine, borrowed, raw);
        }
        return;
    }
    if (comptime T == builtins.Variant) {
        ptrcall.encodeDirectPtr(T, value.clone(), raw);
        return;
    }
    if (comptime bindings.builtins.traits.isManagedBuiltin(T)) {
        ptrcall.encodeDirectPtr(T, copyManagedBuiltin(T, value), raw);
        return;
    }
    ptrcall.encodeDirectPtr(T, value, raw);
}

/// Copies a managed or packed builtin through its generated copy constructor.
fn copyManagedBuiltin(comptime T: type, value: T) T {
    // Generated copy constructors are named after the Godot class.
    const copy_constructor = "from" ++ T.GodotClassName;
    if (!@hasDecl(T, copy_constructor)) @compileError(
        "managed builtin '" ++ @typeName(T) ++ "' has no generated copy constructor '" ++
            copy_constructor ++ "'",
    );
    return @field(T, copy_constructor)(value);
}

/// Encodes one `MethodResult` into an owning Variant destination.
pub fn encodeMethodResultVariant(comptime T: type, wrapped: anytype, out: *builtins.Variant) void {
    var payload = wrapped.value();
    switch (wrapped.tag()) {
        .take => encodeResultVariant(T, &payload, out),
        .borrow => encodeVariant(T, payload, out),
    }
}

/// Encodes one `MethodResult` into a ptrcall return slot.
pub fn encodeMethodResultPtrcall(comptime T: type, wrapped: anytype, raw: ?*anyopaque) void {
    var payload = wrapped.value();
    switch (wrapped.tag()) {
        .take => encodePtrcallSlot(T, &payload, raw),
        .borrow => encodeBorrowedPtrcallSlot(T, payload, raw),
    }
}

/// True when `T` can be passed to `borrowVariant`: a direct type or converter
/// with a borrowable engine representation and a `.to_engine` hook. A borrowed
/// `RefCounted` view pins no reference, so the caller must keep its own
/// reference alive during the engine call. Owned storage needs `encodeVariant`.
pub fn canBorrowVariant(comptime T: type) bool {
    if (comptime markerInfo(T)) |info| {
        if (comptime !conversion_marker.hasHook(info.marker.toEngine)) return false;
        return canBorrowEngine(info.engine);
    }
    return builtins.Variant.canBorrow(T);
}

fn canBorrowEngine(comptime Engine: type) bool {
    if (comptime !builtins.Variant.canBorrow(Engine)) return false;
    if (comptime reflect.objectTarget(Engine) != null) return true;
    return comptime bindings.builtins.traits.kindOf(Engine) == .plain;
}

/// Writes a borrowed Variant view of `value` into `out`, with `encodeVariant`'s
/// accepted forms. The view is valid only during one synchronous engine call:
/// never deinit or store it. Types `canBorrowVariant` rejects must use
/// `encodeVariant`.
pub fn borrowVariant(comptime T: type, value: anytype, out: *builtins.Variant) void {
    checkSupported(T, .variant, "borrowVariant");
    if (comptime !canBorrowVariant(T)) @compileError(std.fmt.comptimePrint(
        "borrowVariant: type '{s}' has no borrowable Variant view; use encodeVariant",
        .{@typeName(T)},
    ));
    if (comptime markerInfo(T)) |info| {
        const declared: T = exactValue(T, value);
        const borrowed = callToEngine(T, info, &declared, "borrowVariant");
        const engine_value = engineBorrowedValue(info.engine, borrowed);
        out.* = borrowVariantValue(info.engine, engine_value);
        return;
    }
    out.* = borrowVariantValue(T, value);
}

/// The value form of a borrowed engine view, for destinations that copy it.
fn engineBorrowedValue(comptime Engine: type, borrowed: BorrowedForm(Engine)) Engine {
    if (comptime engineBorrowedByPointer(Engine)) return borrowed.*;
    return borrowed;
}

/// True when the borrowed engine form aliases engine storage (`*const Engine`)
/// instead of copying the value.
fn engineBorrowedByPointer(comptime Engine: type) bool {
    return comptime BorrowedForm(Engine) == *const Engine;
}

/// Calls the marker's `.to_engine` hook; a missing hook is a context error.
fn callToEngine(
    comptime T: type,
    comptime info: MarkerInfo,
    value: *const T,
    comptime context: []const u8,
) BorrowedForm(info.engine) {
    if (comptime conversion_marker.hasHook(info.marker.toEngine)) {
        return info.marker.toEngine(value);
    }
    @compileError(missingHookMessage(
        T,
        "to_engine",
        context,
        "a copy destination needs a borrowed engine view",
    ));
}

/// Calls the marker's `.take_to_engine` hook; a missing hook is a context error.
fn callTakeToEngine(
    comptime T: type,
    comptime info: MarkerInfo,
    value: *T,
    comptime context: []const u8,
) info.engine {
    if (comptime conversion_marker.hasHook(info.marker.takeToEngine)) {
        return info.marker.takeToEngine(value);
    }
    @compileError(missingHookMessage(
        T,
        "take_to_engine",
        context,
        "a transfer destination needs an owned engine value",
    ));
}

/// Calls the marker's `.from_engine` hook; a missing hook is a context error.
fn callFromEngine(
    comptime T: type,
    comptime info: MarkerInfo,
    engine_value: info.engine,
    comptime context: []const u8,
) T {
    if (comptime conversion_marker.hasHook(info.marker.fromEngine)) {
        return info.marker.fromEngine(engine_value);
    }
    @compileError(missingHookMessage(
        T,
        "from_engine",
        context,
        "a storing decode needs an owned engine value",
    ));
}

/// Calls the marker's `.from_borrowed` hook; a missing hook is a context error.
fn callFromBorrowed(
    comptime T: type,
    comptime info: MarkerInfo,
    borrowed: BorrowedForm(info.engine),
    comptime context: []const u8,
) T {
    if (comptime conversion_marker.hasHook(info.marker.fromBorrowed)) {
        return info.marker.fromBorrowed(borrowed);
    }
    @compileError(missingHookMessage(
        T,
        "from_borrowed",
        context,
        "a call-scoped decode needs a borrowed engine view",
    ));
}

/// Compile-checks one required marker hook and reports the surface context.
fn requireHook(
    comptime T: type,
    comptime hook_name: []const u8,
    comptime present: bool,
    comptime context: []const u8,
    comptime purpose: []const u8,
) void {
    if (comptime present) return;
    @compileError(missingHookMessage(T, hook_name, context, purpose));
}

fn missingHookMessage(
    comptime T: type,
    comptime hook_name: []const u8,
    comptime context: []const u8,
    comptime purpose: []const u8,
) []const u8 {
    return std.fmt.comptimePrint(
        "{s}: type '{s}' declares no '.{s}' conversion hook; {s}",
        .{ context, @typeName(T), hook_name, purpose },
    );
}

/// Borrowed Variant view of `value`, normalized to `T` for
/// `Variant.initDeclared`; aliases `value` or its engine value, never deinit.
fn borrowVariantValue(comptime T: type, value: anytype) builtins.Variant {
    if (comptime reflect.objectTarget(T) != null) return borrowObjectVariant(T, value);
    const local: T = coerceBorrowValue(T, value);
    return builtins.Variant.borrow(T, &local).get();
}

/// The declared value of an exact-type converter input.
fn exactValue(comptime T: type, value: anytype) T {
    if (comptime @TypeOf(value) != T) @compileError(std.fmt.comptimePrint(
        "encodeVariant/borrowVariant: converter expects the declared type '{s}', found: '{s}'",
        .{ @typeName(T), @typeName(@TypeOf(value)) },
    ));
    return value;
}

/// Borrowed object Variant for a declared object pointer `T`: engine subclass
/// pointers pass, extension instances reduce to their engine base (except
/// extension-declared types, which require that exact instance). A null nullable
/// value becomes `Variant.nil`.
fn borrowObjectVariant(comptime T: type, value: anytype) builtins.Variant {
    const ValueT = @TypeOf(value);
    const target = comptime reflect.objectTarget(T) orelse unreachable;
    if (comptime ValueT == T) return builtins.Variant.borrow(T, value).get();
    if (comptime ValueT == @TypeOf(null)) {
        if (comptime !target.optional) @compileError(
            "borrowVariant: " ++ @typeName(T) ++ " is not optional; pass an object pointer instead of null",
        );
        return .nil;
    }

    const value_target = comptime reflect.objectTarget(ValueT) orelse @compileError(
        std.fmt.comptimePrint(
            "borrowVariant expects an object pointer for {s}, found: {s}",
            .{ @typeName(T), @typeName(ValueT) },
        ),
    );
    const ValueClass = value_target.class;
    const Class = target.class;

    if (comptime target.kind == .extension) {
        if (comptime ValueClass != Class) @compileError(std.fmt.comptimePrint(
            "borrowVariant: extension class '{s}' requires that exact instance; found: {s}",
            .{ @typeName(Class), @typeName(ValueT) },
        ));
    } else {
        const EngineBase = comptime reflect.EngineBaseType(ValueClass);
        if (comptime !reflect.inheritsFrom(EngineBase, Class)) @compileError(std.fmt.comptimePrint(
            "borrowVariant expects '{s}', but '{s}' resolves to engine base '{s}', which does not extend it",
            .{ @typeName(Class), @typeName(ValueT), @typeName(EngineBase) },
        ));
    }

    const raw = reflect.nonNullObjectPointer(ValueClass, value_target, value) orelse
        return builtins.Variant.nil;

    // The declared extension type keeps its exact instance; `Variant.borrow`
    // reduces it to the engine base. Engine-declared types reduce here.
    const object: *Class = if (comptime target.kind == .extension or value_target.kind == .engine)
        @ptrCast(raw)
    else
        @ptrCast(reflect.engineBasePointer(ValueClass, raw));
    const declared: T = object;
    return builtins.Variant.borrow(T, declared).get();
}

/// Normalizes `value` to `T` under the declared-type rules of
/// `Variant.initDeclared`, without creating an owning Variant.
fn coerceBorrowValue(comptime T: type, value: anytype) T {
    const ValueT = @TypeOf(value);
    if (comptime ValueT == T) return value;
    if (comptime ValueT == comptime_int) return @as(T, value);
    if (comptime ValueT == comptime_float) return @as(T, value);
    if (comptime ValueT == @TypeOf(.enum_literal) and @typeInfo(T) == .@"enum") {
        return @as(T, value);
    }
    @compileError(std.fmt.comptimePrint(
        "borrowVariant expects {s}, found: {s}",
        .{ @typeName(T), @typeName(ValueT) },
    ));
}

const MarkerInfo = struct {
    marker: type,
    engine: type,
};

fn MarkerInfoCache(comptime T: type) type {
    return struct {
        const value = computeMarkerInfo(T);
    };
}

fn markerInfo(comptime T: type) ?MarkerInfo {
    return MarkerInfoCache(T).value;
}

fn computeMarkerInfo(comptime T: type) ?MarkerInfo {
    // Directly supported types are converted as themselves, so their
    // declarations are never scanned. This also avoids forcing unrelated
    // declaration values (for example generated generic helpers that raise
    // conditional compile errors on some instantiations).
    const direct = comptime directSupport(T);
    if (comptime direct.variant or direct.ptrcall) return null;

    const Marker = comptime conversion_marker.find(T) orelse return null;
    validateMarker(T, Marker);
    return .{
        .marker = Marker,
        .engine = comptime conversion_marker.MarkerEngine(Marker),
    };
}

fn directSupport(comptime T: type) Support {
    if (comptime T == void) return .{ .variant = false, .ptrcall = false };

    const variant = comptime T == builtins.Variant or builtins.Variant.typeFor(T) != null;
    const has_ptrcall = comptime variant or reflect.pointerChild(T) != null;
    return .{ .variant = variant, .ptrcall = has_ptrcall };
}

fn validateMarker(comptime T: type, comptime Marker: type) void {
    const Engine = comptime conversion_marker.MarkerEngine(Marker);

    const engine_support = directSupport(Engine);
    if (comptime !engine_support.variant and !engine_support.ptrcall) @compileError(
        std.fmt.comptimePrint(
            "Type '{s}' has an invalid Conversion marker '{s}': '.engine' must have a Variant or " ++
                "ptrcall representation; found '{s}'.",
            .{ @typeName(T), @typeName(Marker), @typeName(Engine) },
        ),
    );
    if (comptime Engine == builtins.Variant) @compileError(std.fmt.comptimePrint(
        "Type '{s}' has an invalid Conversion marker '{s}': '.engine' cannot be Variant itself; " ++
            "Variant has transparent storage, so choose a concrete representation type.",
        .{ @typeName(T), @typeName(Marker) },
    ));

    const Borrowed = comptime BorrowedForm(Engine);
    if (comptime conversion_marker.hasHook(Marker.toEngine)) {
        validateConverterFn(T, Marker, "to_engine", @TypeOf(Marker.toEngine), *const T, Borrowed);
    }
    if (comptime conversion_marker.hasHook(Marker.takeToEngine)) {
        validateConverterFn(T, Marker, "take_to_engine", @TypeOf(Marker.takeToEngine), *T, Engine);
    }
    if (comptime conversion_marker.hasHook(Marker.fromEngine)) {
        validateConverterFn(T, Marker, "from_engine", @TypeOf(Marker.fromEngine), Engine, T);
    }
    if (comptime conversion_marker.hasHook(Marker.fromBorrowed)) {
        validateConverterFn(T, Marker, "from_borrowed", @TypeOf(Marker.fromBorrowed), Borrowed, T);
    }
    if (comptime conversion_marker.hasHook(Marker.cleanup)) {
        validateConverterFn(T, Marker, "cleanup", @TypeOf(Marker.cleanup), *T, void);
    }
}

fn validateConverterFn(
    comptime T: type,
    comptime Marker: type,
    comptime field_name: []const u8,
    comptime Fn: type,
    comptime Param: type,
    comptime Return: type,
) void {
    const info = switch (@typeInfo(Fn)) {
        .@"fn" => |fn_info| fn_info,
        else => @compileError(converterMessage(T, Marker, field_name, Param, Return, Fn)),
    };
    if (info.is_generic or info.attrs.varargs or info.param_types.len != 1) {
        @compileError(converterMessage(T, Marker, field_name, Param, Return, Fn));
    }
    if (info.param_types[0] != Param) {
        @compileError(converterMessage(T, Marker, field_name, Param, Return, Fn));
    }
    if ((info.return_type orelse void) != Return) {
        @compileError(converterMessage(T, Marker, field_name, Param, Return, Fn));
    }
}

fn pathName(comptime path: Path) []const u8 {
    return switch (path) {
        .variant => "variant",
        .ptrcall => "ptrcall",
    };
}

fn noConversionMessage(
    comptime T: type,
    comptime path: Path,
    comptime context: []const u8,
) []const u8 {
    return std.fmt.comptimePrint(
        "{s}: type '{s}' has no {s} conversion; add a Conversion marker with .engine = <supported type>",
        .{ context, @typeName(T), pathName(path) },
    );
}

fn converterMessage(
    comptime T: type,
    comptime Marker: type,
    comptime field_name: []const u8,
    comptime Param: type,
    comptime Return: type,
    comptime Fn: type,
) []const u8 {
    return std.fmt.comptimePrint(
        "Type '{s}' has an invalid Conversion marker '{s}': '.{s}' must be a non-generic, " ++
            "non-varargs function taking one '{s}' and returning '{s}'; found '{s}'.",
        .{
            @typeName(T),
            @typeName(Marker),
            field_name,
            @typeName(Param),
            @typeName(Return),
            @typeName(Fn),
        },
    );
}

const std = @import("std");

const bindings = @import("bindings");
const interface = bindings.interface;

const ptrcall = @import("ptrcall.zig");
const builtins = @import("builtins/builtins.zig");
const conversion_marker = @import("annotations/conversion.zig");
const reflect = @import("reflect/reflect.zig");
