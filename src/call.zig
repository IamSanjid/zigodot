//! Internal engine call adapters: entry argument facts, the shared Variant
//! `call_func` skeleton, and method ptrcall orchestration.

/// How one entry's engine arguments are decoded.
pub const ArgumentOwnership = enum {
    /// Call-scoped borrowed views, the normal method contract.
    borrowed,
    /// Owned decode: the implementation takes over the decoded value. Generated
    /// property accessors use it because the value becomes field storage.
    owned,
};

/// The call surface an engine argument belongs to. The borrowed-argument rule is
/// shared; only the diagnostic names the surface.
pub const ArgumentSurface = enum { method, callable };

/// Compile-checks that `T` can be a call-scoped borrowed engine argument on
/// `surface`: both conversion paths must exist and the declared value must not
/// own decoded or engine storage. Use the borrowed direct type and wrap
/// explicitly inside the implementation.
pub fn checkCallArgument(
    comptime T: type,
    comptime context: []const u8,
    comptime surface: ArgumentSurface,
) void {
    conversion.checkBoth(T, context);
    if (comptime conversion.supportsCallScoped(T)) return;
    @compileError(switch (surface) {
        .method => std.fmt.comptimePrint(
            "{s}: type '{s}' owns decoded or engine storage and cannot be a method argument. " ++
                "Method arguments are call-scoped borrowed; use the borrowed direct type and wrap " ++
                "explicitly inside the method.",
            .{ context, @typeName(T) },
        ),
        .callable => std.fmt.comptimePrint(
            "{s}: type '{s}' owns decoded or engine storage and cannot be a callable handler argument. " ++
                "Callable handler arguments are call-scoped borrowed; use the borrowed direct type and wrap " ++
                "explicitly inside the handler.",
            .{ context, @typeName(T) },
        ),
    });
}

/// `checkCallArgument` for one engine argument surface, plus the optional
/// object-pointer rule: a validated engine call can pass null, so an object
/// pointer argument must be optional.
pub fn checkEngineArgument(
    comptime T: type,
    comptime context: []const u8,
    comptime surface: ArgumentSurface,
) void {
    checkCallArgument(T, context, surface);
    if (comptime reflect.objectTarget(T)) |target| {
        if (!target.optional) @compileError(std.fmt.comptimePrint(
            "{s}: object pointer arguments must be optional; the engine can pass null to a validated call. " ++
                "Use '?*{s}'.",
            .{ context, @typeName(target.class) },
        ));
    }
}

/// Leading engine parameter slots for a receiver form: the receiver-or-context
/// slot is present exactly for instance methods.
fn offsetFor(is_static: bool) usize {
    return if (is_static) 0 else 1;
}

/// Engine argument count of a function with `offset` receiver-or-context leading
/// slots.
fn countFor(comptime Fn: type, comptime offset: usize) usize {
    return @typeInfo(Fn).@"fn".param_types.len - offset;
}

/// The declared argument ownership of one entry; entries without the optional
/// `argument_ownership` declaration are regular borrowed-argument methods.
fn argumentOwnership(comptime Entry: type) ArgumentOwnership {
    if (@hasDecl(Entry, "argument_ownership")) return Entry.argument_ownership;
    return .borrowed;
}

/// Leading receiver-or-context slot count of one entry.
pub fn argumentOffset(comptime Entry: type) usize {
    return offsetFor(Entry.is_static);
}

/// Engine argument count of one entry: parameters after the leading
/// receiver-or-context slots.
pub fn argumentCount(comptime Entry: type, comptime offset: usize) usize {
    return countFor(Entry.Fn, offset);
}

/// Rejects a pre-last owned decode that cannot be released: a later decode
/// failure would leak it. The last engine argument may own un-releasable storage
/// because no later decode can fail. Generated indexed setters pass the scalar
/// index first and the owned value last.
fn validateOwnedArgumentOrder(comptime Entry: type, comptime offset: usize) void {
    const function = @typeInfo(Entry.Fn).@"fn";
    const leading = comptime argumentCount(Entry, offset) -| 1;
    inline for (0..leading) |index| {
        const Param = function.param_types[offset + index].?;
        if (comptime conversion.requiresOwnership(Param)) {
            if (comptime !conversion.canReleaseValue(Param)) @compileError(std.fmt.comptimePrint(
                "call.variant.invoke: owned argument {d} of type '{s}' precedes the last engine " ++
                    "argument and cannot be released; move it last or declare a '.cleanup' " ++
                    "conversion hook.",
                .{ index, @typeName(Param) },
            ));
        }
    }
}

/// Releases the already-decoded owned prefix after a later decode failure; the
/// implementation never ran, so those values still belong to the adapter.
fn releaseOwnedPrefix(
    comptime Entry: type,
    comptime offset: usize,
    comptime end: usize,
    args: *std.meta.ArgsTuple(Entry.Fn),
) void {
    const function = @typeInfo(Entry.Fn).@"fn";
    inline for (0..end) |index| {
        const Param = function.param_types[offset + index].?;
        if (comptime conversion.requiresOwnership(Param)) {
            conversion.releaseValue(Param, &args.*[offset + index]);
        }
    }
}

/// Shared engine Variant `call_func` adapters for methods and closure callables.
pub const variant = struct {
    /// Writes one engine `CallError`; a null `r_error` is ignored.
    pub fn setCallError(
        r_error: ?*interface.CallError,
        error_type: interface.CallErrorType,
        argument: i32,
        expected: i32,
    ) void {
        const out = r_error orelse return;
        out.* = .{
            .@"error" = error_type,
            .argument = argument,
            .expected = expected,
        };
    }

    /// Writes success plus nil to the result slot and validates the argument count.
    pub fn prepareCall(
        comptime Entry: type,
        comptime offset: usize,
        p_argument_count: interface.Int,
        r_return: interface.VariantPtr,
        r_error: ?*interface.CallError,
    ) bool {
        // Engine callback errors arrive uninitialized; the success path must write
        // `.ok` before returning.
        setCallError(r_error, .ok, 0, 0);
        // `r_return` is engine-initialized: fresh nil on the method path, but on
        // the custom-callable path a caller-owned Variant that may own storage.
        // Emulate assignment (release, then nil): a nil slot costs one tag
        // check and a nil store, with no copy or engine call.
        if (returnVariant(r_return)) |out| {
            conversion.replaceValue(builtins.Variant, out, builtins.Variant.nil);
        }
        const argument_count = comptime argumentCount(Entry, offset);
        if (p_argument_count < @as(interface.Int, @intCast(argument_count))) {
            setCallError(r_error, .too_few_arguments, -1, @intCast(argument_count));
            return false;
        }
        if (p_argument_count > @as(interface.Int, @intCast(argument_count))) {
            setCallError(r_error, .too_many_arguments, -1, @intCast(argument_count));
            return false;
        }
        return true;
    }

    /// Builds the engine `call_func` for one resolved method entry: the instance
    /// receiver plus the shared arity/argument handling and result encode.
    pub fn makeCallback(comptime Entry: type) interface.ClassMethodCall {
        return &struct {
            fn call(
                _: ?*anyopaque,
                p_instance: interface.ClassInstancePtr,
                p_args: [*c]const interface.ConstVariantPtr,
                p_argument_count: interface.Int,
                r_return: interface.VariantPtr,
                r_error: ?*interface.CallError,
            ) callconv(.c) void {
                const offset = comptime argumentOffset(Entry);
                if (!prepareCall(Entry, offset, p_argument_count, r_return, r_error)) return;

                var args: std.meta.ArgsTuple(Entry.Fn) = undefined;
                if (comptime !Entry.is_static) {
                    args[0] = @ptrCast(@alignCast(p_instance orelse {
                        setCallError(r_error, .instance_is_null, -1, 0);
                        return;
                    }));
                }
                invoke(Entry, offset, p_args, &args, r_return, r_error);
            }
        }.call;
    }

    /// Decodes arguments, calls the implementation, and encodes the result.
    /// `offset` is the receiver-or-context leading slot count; the caller fills
    /// those slots first.
    pub fn invoke(
        comptime Entry: type,
        comptime offset: usize,
        p_args: [*c]const interface.ConstVariantPtr,
        args: *std.meta.ArgsTuple(Entry.Fn),
        r_return: interface.VariantPtr,
        r_error: ?*interface.CallError,
    ) void {
        const function = @typeInfo(Entry.Fn).@"fn";
        const argument_count = comptime argumentCount(Entry, offset);

        const owned = comptime argumentOwnership(Entry) == .owned;
        if (comptime owned) validateOwnedArgumentOrder(Entry, offset);

        inline for (0..argument_count) |index| {
            const Param = function.param_types[offset + index].?;
            const expected: i32 = @intCast(@backingInt(conversion.variantTypeOrNil(Param)));
            const raw_argument = p_args[index] orelse {
                if (comptime owned) releaseOwnedPrefix(Entry, offset, index, args);
                setCallError(r_error, .invalid_argument, @intCast(index), expected);
                return;
            };
            const argument: *const builtins.Variant = @ptrCast(@alignCast(raw_argument));
            args.*[offset + index] = switch (comptime argumentOwnership(Entry)) {
                .borrowed => conversion.decodeBorrowed(Param, argument),
                .owned => conversion.decodeOwnedVariant(Param, argument),
            } orelse {
                if (comptime owned) releaseOwnedPrefix(Entry, offset, index, args);
                setCallError(r_error, .invalid_argument, @intCast(index), expected);
                return;
            };
        }

        const return_variant = returnVariant(r_return);
        if (comptime Entry.Return == void) {
            _ = @call(.auto, Entry.implementation, args.*);
        } else if (comptime Entry.result_mode == .wrapper) {
            var wrapped = @call(.auto, Entry.implementation, args.*);
            if (return_variant) |out| conversion.encodeMethodResultVariant(Entry.Return, &wrapped, out);
        } else if (comptime Entry.result_mode == .take) {
            var value = @call(.auto, Entry.implementation, args.*);
            if (return_variant) |out| conversion.encodeResultVariant(Entry.Return, &value, out);
        } else {
            const value = @call(.auto, Entry.implementation, args.*);
            if (return_variant) |out| conversion.encodeVariant(Entry.Return, value, out);
        }
    }

    fn returnVariant(r_return: interface.VariantPtr) ?*builtins.Variant {
        const raw = r_return orelse return null;
        return @ptrCast(@alignCast(raw));
    }
};

/// Engine `ptrcall_func` adapter for one resolved method entry: receiver setup,
/// argument-slot decode per declared ownership, and result encode per
/// `Entry.result_mode`. The low-level slot rules live in `ptrcall.zig`.
pub const ptrcall = struct {
    pub fn makeCallback(comptime Entry: type) interface.ClassMethodPtrCall {
        return &struct {
            fn call(
                _: ?*anyopaque,
                p_instance: interface.ClassInstancePtr,
                p_args: [*c]const interface.ConstTypePtr,
                r_ret: interface.TypePtr,
            ) callconv(.c) void {
                const function = @typeInfo(Entry.Fn).@"fn";
                const offset = comptime argumentOffset(Entry);
                const argument_count = comptime argumentCount(Entry, offset);

                var args: std.meta.ArgsTuple(Entry.Fn) = undefined;
                if (comptime !Entry.is_static) {
                    args[0] = @ptrCast(@alignCast(p_instance));
                }

                // Argument slots are engine-owned for the call; normal method
                // decodes are borrowed and need no cleanup, while a generated
                // property accessor decodes the owning value it stores.
                inline for (0..argument_count) |index| {
                    const Param = function.param_types[offset + index].?;
                    args[offset + index] = switch (comptime argumentOwnership(Entry)) {
                        .borrowed => conversion.decodePtrcallSlot(Param, p_args[index]),
                        .owned => conversion.decodeOwnedPtrcallSlot(Param, p_args[index]),
                    };
                }

                if (comptime Entry.Return == void) {
                    _ = @call(.auto, Entry.implementation, args);
                } else if (comptime Entry.result_mode == .wrapper) {
                    var wrapped = @call(.auto, Entry.implementation, args);
                    conversion.encodeMethodResultPtrcall(Entry.Return, &wrapped, r_ret);
                } else if (comptime Entry.result_mode == .take) {
                    var value = @call(.auto, Entry.implementation, args);
                    conversion.encodePtrcallSlot(Entry.Return, &value, r_ret);
                } else {
                    const value = @call(.auto, Entry.implementation, args);
                    conversion.encodeBorrowedPtrcallSlot(Entry.Return, value, r_ret);
                }
            }
        }.call;
    }
};

const std = @import("std");

const bindings = @import("bindings");
const interface = bindings.interface;

const builtins = @import("builtins/builtins.zig");
const conversion = @import("conversion.zig");
const reflect = @import("reflect/reflect.zig");
