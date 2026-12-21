//! Vararg argument encoding. Borrowable values become call-scoped views; owned
//! values are copied and released by `VarArgs.deinit`. Generated vararg wrappers
//! bridge the encoded array into `bindings.builtins.Variant`.

/// Returns a borrowed Variant for `value`.
///
/// Accepts plain values, object pointers, pointers and optionals with a
/// borrowable target, and converters with a borrowable engine form. A bare
/// managed builtin value is rejected; pass a pointer or use `encodeVarArg`. The
/// returned view owns nothing and must not be deinitialized.
pub fn toVariantBorrowed(value: anytype) builtins.Variant {
    const ValueT = @TypeOf(value);
    const value_t_info = @typeInfo(ValueT);

    if (comptime value_t_info == .null) return .nil;

    const UnwrappedValueT = reflect.UnwrappedType(ValueT);
    if (comptime UnwrappedValueT == builtins.Variant) {
        if (comptime value_t_info == .pointer) {
            return toVariantBorrowed(value.*);
        } else if (comptime value_t_info == .optional) {
            return if (value) |v| toVariantBorrowed(v) else .nil;
        } else {
            return value;
        }
    }

    // A managed builtin passed by value owns engine storage, so only pointer and
    // optional forms borrow it; `encodeVarArg` copies the by-value form.
    if (comptime builtins.isManaged(ValueT)) {
        @compileError("toVariantBorrowed: managed builtin '" ++ @typeName(ValueT) ++
            "' owns storage by value; pass a pointer or use encodeVarArg");
    }
    if (comptime builtins.Variant.canBorrow(ValueT)) return builtins.Variant.borrow(ValueT, value).get();
    if (comptime conversion.canBorrowVariant(ValueT)) {
        var result: builtins.Variant = .nil;
        conversion.borrowVariant(ValueT, value, &result);
        return result;
    }

    switch (comptime value_t_info) {
        .pointer => |p| {
            if (comptime p.size == .many or p.size == .slice) {
                @compileError("Many pointers or slices are not supported, use Array or Packed*Array.");
            }
            if (comptime !isDirectBorrowElement(p.child)) {
                @compileError("Couldn't find proper borrowable Variant route for: " ++ @typeName(ValueT));
            }
            if (comptime builtins.Variant.canBorrow(p.child)) {
                return builtins.Variant.borrow(p.child, value).get();
            } else if (comptime conversion.canBorrowVariant(p.child)) {
                var result: builtins.Variant = .nil;
                conversion.borrowVariant(UnwrappedValueT, value.*, &result);
                return result;
            } else {
                @compileError("Couldn't find proper borrowable Variant route for: " ++ @typeName(ValueT));
            }
        },
        .optional => |o| {
            if (value) |v| {
                if (comptime builtins.Variant.canBorrow(o.child)) {
                    return builtins.Variant.borrow(o.child, &v).get();
                } else if (comptime conversion.canBorrowVariant(o.child)) {
                    var result: builtins.Variant = .nil;
                    conversion.borrowVariant(UnwrappedValueT, v, &result);
                    return result;
                } else if (comptime isDirectBorrowElement(o.child) or isPointerToBorrowElement(o.child)) {
                    return toVariantBorrowed(v);
                } else {
                    @compileError("Couldn't find proper borrowable Variant route for: " ++ @typeName(ValueT));
                }
            }
            return .nil;
        },
        .comptime_float => {
            return builtins.Variant.borrow(f64, @as(f64, value)).get();
        },
        .comptime_int => {
            if (comptime value > std.math.maxInt(i64)) {
                return builtins.Variant.borrow(u64, value).get();
            } else {
                return builtins.Variant.borrow(i64, value).get();
            }
        },
        .enum_literal => @compileError("For raw enum literal it's not possible to get the proper backing-int, use @as."),
        .array => @compileError("Raw array is not supported use, Packed*Array or Array."),
        .vector => @compileError("Raw vectors are unsupported; use a Godot Vector type"),
        else => {
            var result: builtins.Variant = .nil;
            conversion.borrowVariant(UnwrappedValueT, value, &result);
            return result;
        },
    }
}

/// Encodes one vararg argument. Borrowable values become call-scoped views; the
/// rest are copied into owning Variants, including by-value managed and packed
/// values and Zig vectors. Enum literals and raw arrays are compile errors.
/// Deinit only when `!isBorrowableAsVariant(@TypeOf(arg))`.
pub fn encodeVarArg(arg: anytype) builtins.Variant {
    const ArgT = @TypeOf(arg);
    const arg_t_info = @typeInfo(ArgT);
    const UnwrappedArgT = reflect.UnwrappedType(ArgT);
    var result: builtins.Variant = .nil;
    if (comptime isBorrowableAsVariant(ArgT)) {
        result = toVariantBorrowed(arg);
    } else {
        switch (comptime arg_t_info) {
            .pointer => |p| {
                if (comptime isBorrowableAsVariant(p.child)) {
                    @compileError("Couldn't find proper borrowable Variant route for: " ++ @typeName(ArgT));
                }
                return encodeVarArg(arg.*);
            },
            .optional => |o| {
                if (arg) |v| {
                    if (comptime isBorrowableAsVariant(o.child)) {
                        @compileError("Couldn't find proper borrowable Variant route for: " ++ @typeName(ArgT));
                    }
                    return encodeVarArg(v);
                }
                return .nil;
            },
            .enum_literal => @compileError("For raw enum literal it's not possible to get the proper backing-int, use @as."),
            .array => @compileError("Raw array is not supported use, Packed*Array or Array."),
            .vector => |v| {
                if (v.child == Precision) {
                    return switch (v.len) {
                        2 => builtins.Variant.init(builtins.Vector2, .fromVector(arg)),
                        3 => builtins.Variant.init(builtins.Vector3, .fromVector(arg)),
                        4 => builtins.Variant.init(builtins.Vector4, .fromVector(arg)),
                        else => @compileError("The vector dimension is not natively supported by godot"),
                    };
                } else if (v.child == i32) {
                    return switch (v.len) {
                        2 => builtins.Variant.init(builtins.Vector2i, .fromVector(arg)),
                        3 => builtins.Variant.init(builtins.Vector3i, .fromVector(arg)),
                        4 => builtins.Variant.init(builtins.Vector4i, .fromVector(arg)),
                        else => @compileError("The vector dimension is not natively supported by godot"),
                    };
                } else @compileError("Unsupported vector element type: " ++ @typeName(v.child));
            },
            else => {
                conversion.encodeVariant(UnwrappedArgT, arg, &result);
            },
        }
    }
    return result;
}

/// True when `encodeVarArg` can return a borrowed view for `T`.
///
/// Evaluated at comptime; `VarArgs` uses it to decide which encoded entries
/// `deinit` releases.
pub fn isBorrowableAsVariant(comptime T: type) bool {
    const UnwrappedT = reflect.UnwrappedType(T);
    const value_t_info = @typeInfo(T);

    if (comptime value_t_info == .null) {
        return true;
    } else if (comptime UnwrappedT == builtins.Variant) {
        return true;
    } else if (comptime builtins.isManaged(T)) {
        return false;
    } else if (comptime builtins.Variant.canBorrow(T)) {
        return true;
    } else if (comptime conversion.canBorrowVariant(T)) {
        return true;
    } else {
        switch (comptime value_t_info) {
            .pointer => |p| {
                if (comptime p.size == .many or p.size == .slice) {
                    return false;
                } else {
                    return comptime isDirectBorrowElement(p.child);
                }
            },
            .optional => |o| {
                if (comptime isDirectBorrowElement(o.child)) {
                    return true;
                } else {
                    return comptime isPointerToBorrowElement(o.child);
                }
            },
            .comptime_float => {
                return true;
            },
            .comptime_int => {
                return true;
            },
            .enum_literal => {
                return false;
            },
            .array => {
                return false;
            },
            .vector => {
                return false;
            },
            else => {
                return conversion.canBorrowVariant(UnwrappedT);
            },
        }
    }
}

fn isDirectBorrowElement(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .pointer, .optional => false,
        .comptime_int, .comptime_float => true,
        else => builtins.Variant.canBorrow(T) or conversion.canBorrowVariant(T),
    };
}

fn isPointerToBorrowElement(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .pointer => |p| p.size != .many and p.size != .slice and isDirectBorrowElement(p.child),
        else => false,
    };
}

/// Encoded arguments for one vararg call.
///
/// `ArgsT` must be a tuple or a comptime-known array. `init` encodes each
/// argument once; `get` returns the encoded array without copying; `deinit`
/// releases owned entries and leaves borrowed ones untouched. The value is
/// stack-only and must stay alive through the synchronous engine call.
pub fn VarArgs(comptime ArgsT: type) type {
    const len = blk: {
        if (reflect.isTuple(ArgsT)) break :blk @typeInfo(ArgsT).@"struct".field_types.len;
        const info = @typeInfo(ArgsT);
        if (info == .array) {
            break :blk info.array.len;
        }
        @compileError("A comptime sized known array or a tuple is expected, found: " ++ @typeName(ArgsT));
    };
    const Type = struct {
        fn F(comptime index: usize) type {
            const info = @typeInfo(ArgsT);
            switch (info) {
                .@"struct" => |s| {
                    if (!s.is_tuple)
                        @compileError("A comptime sized known array or a tuple is expected, found: " ++ @typeName(ArgsT));
                    return s.field_types[index];
                },
                .array => |a| {
                    return a.child;
                },
                else => {
                    @compileError("A comptime sized known array or a tuple is expected, found: " ++ @typeName(ArgsT));
                },
            }
        }
    }.F;
    return struct {
        vargs: [len]builtins.Variant = @splat(builtins.Variant.nil),

        const Self = @This();

        pub inline fn init(args: ArgsT) Self {
            var instance: Self = .{};
            inline for (0..len) |i| {
                instance.vargs[i] = encodeVarArg(args[i]);
            }
            return instance;
        }

        pub inline fn get(self: *const Self) *const [len]builtins.Variant {
            return &self.vargs;
        }

        pub inline fn deinit(self: *Self) void {
            inline for (0..len) |i| {
                if (comptime !isBorrowableAsVariant(Type(i))) {
                    self.vargs[i].deinit();
                }
            }
        }
    };
}

/// Encodes `args`, a tuple or comptime-known array, for one vararg call.
pub inline fn varArgs(args: anytype) VarArgs(@TypeOf(args)) {
    return .init(args);
}

const std = @import("std");

const bindings = @import("bindings");
const Precision = if (bindings.is_double_precision) f64 else f32;

const builtins = @import("builtins/builtins.zig");
const conversion = @import("conversion.zig");
const reflect = @import("reflect/reflect.zig");
