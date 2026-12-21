//! Hand-written lazy engine-entry caches for the bindings layer. First use
//! resolves one process-lifetime pointer (`get` acquire-load, `lookup` probe +
//! release store); concurrent first uses race harmlessly. `compat_hashes` are
//! JSON `hash_compatibility`, probed in order only when the primary returns null.

/// Resolves a class method bind through `classdb_get_method_bind`; the engine
/// hash comes from `extension_api.json` and an unresolved bind panics.
pub fn MethodBind(
    comptime class_name: [:0]const u8,
    comptime method_name: [:0]const u8,
    comptime engine_hash: i64,
    comptime compat_hashes: []const i64,
) type {
    return struct {
        pub const class = class_name;
        pub const method = method_name;
        pub const hash = engine_hash;
        pub const compat = compat_hashes;

        pub const Ptr = std.meta.Child(interface.MethodBindPtr);

        var cached: std.atomic.Value(?Ptr) = .init(null);

        pub inline fn get(dispatcher: anytype) Ptr {
            if (cached.load(.acquire)) |ptr| return ptr;
            return lookup(dispatcher);
        }

        pub noinline fn lookup(dispatcher: anytype) Ptr {
            @branchHint(.cold);
            const class_sn = StringName.fromComptimeLatin1(dispatcher, class_name);
            const method_sn = StringName.fromComptimeLatin1(dispatcher, method_name);
            var found = dispatcher.dispatch(.classdb_get_method_bind, .{
                @as(interface.ConstStringNamePtr, @ptrCast(&class_sn)),
                @as(interface.ConstStringNamePtr, @ptrCast(&method_sn)),
                engine_hash,
            });
            inline for (compat_hashes) |compat_hash| {
                if (found == null) found = dispatcher.dispatch(.classdb_get_method_bind, .{
                    @as(interface.ConstStringNamePtr, @ptrCast(&class_sn)),
                    @as(interface.ConstStringNamePtr, @ptrCast(&method_sn)),
                    compat_hash,
                });
            }
            const ptr = found orelse
                @panic("Method bind " ++ class_name ++ "." ++ method_name ++ " was not found");
            cached.store(ptr, .release);
            return ptr;
        }
    };
}

/// Resolves a built-in method through `variant_get_ptr_builtin_method`.
pub fn BuiltinMethod(
    comptime builtin_type: interface.VariantType,
    comptime method_name: [:0]const u8,
    comptime engine_hash: i64,
    comptime compat_hashes: []const i64,
) type {
    return struct {
        pub const builtin = builtin_type;
        pub const method = method_name;
        pub const hash = engine_hash;
        pub const compat = compat_hashes;

        pub const Ptr = std.meta.Child(interface.PtrBuiltInMethod);

        var cached: std.atomic.Value(?Ptr) = .init(null);

        pub inline fn get(dispatcher: anytype) Ptr {
            if (cached.load(.acquire)) |ptr| return ptr;
            return lookup(dispatcher);
        }

        pub noinline fn lookup(dispatcher: anytype) Ptr {
            @branchHint(.cold);
            const method_sn = StringName.fromComptimeLatin1(dispatcher, method_name);
            var found = dispatcher.dispatch(.variant_get_ptr_builtin_method, .{
                builtin_type,
                @as(interface.ConstStringNamePtr, @ptrCast(&method_sn)),
                engine_hash,
            });
            inline for (compat_hashes) |compat_hash| {
                if (found == null) found = dispatcher.dispatch(.variant_get_ptr_builtin_method, .{
                    builtin_type,
                    @as(interface.ConstStringNamePtr, @ptrCast(&method_sn)),
                    compat_hash,
                });
            }
            const ptr = found orelse
                @panic("Builtin method " ++ @tagName(builtin_type) ++ "." ++ method_name ++ " was not found");
            cached.store(ptr, .release);
            return ptr;
        }
    };
}

/// Resolves an engine utility function through `variant_get_ptr_utility_function`.
pub fn UtilityFunction(
    comptime function_name: [:0]const u8,
    comptime engine_hash: i64,
    comptime compat_hashes: []const i64,
) type {
    return struct {
        pub const function = function_name;
        pub const hash = engine_hash;
        pub const compat = compat_hashes;

        pub const Ptr = std.meta.Child(interface.PtrUtilityFunction);

        var cached: std.atomic.Value(?Ptr) = .init(null);

        pub inline fn get(dispatcher: anytype) Ptr {
            if (cached.load(.acquire)) |ptr| return ptr;
            return lookup(dispatcher);
        }

        pub noinline fn lookup(dispatcher: anytype) Ptr {
            @branchHint(.cold);
            const function_sn = StringName.fromComptimeLatin1(dispatcher, function_name);
            var found = dispatcher.dispatch(.variant_get_ptr_utility_function, .{
                @as(interface.ConstStringNamePtr, @ptrCast(&function_sn)),
                engine_hash,
            });
            inline for (compat_hashes) |compat_hash| {
                if (found == null) found = dispatcher.dispatch(.variant_get_ptr_utility_function, .{
                    @as(interface.ConstStringNamePtr, @ptrCast(&function_sn)),
                    compat_hash,
                });
            }
            const ptr = found orelse
                @panic("Utility function " ++ function_name ++ " was not found");
            cached.store(ptr, .release);
            return ptr;
        }
    };
}

/// Resolves built-in constructor `constructor_index` through
/// `variant_get_ptr_constructor`.
pub fn Constructor(
    comptime builtin_type: interface.VariantType,
    comptime constructor_index: u32,
) type {
    return struct {
        pub const builtin = builtin_type;
        pub const index = constructor_index;

        pub const Ptr = std.meta.Child(interface.PtrConstructor);

        var cached: std.atomic.Value(?Ptr) = .init(null);

        pub inline fn get(dispatcher: anytype) Ptr {
            if (cached.load(.acquire)) |ptr| return ptr;
            return lookup(dispatcher);
        }

        pub noinline fn lookup(dispatcher: anytype) Ptr {
            @branchHint(.cold);
            const found = dispatcher.dispatch(.variant_get_ptr_constructor, .{
                builtin_type,
                @as(i32, @intCast(constructor_index)),
            });
            const ptr = found orelse @panic(std.fmt.comptimePrint(
                "Constructor {d} for builtin {s} was not found",
                .{ constructor_index, @tagName(builtin_type) },
            ));
            cached.store(ptr, .release);
            return ptr;
        }
    };
}

/// Resolves the built-in destructor through `variant_get_ptr_destructor`.
pub fn Destructor(comptime builtin_type: interface.VariantType) type {
    return struct {
        pub const builtin = builtin_type;

        pub const Ptr = std.meta.Child(interface.PtrDestructor);

        var cached: std.atomic.Value(?Ptr) = .init(null);

        pub inline fn get(dispatcher: anytype) Ptr {
            if (cached.load(.acquire)) |ptr| return ptr;
            return lookup(dispatcher);
        }

        pub noinline fn lookup(dispatcher: anytype) Ptr {
            @branchHint(.cold);
            const found = dispatcher.dispatch(.variant_get_ptr_destructor, .{builtin_type});
            const ptr = found orelse
                @panic("Destructor for builtin " ++ @tagName(builtin_type) ++ " was not found");
            cached.store(ptr, .release);
            return ptr;
        }
    };
}

/// Resolves a built-in operator evaluator through
/// `variant_get_ptr_operator_evaluator`; `right_type` is `.nil` for unary
/// operators.
pub fn Operator(
    comptime builtin_type: interface.VariantType,
    comptime operator_kind: interface.VariantOperator,
    comptime right_type: interface.VariantType,
) type {
    return struct {
        pub const builtin = builtin_type;
        pub const operator = operator_kind;
        pub const right = right_type;

        pub const Ptr = std.meta.Child(interface.PtrOperatorEvaluator);

        var cached: std.atomic.Value(?Ptr) = .init(null);

        pub inline fn get(dispatcher: anytype) Ptr {
            if (cached.load(.acquire)) |ptr| return ptr;
            return lookup(dispatcher);
        }

        pub noinline fn lookup(dispatcher: anytype) Ptr {
            @branchHint(.cold);
            const found = dispatcher.dispatch(.variant_get_ptr_operator_evaluator, .{
                operator_kind,
                builtin_type,
                right_type,
            });
            const ptr = found orelse @panic(
                "Operator " ++ @tagName(operator_kind) ++ " for builtin " ++ @tagName(builtin_type) ++
                    " with right type " ++ @tagName(right_type) ++ " was not found",
            );
            cached.store(ptr, .release);
            return ptr;
        }
    };
}

/// Resolves a global engine singleton through `global_get_singleton`.
pub fn Singleton(comptime class_type: type, comptime singleton_name: [:0]const u8) type {
    return struct {
        pub const class = class_type;
        pub const name = singleton_name;

        pub const Ptr = *class_type;

        var cached: std.atomic.Value(?Ptr) = .init(null);

        pub inline fn get(dispatcher: anytype) Ptr {
            if (cached.load(.acquire)) |ptr| return ptr;
            return lookup(dispatcher);
        }

        pub noinline fn lookup(dispatcher: anytype) Ptr {
            @branchHint(.cold);
            const singleton_sn = StringName.fromComptimeLatin1(dispatcher, singleton_name);
            const found = dispatcher.dispatch(.global_get_singleton, .{
                @as(interface.ConstStringNamePtr, @ptrCast(&singleton_sn)),
            }) orelse @panic("Couldn't find any singleton for: " ++ singleton_name);
            const ptr: Ptr = @ptrCast(@alignCast(found));
            cached.store(ptr, .release);
            return ptr;
        }
    };
}

const std = @import("std");

const interface = @import("interface.zig");
const StringName = @import("builtins/string_name.zig").StringName;
