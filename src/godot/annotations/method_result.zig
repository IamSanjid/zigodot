//! `MethodResult(T)` wrapper and the shared method/callable result policy: which
//! return shapes a result surface accepts and how the implementation returns
//! them. See docs/classdb.md#result-ownership.

/// Explicit ownership for one method result; see docs/classdb.md#result-ownership.
pub fn MethodResult(comptime T: type) type {
    if (comptime T == void) @compileError("MethodResult requires a non-void result type");
    if (comptime reflect.objectTarget(T) != null) {
        return union(enum) {
            /// Borrowed result; the implementation keeps ownership.
            borrow: T,

            pub const Result = T;
            /// Annotation marker identity; see annotations/marker.zig.
            pub const marker = marker_kind.Kind.method_result;

            /// The tag of this result; a raw object-pointer wrapper only borrows.
            pub fn tag(_: *const @This()) Tag {
                return .borrow;
            }

            /// The result payload. Returns a shallow handle copy; the adapter
            /// consumes it and never deinitializes the wrapper.
            pub fn value(self: *const @This()) T {
                return switch (self.*) {
                    .borrow => |payload| payload,
                };
            }
        };
    }
    return union(enum) {
        /// Transferred result; the engine destination adopts ownership.
        take: T,
        /// Borrowed result; the implementation keeps ownership.
        borrow: T,

        pub const Result = T;
        /// Annotation marker identity; see annotations/marker.zig.
        pub const marker = marker_kind.Kind.method_result;

        /// The tag of this result.
        pub fn tag(self: *const @This()) Tag {
            return switch (self.*) {
                .take => .take,
                .borrow => .borrow,
            };
        }

        /// The result payload. Returns a shallow handle copy; the adapter
        /// consumes it and never deinitializes the wrapper.
        pub fn value(self: *const @This()) T {
            return switch (self.*) {
                .take => |payload| payload,
                .borrow => |payload| payload,
            };
        }
    };
}

/// The tag of one wrapper result.
pub const Tag = enum { take, borrow };

/// The result type wrapped by `W`, or null when `W` is not a `MethodResult`.
pub fn valueType(comptime W: type) ?type {
    if (@typeInfo(W) != .@"union") return null;
    if (!isMethodResult(W)) return null;
    return W.Result;
}

/// True when `T` is exactly a type produced by `MethodResult`. It excludes marker
/// lookalikes and other tag unions.
pub fn isMethodResult(comptime T: type) bool {
    if (!marker_kind.is(T, .method_result)) return false;
    if (!@hasDecl(T, "Result")) return false;
    if (@TypeOf(T.Result) != type) return false;
    return T == MethodResult(T.Result);
}

/// How one method or callable implementation returns its result.
pub const ResultMode = enum {
    /// The implementation returns void; no result is encoded.
    none,
    /// The implementation returns a `MethodResult` and its tag decides.
    wrapper,
    /// The implementation returns an owned value the destination adopts.
    take,
    /// The implementation returns a value it keeps; the destination copies it.
    borrow,
};

/// The `.result` option of one marker: `mode` is null for absent or explicit
/// `null`, which require the `MethodResult` wrapper form.
pub const ResultOption = struct {
    present: bool = false,
    mode: ?ResultMode = null,
};

/// Compile-checks one `.result` option value before the implementation return
/// type is known: `.take`, `.borrow`, or `null`. `label` names the surface that
/// owns the option, for example "Method" or "Callable".
pub fn validateResultOption(comptime label: []const u8, comptime result: anytype) void {
    const ResultT = @TypeOf(result);
    if (comptime ResultT == @TypeOf(null)) return;
    if (comptime ResultT == @TypeOf(.enum_literal)) {
        if (comptime result != .take and result != .borrow) {
            @compileError(std.fmt.comptimePrint(
                "{s} .result must be .take, .borrow, or null; found '.{s}'.",
                .{ label, @tagName(result) },
            ));
        }
        return;
    }
    @compileError(std.fmt.comptimePrint(
        "{s} .result must be .take, .borrow, or null; found: {s}.",
        .{ label, @typeName(ResultT) },
    ));
}

/// Reads the `.result` option of one options struct. The option value must have
/// passed `validateResultOption`; absent or `null` leaves `mode` null.
pub fn parseResultOption(
    comptime OptionsT: type,
    comptime options: anytype,
) ResultOption {
    if (comptime !@hasField(OptionsT, "result")) return .{};
    if (comptime @TypeOf(options.result) == @TypeOf(null)) return .{ .present = true };
    const mode: ResultMode = if (comptime options.result == .take) .take else .borrow;
    return .{ .present = true, .mode = mode };
}

/// Resolved engine-facing result: the engine type and how the implementation
/// returns it.
pub const ResolvedResult = struct {
    Return: type,
    mode: ResultMode,
};

/// Resolves one implementation return type against its `.result` option.
/// `label` names the surface and result, for example "Method 'reset'" or
/// "Callable handler"; diagnostics use it verbatim.
pub fn resolveResult(
    comptime label: []const u8,
    comptime ImplReturn: type,
    comptime option: ResultOption,
) ResolvedResult {
    if (comptime ImplReturn == void) {
        if (comptime option.present) @compileError(std.fmt.comptimePrint(
            "{s} returns void; remove the '.result' option.",
            .{label},
        ));
        return .{ .Return = void, .mode = .none };
    }

    const context = comptime std.fmt.comptimePrint("{s} return value", .{label});
    if (option.mode) |mode| {
        if (comptime mode == .take) {
            if (comptime reflect.objectTarget(ImplReturn) != null) @compileError(
                std.fmt.comptimePrint(
                    "{s} has '.result = .take' with raw object-pointer result '{s}'; raw object " ++
                        "results are borrowed. Use '.result = .borrow', or return an owning Ref(T) result.",
                    .{ label, @typeName(ImplReturn) },
                ),
            );
            checkTransferResult(ImplReturn, context);
        } else {
            checkReadResult(ImplReturn, context);
        }
        return .{ .Return = ImplReturn, .mode = mode };
    }

    const Return = comptime valueType(ImplReturn) orelse @compileError(
        std.fmt.comptimePrint(
            "{s} must return godot.annotations.MethodResult(T) when '.result' is absent or null; " ++
                "found '{s}'. Return the plain type with '.result = .take' or '.result = .borrow'.",
            .{ label, @typeName(ImplReturn) },
        ),
    );
    conversion.checkBoth(Return, context);
    checkTransferResult(Return, context);
    checkReadResult(Return, context);
    return .{ .Return = Return, .mode = .wrapper };
}

/// A transferred result must own the engine value the destination adopts.
pub fn checkTransferResult(comptime Return: type, comptime context: []const u8) void {
    conversion.checkTransferable(Return, .variant, context);
    conversion.checkTransferable(Return, .ptrcall, context);
}

/// A borrowed result is copied through the readable borrowed engine view.
pub fn checkReadResult(comptime Return: type, comptime context: []const u8) void {
    conversion.checkReadable(Return, .variant, context);
    conversion.checkReadable(Return, .ptrcall, context);
}

const std = @import("std");

const conversion = @import("../conversion.zig");
const reflect = @import("../reflect/reflect.zig");
const marker_kind = @import("marker.zig");
