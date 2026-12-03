//! `Conversion` type-attached marker. See docs/conversion.md for the contract.

/// Declares the conversion of value type `T` to `spec.engine` and back.
///
/// Attach the marker to `T` under any declaration name, for example
/// `pub const GodotConversion = Conversion(.{ ... });`.
///
/// `spec` is an anonymous struct literal; `.engine` is required and every hook is
/// optional, holding `null` when omitted:
/// - `.engine`: a type with direct conversion support;
/// - `.to_engine`: `fn (*const T) BorrowedForm(Engine)`, the borrowed read view;
/// - `.take_to_engine`: `fn (*T) Engine`, the consumed transferred value;
/// - `.from_engine`: `fn (Engine) T`, the decode of an owned engine value;
/// - `.from_borrowed`: `fn (BorrowedForm(Engine)) T`, the call-scoped view decode;
/// - `.cleanup`: `fn (*T) void`, the release hook for adopted engine storage.
///
/// `conversion.zig` validates the present hooks and engine support. See
/// docs/conversion.md#the-conversion-marker.
pub fn Conversion(comptime spec: anytype) type {
    const Spec = @TypeOf(spec);
    const spec_info = switch (@typeInfo(Spec)) {
        .@"struct" => |info| info,
        else => @compileError(std.fmt.comptimePrint(
            "Conversion spec must be a struct literal with a required .engine field and " ++
                "optional .to_engine, .take_to_engine, .from_engine, .from_borrowed, and " ++
                ".cleanup hooks; found '{s}'. Use godot.annotations.Conversion(.{{ ... }}).",
            .{@typeName(Spec)},
        )),
    };

    comptime {
        if (!@hasField(Spec, "engine")) @compileError(
            "Conversion spec is missing the required '.engine' field; add " ++
                "'.engine = <supported type>'.",
        );
        for (spec_info.field_names) |name| {
            if (!spec_fields.has(name)) @compileError(std.fmt.comptimePrint(
                "Conversion spec has unknown field '{s}'; expected .engine, .to_engine, " ++
                    ".take_to_engine, .from_engine, .from_borrowed, or .cleanup.",
                .{name},
            ));
        }
    }

    // The marker returns locals, not `spec` fields directly: a struct that
    // captures the generic parameter does not re-derive equal at another call
    // site, so marker discovery's reconstructed-type comparison would fail.
    const engine_value = spec.engine;
    const to_engine_value = if (@hasField(Spec, "to_engine")) spec.to_engine else null;
    const take_to_engine_value = if (@hasField(Spec, "take_to_engine"))
        spec.take_to_engine
    else
        null;
    const from_engine_value = if (@hasField(Spec, "from_engine")) spec.from_engine else null;
    const from_borrowed_value = if (@hasField(Spec, "from_borrowed")) spec.from_borrowed else null;
    const cleanup_value = if (@hasField(Spec, "cleanup")) spec.cleanup else null;

    inline for (spec_info.field_names, spec_info.field_types) |name, V| {
        if (comptime std.mem.eql(u8, name, "engine")) {
            if (comptime V != type) @compileError(std.fmt.comptimePrint(
                "Conversion spec field '.engine' must be a type; found '{s}'.",
                .{@typeName(V)},
            ));
        } else if (comptime V != @TypeOf(null)) {
            if (comptime @typeInfo(V) != .@"fn") @compileError(
                std.fmt.comptimePrint(
                    "Conversion spec field '.{s}' must be a function or null; found '{s}'.",
                    .{ name, @typeName(V) },
                ),
            );
        }
    }

    return struct {
        pub const Engine = engine_value;
        pub const toEngine = to_engine_value;
        pub const takeToEngine = take_to_engine_value;
        pub const fromEngine = from_engine_value;
        pub const fromBorrowed = from_borrowed_value;
        pub const cleanup = cleanup_value;
        /// Annotation marker identity; see annotations/marker.zig.
        pub const marker = marker_kind.Kind.conversion;
    };
}

/// The borrowed engine form of `Engine`: `*const Engine` for managed and packed
/// builtins, `Engine` by value otherwise.
pub fn BorrowedForm(comptime Engine: type) type {
    return if (bindings.builtins.traits.isManagedBuiltin(Engine)) *const Engine else Engine;
}

/// True when a marker hook declaration holds a function; an omitted hook holds
/// `null`.
pub fn hasHook(comptime hook: anytype) bool {
    return @TypeOf(hook) != @TypeOf(null);
}

/// Returns the engine type of a `Conversion` marker type. Validates the
/// marker shape only; the owner-dependent hook signatures are checked by
/// `conversion.zig`.
pub fn MarkerEngine(comptime Marker: type) type {
    if (comptime !reflect.canHoldDecls(Marker)) @compileError(std.fmt.comptimePrint(
        "Conversion marker '{s}' is not a marker type; use " ++
            "godot.annotations.Conversion(.{{ .engine = <supported type> }}).",
        .{@typeName(Marker)},
    ));
    if (!@hasDecl(Marker, "Engine")) @compileError(std.fmt.comptimePrint(
        "Conversion marker '{s}' is missing '.Engine'.",
        .{@typeName(Marker)},
    ));

    const Engine = Marker.Engine;
    if (comptime @TypeOf(Engine) != type) @compileError(std.fmt.comptimePrint(
        "Conversion marker '{s}' field '.Engine' must be a type; found '{s}'.",
        .{ @typeName(Marker), @typeName(@TypeOf(Engine)) },
    ));
    return Engine;
}

/// Returns `T`'s `Conversion` marker, or null when `T` declares none. The
/// declaration name is free: discovery scans `T`'s declarations for a type with
/// the conversion marker identity. More than one is a compile error.
pub fn find(comptime T: type) ?type {
    return ConversionCache(T).value;
}

fn ConversionCache(comptime T: type) type {
    return struct {
        const value = findImpl(T);
    };
}

fn findImpl(comptime T: type) ?type {
    if (comptime !reflect.canHoldDecls(T)) return null;

    comptime {
        var found: ?type = null;
        for (std.meta.declarations(T)) |decl_name| {
            const Decl = @field(T, decl_name);
            if (!isConversionMarker(Decl)) continue;
            if (found != null) @compileError(std.fmt.comptimePrint(
                "Type '{s}' declares more than one Conversion marker; keep a single declaration.",
                .{@typeName(T)},
            ));
            found = Decl;
        }
        return found;
    }
}

/// True when `Decl` is a type produced by `Conversion`.
fn isConversionMarker(comptime Decl: anytype) bool {
    if (@TypeOf(Decl) != type) return false;
    if (!marker_kind.is(Decl, .conversion)) return false;
    if (@typeInfo(Decl) != .@"struct") return false;
    if (!hasMarkerDecls(Decl)) return false;
    if (@TypeOf(Decl.Engine) != type) return false;
    return Decl == Conversion(.{
        .engine = Decl.Engine,
        .to_engine = Decl.toEngine,
        .take_to_engine = Decl.takeToEngine,
        .from_engine = Decl.fromEngine,
        .from_borrowed = Decl.fromBorrowed,
        .cleanup = Decl.cleanup,
    });
}

/// True when `Decl` declares the six marker members with the expected shapes.
fn hasMarkerDecls(comptime Decl: type) bool {
    if (!@hasDecl(Decl, "Engine") or !@hasDecl(Decl, "toEngine") or
        !@hasDecl(Decl, "takeToEngine") or !@hasDecl(Decl, "fromEngine") or
        !@hasDecl(Decl, "fromBorrowed") or !@hasDecl(Decl, "cleanup")) return false;
    if (!isHookDecl(Decl.toEngine) or !isHookDecl(Decl.takeToEngine) or
        !isHookDecl(Decl.fromEngine) or !isHookDecl(Decl.fromBorrowed) or
        !isHookDecl(Decl.cleanup)) return false;
    return true;
}

fn isHookDecl(comptime value: anytype) bool {
    if (!hasHook(value)) return true;
    return @typeInfo(@TypeOf(value)) == .@"fn";
}

const spec_fields = std.StaticStringMap(void).initComptime(.{
    .{ "engine", {} },
    .{ "to_engine", {} },
    .{ "take_to_engine", {} },
    .{ "from_engine", {} },
    .{ "from_borrowed", {} },
    .{ "cleanup", {} },
});

const std = @import("std");

const bindings = @import("bindings");

const reflect = @import("../reflect/reflect.zig");
const marker_kind = @import("marker.zig");
