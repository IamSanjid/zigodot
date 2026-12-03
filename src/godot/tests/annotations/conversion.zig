//! `Conversion` type-attached marker identity and discovery.
//!
//! Discovery scans a type's declarations for a `Conversion` marker, so the
//! declaration name is free. `annotations/conversion.zig`'s `find`/
//! `MarkerEngine` are internal to the annotation module; the internal
//! `conversion.engineType`/`variantType` helpers exercise both, so
//! identity is pinned here.

const Duration = struct {
    millis: i32,

    /// Any declaration name is a valid marker attachment.
    pub const Wire = godot.annotations.Conversion(.{
        .engine = i32,
        .to_engine = toEngine,
        .take_to_engine = takeToEngine,
        .from_engine = fromEngine,
    });

    fn toEngine(self: *const Duration) i32 {
        return self.millis;
    }

    fn takeToEngine(self: *Duration) i32 {
        return self.millis;
    }

    fn fromEngine(millis: i32) Duration {
        return .{ .millis = millis };
    }
};

/// Only the required `.engine` member: every hook is omitted and holds null.
const EngineOnly = struct {
    pub const Wire = godot.annotations.Conversion(.{ .engine = i32 });
};

/// Same payload declarations as a `Conversion` marker, but no marker kind.
const FakeMarker = struct {
    pub const Engine = i32;

    fn toEngine(_: *const DecoyValue) i32 {
        return 0;
    }

    fn takeToEngine(_: *DecoyValue) i32 {
        return 0;
    }

    fn fromEngine(value: i32) DecoyValue {
        return .{ .millis = value };
    }
};

const DecoyValue = struct {
    millis: i32,
};

/// A lookalike declaration is ignored; the real marker with another name wins.
const Mixed = struct {
    millis: i32,

    pub const Decoy = FakeMarker;
    pub const MapToInt = godot.annotations.Conversion(.{
        .engine = i32,
        .to_engine = toEngine,
        .take_to_engine = takeToEngine,
        .from_engine = fromEngine,
    });

    fn toEngine(self: *const Mixed) i32 {
        return self.millis;
    }

    fn takeToEngine(self: *Mixed) i32 {
        return self.millis;
    }

    fn fromEngine(millis: i32) Mixed {
        return .{ .millis = millis };
    }
};

/// Only a lookalike: not a conversion type.
const LookalikeOnly = struct {
    pub const Decoy = FakeMarker;
};

fn checkConversionMarker() void {
    const Marker = Duration.Wire;
    if (comptime godot.annotations.marker.kindOf(Marker) != .conversion)
        @compileError("Conversion markers must declare marker.Kind.conversion");
    if (comptime !godot.annotations.marker.is(Marker, .conversion))
        @compileError("Conversion markers must identify as the conversion family");
    if (comptime godot.annotations.marker.is(Marker, .override))
        @compileError("Conversion markers must not identify as another family");
    if (@TypeOf(Marker.marker) != godot.annotations.marker.Kind)
        @compileError("Conversion markers must expose marker.Kind");
    if (!@hasDecl(Marker, "Engine") or !@hasDecl(Marker, "toEngine") or
        !@hasDecl(Marker, "takeToEngine") or !@hasDecl(Marker, "fromEngine") or
        !@hasDecl(Marker, "fromBorrowed") or !@hasDecl(Marker, "cleanup"))
        @compileError("Conversion markers must expose Engine and the five hook members");

    // The hooks the fixture declared are present; the omitted ones are null.
    if (!@hasDecl(Marker, "toEngine") or @TypeOf(Marker.toEngine) != fn (*const Duration) i32)
        @compileError("Conversion markers must keep the declared hook shape");
    if (@TypeOf(Marker.fromBorrowed) != @TypeOf(null) or @TypeOf(Marker.cleanup) != @TypeOf(null))
        @compileError("Omitted Conversion hooks must hold null");

    // A marker with only `.engine` is valid: all hooks are null.
    const EngineOnlyMarker = EngineOnly.Wire;
    if (comptime godot.annotations.marker.kindOf(EngineOnlyMarker) != .conversion)
        @compileError("an engine-only Conversion marker must keep the marker identity");
    if (@TypeOf(EngineOnlyMarker.toEngine) != @TypeOf(null) or
        @TypeOf(EngineOnlyMarker.takeToEngine) != @TypeOf(null) or
        @TypeOf(EngineOnlyMarker.fromEngine) != @TypeOf(null) or
        @TypeOf(EngineOnlyMarker.fromBorrowed) != @TypeOf(null) or
        @TypeOf(EngineOnlyMarker.cleanup) != @TypeOf(null))
        @compileError("omitted Conversion hooks must hold null");

    // Reconstruction from the declared members, nulls included, keeps identity.
    const rebuilt = godot.annotations.Conversion(.{
        .engine = Marker.Engine,
        .to_engine = Marker.toEngine,
        .take_to_engine = Marker.takeToEngine,
        .from_engine = Marker.fromEngine,
        .from_borrowed = Marker.fromBorrowed,
        .cleanup = Marker.cleanup,
    });
    if (rebuilt != Marker) @compileError("Conversion marker identity must survive reconstruction");
    if (comptime godot.annotations.Conversion(.{ .engine = i32 }) != EngineOnlyMarker)
        @compileError("an engine-only marker must re-derive from its engine");

    // Discovery: engineType goes through annotations.conversion.find and
    // MarkerEngine for the attached marker, whatever it is named.
    if (comptime conversion.engineType(Duration) != i32)
        @compileError("conversion discovery must find the Conversion marker");
    if (comptime conversion.variantType(Duration) != .int)
        @compileError("conversion discovery must use the marker's engine type");
    if (comptime conversion.engineType(Mixed) != i32)
        @compileError("a lookalike declaration must not hide the real marker");
    if (comptime conversion.support(LookalikeOnly).variant)
        @compileError("a markerless lookalike must not be treated as a conversion");
    if (godot.annotations.marker.kindOf(FakeMarker) != null)
        @compileError("a Conversion lookalike must not declare an annotation marker");
}

comptime {
    checkConversionMarker();
}

test "Conversion marker identity survives discovery" {
    comptime checkConversionMarker();
    var variant: godot.builtins.Variant = undefined;
    conversion.encodeVariant(Duration, Duration{ .millis = 13 }, &variant);
    const decoded = conversion.decodeOwnedVariant(Duration, &variant) orelse
        @panic("conversion test: decoded Duration is null");
    try std.testing.expectEqual(@as(i32, 13), decoded.millis);
}

const std = @import("std");

const godot = @import("../../godot.zig");
const conversion = @import("../../conversion.zig");
