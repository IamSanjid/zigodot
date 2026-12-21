//! Virtual registration from generated virtual metadata: a declared override
//! must match the generated signature, and a non-void result transfers except a
//! plain raw object result, which is borrowed. `MethodResult(T)` tags transfer
//! vs copy. See docs/virtuals.md.

pub const Entry = struct {
    /// Declaration name on the user class.
    name: [:0]const u8,
    /// Engine-facing virtual name.
    godot_name: [:0]const u8,
    hash: u32,
    callback: interface.ClassCallVirtual,
};

/// Virtual entries declared by `T` for `Base`: required virtuals must be
/// declared, optional ones only when declared.
pub fn collect(comptime T: type, comptime Base: type) []const Entry {
    comptime {
        const override_decls = override.findOverrideDecls(T);
        const meta_decls = std.meta.declarations(Base.Virtual.Meta);

        var entries: [meta_decls.len]Entry = undefined;
        var count: usize = 0;

        for (meta_decls) |name| {
            const meta = @field(Base.Virtual.Meta, name);
            const godot_name = meta.godot_name;

            const is_required = @hasDecl(Base.Virtual.Required, name);
            const is_optional = @hasDecl(Base.Virtual.Optional, name);
            if (is_required == is_optional) {
                @compileError("Virtual '" ++ name ++ "' must be in exactly one of Virtual.Required or Virtual.Optional.");
            }

            const declared = @hasDecl(T, name) or override_decls.has(godot_name);
            if (is_required and !declared) {
                @compileError("Type '" ++ @typeName(T) ++ "' is missing required virtual '" ++ name ++ "'.");
            }
            if (!declared) continue;

            const declaredFn = if (override_decls.get(godot_name)) |decl_name|
                @field(T, decl_name).override_with
            else
                @field(T, name);
            const VirtualFn = std.meta.Child(if (is_required)
                @field(Base.Virtual.Required, name)
            else
                @field(Base.Virtual.Optional, name));

            const shape = validateSignature(T, name, meta.static, VirtualFn, @TypeOf(declaredFn));

            entries[count] = .{
                .name = name,
                .godot_name = godot_name,
                .hash = meta.hash,
                .callback = makeCallback(declaredFn, meta, shape),
            };
            count += 1;
        }

        const out = entries[0..count].*;
        return &out;
    }
}

/// Build the `get_virtual_func` callback for a class.
pub fn getVirtual(comptime T: type, comptime Base: type) interface.ClassGetVirtual2 {
    return &struct {
        fn get(
            _: ?*anyopaque,
            p_name: interface.ConstStringNamePtr,
            p_hash: u32,
        ) callconv(.c) interface.ClassCallVirtual {
            const entries = comptime collect(T, Base);
            const raw_name = p_name orelse return null;

            const name: *const builtins.StringName = @ptrCast(@alignCast(raw_name));
            inline for (entries) |entry| {
                if (p_hash == 0 or p_hash == entry.hash) {
                    const engine_name = builtins.StringName.fromComptimeLatin1(entry.godot_name);
                    if (name.opEqlStringName(&engine_name)) return entry.callback;
                }
            }
            return null;
        }
    }.get;
}

/// How a declared virtual returns its result.
const CallbackMode = enum {
    /// The implementation returns the generated virtual return type; ownership
    /// is engine-raw: transferred for values, borrowed for a raw object pointer.
    plain,
    /// The implementation returns `MethodResult(T)` and its tag decides.
    wrapper,
};

/// Resolved result shape of one declared virtual override.
const ResultShape = struct {
    /// Declared result type marshalled into the engine return slot: the
    /// generated virtual return type, the `MethodResult` payload, or void.
    Return: type,
    mode: CallbackMode,
};

fn validateSignature(
    comptime T: type,
    comptime name: []const u8,
    comptime is_static: bool,
    comptime VirtualFn: type,
    comptime DeclaredFn: type,
) ResultShape {
    const virtual_info = switch (@typeInfo(VirtualFn)) {
        .@"fn" => |info| info,
        else => @compileError("Generated virtual '" ++ name ++ "' is not a function."),
    };
    const declared_info = switch (@typeInfo(DeclaredFn)) {
        .@"fn" => |info| info,
        else => @compileError("Declared virtual '" ++ name ++ "' is not a function."),
    };

    if (declared_info.is_generic) {
        @compileError("Declared virtual '" ++ name ++ "' must not be generic.");
    }
    if (declared_info.param_types.len != virtual_info.param_types.len) {
        @compileError("Declared virtual '" ++ name ++ "' has the wrong parameter count.");
    }

    const offset: usize = if (is_static) 0 else 1;
    if (!is_static) {
        const Self = declared_info.param_types[0] orelse
            @compileError("Declared virtual '" ++ name ++ "' is missing its self parameter.");
        const self_info = switch (@typeInfo(Self)) {
            .pointer => |info| info,
            else => @compileError("Declared virtual '" ++ name ++ "' self parameter must be a pointer."),
        };
        if (self_info.child != T) {
            @compileError("Declared virtual '" ++ name ++ "' self parameter must point to " ++ @typeName(T) ++ ".");
        }
    }

    const declared_params = declared_info.param_types[offset..];
    const virtual_params = virtual_info.param_types[offset..];
    inline for (declared_params, virtual_params) |declared, virtual| {
        if (declared != virtual) {
            @compileError(std.fmt.comptimePrint(
                "Declared virtual '{s}' parameter type mismatch.",
                .{name},
            ));
        }
    }
    inline for (declared_params, 0..) |maybe_param, index| {
        conversion.checkSupported(
            maybe_param.?,
            .ptrcall,
            std.fmt.comptimePrint("Declared virtual '{s}' parameter {d}", .{ name, index + 1 }),
        );
    }

    const VirtualReturn = virtual_info.return_type orelse void;
    const DeclaredReturn = declared_info.return_type orelse void;
    const context = comptime std.fmt.comptimePrint("Declared virtual '{s}' return value", .{name});
    if (comptime DeclaredReturn == void) {
        if (comptime VirtualReturn != void) {
            @compileError("Declared virtual '" ++ name ++ "' return type mismatch.");
        }
        return .{ .Return = void, .mode = .plain };
    }
    if (comptime method_result.valueType(DeclaredReturn)) |Return| {
        if (comptime conversion.engineType(Return) != VirtualReturn) @compileError(
            std.fmt.comptimePrint(
                "Declared virtual '{s}' returns MethodResult('{s}'), whose engine type must match the " ++
                    "generated virtual return type '{s}'.",
                .{ name, @typeName(Return), @typeName(VirtualReturn) },
            ),
        );
        // The wrapper tag may transfer or copy, so the return needs both
        // capabilities on the ptrcall path.
        conversion.checkTransferable(Return, .ptrcall, context);
        conversion.checkReadable(Return, .ptrcall, context);
        return .{ .Return = Return, .mode = .wrapper };
    }
    if (comptime DeclaredReturn != VirtualReturn) {
        @compileError("Declared virtual '" ++ name ++ "' return type mismatch.");
    }
    conversion.checkSupported(DeclaredReturn, .ptrcall, context);
    return .{ .Return = DeclaredReturn, .mode = .plain };
}

fn makeCallback(
    comptime declaredFn: anytype,
    comptime meta: anytype,
    comptime shape: ResultShape,
) interface.ClassCallVirtual {
    const DeclaredFn = @TypeOf(declaredFn);
    return &struct {
        fn call(
            p_instance: interface.ClassInstancePtr,
            p_args: [*c]const interface.ConstTypePtr,
            r_ret: interface.TypePtr,
        ) callconv(.c) void {
            const info = @typeInfo(DeclaredFn).@"fn";
            var args: std.meta.ArgsTuple(DeclaredFn) = undefined;

            if (comptime !meta.static) {
                args[0] = @ptrCast(@alignCast(p_instance));
            }

            const offset: usize = if (meta.static) 0 else 1;
            // Virtual argument slots are engine-owned for the call; the decoded
            // values are borrowed and need no cleanup.
            inline for (info.param_types[offset..], 0..) |maybe_param, index| {
                const Param = maybe_param.?;
                args[offset + index] = conversion.decodePtrcallSlot(Param, p_args[index]);
            }

            if (comptime shape.Return == void) {
                _ = @call(.auto, declaredFn, args);
            } else if (comptime shape.mode == .wrapper) {
                var wrapped = @call(.auto, declaredFn, args);
                conversion.encodeMethodResultPtrcall(shape.Return, &wrapped, r_ret);
            } else {
                var value = @call(.auto, declaredFn, args);
                conversion.encodePtrcallSlot(shape.Return, &value, r_ret);
            }
        }
    }.call;
}

const std = @import("std");

const bindings = @import("bindings");
const interface = bindings.interface;

const method_result = @import("../annotations/method_result.zig");
const override = @import("../annotations/override.zig");
const builtins = @import("../builtins/builtins.zig");
const conversion = @import("../conversion.zig");
