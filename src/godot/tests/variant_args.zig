//! Contract checks and compile-only coverage for `variant_args.zig`.
//!
//! The compile-only analysis instantiates the borrow, encode, and `VarArgs`
//! routes of the vararg surface; the runtime tests limit themselves to shapes
//! that never call into the engine. Managed builtins are copied when passed by
//! value and borrowed only through pointers or optionals.

/// Converter used to analyze optional and pointer converter routes; its engine
/// type is `i32`, so both directions are plain-integer conversions.
const Duration = struct {
    millis: i32,

    pub const GodotConversion = Conversion(.{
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

fn analyzeToVariantBorrowed(comptime T: type) void {
    _ = variant_args.toVariantBorrowed(@as(T, undefined));
}

fn analyzeNilToVariantBorrowed() void {
    _ = variant_args.toVariantBorrowed(null);
}

/// Compile-only coverage of the borrowable scalar, object-pointer, and
/// converter routes.
fn analyzeToVariantBorrowedRoutes() void {
    analyzeToVariantBorrowed(i32);
    analyzeToVariantBorrowed(Variant);
    analyzeToVariantBorrowed(*Variant);
    analyzeToVariantBorrowed(?Variant);
    analyzeToVariantBorrowed(?*Variant);
    analyzeToVariantBorrowed(**Variant);
    analyzeToVariantBorrowed(*Node);
    analyzeToVariantBorrowed(?*Node);
    analyzeToVariantBorrowed(?Duration);
    analyzeToVariantBorrowed(?*Duration);
    analyzeToVariantBorrowed(?String);
    analyzeToVariantBorrowed(*String);
    analyzeToVariantBorrowed(?*String);
    analyzeToVariantBorrowed(?StringName);
    analyzeToVariantBorrowed(*StringName);
    analyzeToVariantBorrowed(?*StringName);
    analyzeNilToVariantBorrowed();
}

fn analyzeEncodeVarArg(comptime T: type) void {
    _ = variant_args.encodeVarArg(@as(T, undefined));
}

fn analyzeLiteralEncodeVarArg() void {
    _ = variant_args.encodeVarArg(7);
    _ = variant_args.encodeVarArg(null);
}

/// Compile-only coverage of the vararg scalar, pointer, optional, builtin, and
/// vector routes.
fn analyzeEncodeVarArgRoutes() void {
    analyzeEncodeVarArg(i32);
    analyzeEncodeVarArg(?i32);
    analyzeEncodeVarArg(*i32);
    analyzeEncodeVarArg(*Node);
    analyzeEncodeVarArg(?*Node);
    analyzeEncodeVarArg(?*Duration);
    analyzeEncodeVarArg(Variant);
    analyzeEncodeVarArg(*Variant);
    analyzeEncodeVarArg(?Variant);
    analyzeEncodeVarArg(?*Variant);
    analyzeEncodeVarArg(**Variant);
    analyzeEncodeVarArg(String);
    analyzeEncodeVarArg(?String);
    analyzeEncodeVarArg(*String);
    analyzeEncodeVarArg(StringName);
    analyzeEncodeVarArg(NodePath);
    analyzeEncodeVarArg(PackedByteArray);
    analyzeEncodeVarArg(*PackedByteArray);
    analyzeEncodeVarArg(?PackedByteArray);
    analyzeEncodeVarArg(?*PackedByteArray);
    analyzeEncodeVarArg(Vector2);
    analyzeEncodeVarArg(*Vector2);
    analyzeEncodeVarArg(@Vector(2, f32));
    analyzeEncodeVarArg(@Vector(3, f32));
    analyzeEncodeVarArg(@Vector(4, f32));
    analyzeEncodeVarArg(@Vector(2, i32));
    analyzeEncodeVarArg(*@Vector(2, f32));
    analyzeEncodeVarArg(?@Vector(2, f32));
    analyzeEncodeVarArg(?*@Vector(2, f32));
    analyzeLiteralEncodeVarArg();
}

fn analyzeVarArgsScalars() void {
    var args = variant_args.varArgs(.{ @as(i32, undefined), @as(i64, undefined), 7 });
    _ = args.get();
    args.deinit();
}

fn analyzeVarArgsOptionals() void {
    var args = variant_args.varArgs(.{ @as(?i32, undefined), @as(?String, undefined), null });
    _ = args.get();
    args.deinit();
}

fn analyzeVarArgsPointers() void {
    var args = variant_args.varArgs(.{
        @as(*i32, undefined),
        @as(*Variant, undefined),
        @as(?*Variant, undefined),
        @as(*Node, undefined),
        @as(?*Node, undefined),
        @as(?*Duration, undefined),
        @as(*String, undefined),
        @as(?*String, undefined),
    });
    _ = args.get();
    args.deinit();
}

fn analyzeVarArgsManagedValues() void {
    var args = variant_args.varArgs(.{
        @as(String, undefined),
        @as(StringName, undefined),
        @as(NodePath, undefined),
    });
    _ = args.get();
    args.deinit();
}

fn analyzeVarArgsBuiltins() void {
    var args = variant_args.varArgs(.{
        @as(PackedByteArray, undefined),
        @as(*PackedByteArray, undefined),
        @as(?PackedByteArray, undefined),
        @as(?*PackedByteArray, undefined),
        @as(Vector2, undefined),
        @as(*Vector2, undefined),
    });
    _ = args.get();
    args.deinit();
}

fn analyzeVarArgsVectors() void {
    var args = variant_args.varArgs(.{
        @as(@Vector(2, f32), undefined),
        @as(@Vector(3, f32), undefined),
        @as(@Vector(4, f32), undefined),
        @as(@Vector(2, i32), undefined),
        @as(*@Vector(2, f32), undefined),
        @as(?@Vector(2, f32), undefined),
        @as(?*@Vector(2, f32), undefined),
    });
    _ = args.get();
    args.deinit();
}

fn analyzeVarArgsArray() void {
    var args = variant_args.varArgs([_]i32{ 0, 0 });
    _ = args.get();
    args.deinit();
}

fn analyzeCoverage() void {
    analyzeToVariantBorrowedRoutes();
    analyzeEncodeVarArgRoutes();
    analyzeVarArgsScalars();
    analyzeVarArgsOptionals();
    analyzeVarArgsPointers();
    analyzeVarArgsManagedValues();
    analyzeVarArgsBuiltins();
    analyzeVarArgsVectors();
    analyzeVarArgsArray();
}

comptime {
    _ = &analyzeCoverage;
}

test "isBorrowableAsVariant classifies borrowed and owned shapes" {
    @setEvalBranchQuota(1_000_000);
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(@TypeOf(null)));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(i32));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(comptime_int));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(comptime_float));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(?i32));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(Variant));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(*Variant));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(?*Variant));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(**Variant));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(*Node));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(?*Node));
    try std.testing.expect(comptime !variant_args.isBorrowableAsVariant(**Node));
    try std.testing.expect(comptime !variant_args.isBorrowableAsVariant(*?*Node));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(Duration));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(?Duration));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(*Duration));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(?*Duration));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(?String));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(*String));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(?*String));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(*StringName));
    try std.testing.expect(comptime variant_args.isBorrowableAsVariant(?*StringName));
    try std.testing.expect(comptime !variant_args.isBorrowableAsVariant(**String));
    try std.testing.expect(comptime !variant_args.isBorrowableAsVariant(*?*String));
    try std.testing.expect(comptime !variant_args.isBorrowableAsVariant(??*StringName));
    try std.testing.expect(comptime !variant_args.isBorrowableAsVariant(String));
    try std.testing.expect(comptime !variant_args.isBorrowableAsVariant(StringName));
    try std.testing.expect(comptime !variant_args.isBorrowableAsVariant(NodePath));
    try std.testing.expect(comptime !variant_args.isBorrowableAsVariant(@Vector(2, f32)));
    try std.testing.expect(comptime !variant_args.isBorrowableAsVariant(*PackedByteArray));
    try std.testing.expect(comptime !variant_args.isBorrowableAsVariant(?*PackedByteArray));
    try std.testing.expect(comptime !variant_args.isBorrowableAsVariant([2]i32));
}

test "toVariantBorrowed copies scalar values without an engine" {
    const int_value = variant_args.toVariantBorrowed(@as(i32, 7));
    try std.testing.expectEqual(interface.VariantType.int, int_value.tag);
    try std.testing.expectEqual(@as(?i32, 7), int_value.as(i32));

    const literal_value = variant_args.toVariantBorrowed(9);
    try std.testing.expectEqual(interface.VariantType.int, literal_value.tag);
    try std.testing.expectEqual(@as(?i64, 9), literal_value.as(i64));

    const nil_value = variant_args.toVariantBorrowed(null);
    try std.testing.expectEqual(interface.VariantType.nil, nil_value.tag);

    const absent = variant_args.toVariantBorrowed(@as(?i32, null));
    try std.testing.expectEqual(interface.VariantType.nil, absent.tag);

    const present = variant_args.toVariantBorrowed(@as(?i32, 5));
    try std.testing.expectEqual(interface.VariantType.int, present.tag);
    try std.testing.expectEqual(@as(?i32, 5), present.as(i32));

    var source: i32 = 9;
    const borrowed = variant_args.toVariantBorrowed(&source);
    try std.testing.expectEqual(interface.VariantType.int, borrowed.tag);
    try std.testing.expectEqual(@as(?i32, 9), borrowed.as(i32));

    source = 12;
    try std.testing.expectEqual(@as(i32, 12), source);
    try std.testing.expectEqual(@as(?i32, 9), borrowed.as(i32));
}

test "toVariantBorrowed copies Variant shapes without an engine" {
    var source = Variant.initDeclared(i32, 5);
    const by_value = variant_args.toVariantBorrowed(source);
    try std.testing.expectEqual(interface.VariantType.int, by_value.tag);
    try std.testing.expectEqual(@as(?i32, 5), by_value.as(i32));

    const by_pointer = variant_args.toVariantBorrowed(&source);
    try std.testing.expectEqual(@as(?i32, 5), by_pointer.as(i32));

    const by_optional = variant_args.toVariantBorrowed(@as(?*Variant, &source));
    try std.testing.expectEqual(@as(?i32, 5), by_optional.as(i32));

    try std.testing.expectEqual(@as(?i32, 5), source.as(i32));
}

test "toVariantBorrowed borrows plain builtins without an engine" {
    const borrowed = variant_args.toVariantBorrowed(Vector2{ .x = 1, .y = 2 });
    try std.testing.expectEqual(interface.VariantType.vector2, borrowed.tag);
}

test "encodeVarArg copies Variant values without releasing them" {
    var source = Variant.initDeclared(i32, 7);

    const by_value = variant_args.encodeVarArg(source);
    try std.testing.expectEqual(@as(?i32, 7), by_value.as(i32));

    const by_pointer = variant_args.encodeVarArg(&source);
    try std.testing.expectEqual(@as(?i32, 7), by_pointer.as(i32));

    const by_optional = variant_args.encodeVarArg(@as(?*Variant, &source));
    try std.testing.expectEqual(@as(?i32, 7), by_optional.as(i32));

    try std.testing.expectEqual(@as(?i32, 7), source.as(i32));
}

test "varArgs encodes scalar arguments without an engine" {
    var args = variant_args.varArgs(.{ @as(i32, 7), @as(i64, 9), 11 });
    const values = args.get();

    try std.testing.expectEqual(interface.VariantType.int, values[0].tag);
    try std.testing.expectEqual(@as(?i32, 7), values[0].as(i32));
    try std.testing.expectEqual(@as(?i64, 9), values[1].as(i64));
    try std.testing.expectEqual(@as(?i64, 11), values[2].as(i64));

    args.deinit();
}

test "varArgs encodes null and optional arguments without an engine" {
    var args = variant_args.varArgs(.{ @as(?i32, null), @as(?i32, 6), null });
    const values = args.get();

    try std.testing.expectEqual(interface.VariantType.nil, values[0].tag);
    try std.testing.expectEqual(interface.VariantType.int, values[1].tag);
    try std.testing.expectEqual(@as(?i32, 6), values[1].as(i32));
    try std.testing.expectEqual(interface.VariantType.nil, values[2].tag);

    args.deinit();
}

test "varArgs borrows scalar pointers without an engine" {
    var scalar: i32 = 4;
    var args = variant_args.varArgs(.{ &scalar, @as(*const i32, &scalar) });
    const values = args.get();

    try std.testing.expectEqual(interface.VariantType.int, values[0].tag);
    try std.testing.expectEqual(@as(?i32, 4), values[0].as(i32));
    try std.testing.expectEqual(interface.VariantType.int, values[1].tag);
    try std.testing.expectEqual(@as(?i32, 4), values[1].as(i32));

    scalar = 10;
    try std.testing.expectEqual(@as(?i32, 4), values[0].as(i32));
    args.deinit();
}

test "varArgs copies Variant pointers without releasing them" {
    var source = Variant.initDeclared(i32, 5);
    var args = variant_args.varArgs(.{ &source, @as(?*Variant, &source) });
    const values = args.get();

    try std.testing.expectEqual(interface.VariantType.int, values[0].tag);
    try std.testing.expectEqual(@as(?i32, 5), values[0].as(i32));
    try std.testing.expectEqual(@as(?i32, 5), values[1].as(i32));

    args.deinit();
    try std.testing.expectEqual(@as(?i32, 5), source.as(i32));
}

test "varArgs accepts a fixed array as the argument list" {
    var args = variant_args.varArgs([_]i32{ 4, 5 });
    const values = args.get();

    try std.testing.expectEqual(@as(?i32, 4), values[0].as(i32));
    try std.testing.expectEqual(@as(?i32, 5), values[1].as(i32));

    args.deinit();
}

test "get returns a pointer to the borrowed Variant array" {
    var args = variant_args.varArgs(.{ @as(i32, 1), @as(i32, 2) });
    const values = args.get();

    try std.testing.expect(@TypeOf(values) == *const [2]Variant);
    try std.testing.expect(@intFromPtr(values) == @intFromPtr(&args.vargs));
    try std.testing.expectEqual(@as(?i32, 2), values[1].as(i32));
}

test "deinit leaves borrowed scalar and null entries unchanged" {
    var args = variant_args.varArgs(.{ @as(i32, 5), @as(?i32, null), @as(i64, 8) });
    const borrowed = args.get();
    try std.testing.expectEqual(interface.VariantType.int, borrowed[0].tag);
    try std.testing.expectEqual(interface.VariantType.nil, borrowed[1].tag);

    args.deinit();

    const values = args.get();
    try std.testing.expectEqual(interface.VariantType.int, values[0].tag);
    try std.testing.expectEqual(@as(?i32, 5), values[0].as(i32));
    try std.testing.expectEqual(interface.VariantType.nil, values[1].tag);
    try std.testing.expectEqual(interface.VariantType.int, values[2].tag);
    try std.testing.expectEqual(@as(?i64, 8), values[2].as(i64));
}

const std = @import("std");

const godot = @import("../godot.zig");
const Conversion = godot.annotations.Conversion;
const builtins = godot.builtins;
const classes = godot.classes;
const interface = godot.bindings.interface;
const Node = classes.core.Node;
const PackedByteArray = builtins.PackedByteArray;
const String = builtins.String;
const StringName = builtins.StringName;
const NodePath = builtins.NodePath;
const Vector2 = builtins.Vector2;
const Variant = builtins.Variant;
const variant_args = @import("../variant_args.zig");
