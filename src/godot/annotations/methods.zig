//! `Method`/`Methods` declaration markers and method discovery. See
//! docs/classdb.md.

/// Wraps a tuple of `Method` markers as a class-level declaration marker; the
/// container declaration name is free. See docs/annotations.md.
pub fn Methods(comptime declarations: anytype) type {
    if (!reflect.isTuple(@TypeOf(declarations))) @compileError(
        "Methods expects a tuple of Method markers, e.g. `Methods(.{ Method(.ping, .{}) })`; found: " ++
            @typeName(@TypeOf(declarations)),
    );
    inline for (declarations, 0..) |marker, index| {
        if (comptime @TypeOf(marker) != type) @compileError(std.fmt.comptimePrint(
            "Methods entry {d} must be a Method marker; wrap the implementation with godot.annotations.Method(...).",
            .{index},
        ));
        if (comptime !isMethod(marker)) @compileError(std.fmt.comptimePrint(
            "Methods entry {d} is not a Method marker; wrap the implementation with godot.annotations.Method(...).",
            .{index},
        ));
    }

    return struct {
        /// Method markers in declaration order.
        pub const methods = declarations;
        /// Annotation marker identity; see annotations/marker.zig.
        pub const marker = marker_kind.Kind.methods;
    };
}

/// Declares one engine method. `method` is an enum literal naming a `pub fn`
/// class declaration (which also supplies the default engine name) or a direct
/// function value, which requires `.name`.
///
/// `method_options` is an anonymous struct literal with these optional fields:
/// - `.name`: `[:0]const u8` verbatim engine method name;
/// - `.arg_names`: tuple of `[:0]const u8` string literals in engine order;
/// - `.is_static`: `bool`;
/// - `.result`: `.take`, `.borrow`, or null (absent or null requires a
///   `MethodResult(T)` implementation return).
///
/// Signature rules: docs/classdb.md#d4-methods-are-declared-in-one-methods-container;
/// result ownership: docs/classdb.md#result-ownership.
pub fn Method(comptime method: anytype, comptime method_options: anytype) type {
    // Engine-name conversion and option validation exceed the default branch
    // quota for classes with many method markers.
    @setEvalBranchQuota(100_000);
    const OptionsT = @TypeOf(method_options);
    validateOptions(method_options);

    const explicit_name: ?[:0]const u8 = if (@hasField(OptionsT, "name")) method_options.name else null;
    if (explicit_name) |engine_name| {
        if (engine_name.len == 0) @compileError("Method .name must not be empty");
    }

    const TargetT = @TypeOf(method);
    const engine_name: [:0]const u8 = if (comptime TargetT == @EnumLiteral())
        explicit_name orelse naming.comptimeConvert(.godot, .method, @tagName(method))
    else if (comptime @typeInfo(TargetT) == .@"fn")
        explicit_name orelse @compileError(
            "Method takes a direct function reference, so it requires the '.name' option, " ++
                "e.g. `Method(helper, .{ .name = \"helper\" })`.",
        )
    else
        @compileError(
            "Method expects an enum literal naming a class function or a direct function reference; found: " ++
                @typeName(TargetT),
        );

    return struct {
        /// Implementation selector: an enum literal naming a class function or a
        /// direct function value.
        pub const target = method;
        /// Raw options: the `.name`, `.arg_names`, `.is_static`, and `.result`
        /// fields present in the marker.
        pub const options = method_options;
        /// Engine-facing method name.
        pub const name = engine_name;
        /// Annotation marker identity; see annotations/marker.zig.
        pub const marker = marker_kind.Kind.method;
    };
}

/// Resolved entry types declared by `T`, flattened across its `Methods` markers
/// in declaration order. Entries are heterogeneous. See docs/annotations.md.
pub fn findMethods(comptime T: type) []const type {
    return comptime MethodsCache(T).value;
}

fn MethodsCache(comptime T: type) type {
    return struct {
        const value = findMethodsImpl(T);
    };
}

fn findMethodsImpl(comptime T: type) []const type {
    comptime {
        if (@typeInfo(T) != .@"struct") @compileError(
            "Expected a class struct, found: " ++ @typeName(T),
        );

        const decl_names = std.meta.declarations(T);
        var total: usize = 0;
        for (decl_names) |decl_name| {
            const Decl = @field(T, decl_name);
            if (@TypeOf(Decl) != type or !isMethods(Decl)) continue;
            total += Decl.methods.len;
        }

        var entries: [total]type = undefined;
        var count: usize = 0;
        for (decl_names) |decl_name| {
            const Decl = @field(T, decl_name);
            if (@TypeOf(Decl) != type or !isMethods(Decl)) continue;
            for (Decl.methods) |marker| {
                entries[count] = ResolveMethodEntry(T, marker);
                count += 1;
            }
        }

        checkDuplicateNames(T, entries[0..count]);
        const out = entries[0..count].*;
        return &out;
    }
}

/// True when `OtherT` is a type produced by `Method`.
fn isMethod(comptime OtherT: type) bool {
    if (!marker_kind.is(OtherT, .method)) return false;
    if (@typeInfo(OtherT) != .@"struct") return false;
    if (!@hasDecl(OtherT, "target") or !@hasDecl(OtherT, "options")) return false;
    return OtherT == Method(OtherT.target, OtherT.options);
}

/// True when `OtherT` is a type produced by `Methods`.
fn isMethods(comptime OtherT: type) bool {
    if (!marker_kind.is(OtherT, .methods)) return false;
    if (@typeInfo(OtherT) != .@"struct") return false;
    if (!@hasDecl(OtherT, "methods")) return false;
    return OtherT == Methods(OtherT.methods);
}

fn validateOptions(comptime options: anytype) void {
    const OptionsT = @TypeOf(options);
    const info = @typeInfo(OptionsT);
    // `.{}` is the empty tuple; any other option shape must be a struct literal.
    const accepted = switch (info) {
        .@"struct" => |struct_info| struct_info.field_names.len == 0 or !struct_info.is_tuple,
        else => false,
    };
    if (!accepted) @compileError(
        "Method options must be an anonymous struct literal, e.g. .{ .arg_names = .{\"value\"} }; found: " ++
            @typeName(OptionsT),
    );
    inline for (info.@"struct".field_names) |key| {
        if (comptime !option_keys.has(key)) @compileError(std.fmt.comptimePrint(
            "Method has unknown option '.{s}'; supported options are .name, .arg_names, .is_static, and .result.",
            .{key},
        ));
    }
    if (@hasField(OptionsT, "is_static")) {
        if (@TypeOf(options.is_static) != bool) @compileError(
            "Method .is_static must be a bool, found: " ++ @typeName(@TypeOf(options.is_static)),
        );
    }
    if (@hasField(OptionsT, "arg_names")) validateArgNames(options.arg_names);
    if (@hasField(OptionsT, "result")) method_result.validateResultOption("Method", options.result);
}

fn validateArgNames(comptime arg_names: anytype) void {
    const ArgNamesT = @TypeOf(arg_names);
    if (!reflect.isTuple(ArgNamesT)) @compileError(
        "Method .arg_names must be a tuple of string literals in engine order, e.g. .{\"target\"}; found: " ++
            @typeName(ArgNamesT),
    );
    inline for (arg_names, 0..) |arg_name, index| {
        const name: [:0]const u8 = arg_name;
        if (name.len == 0) @compileError(std.fmt.comptimePrint(
            "Method .arg_names[{d}] must not be empty",
            .{index},
        ));
    }
}

/// Resolves one marker against class `T` into its entry type.
fn ResolveMethodEntry(comptime T: type, comptime marker: type) type {
    if (comptime @TypeOf(marker.target) == @EnumLiteral()) {
        const tag = @tagName(marker.target);
        if (comptime !@hasDecl(T, tag)) @compileError(std.fmt.comptimePrint(
            "Method '{s}' names '.{s}', but '{s}' has no visible function of that name. " ++
                "An enum-literal implementation must be a 'pub fn' declaration; a private function " ++
                "can be passed directly instead.",
            .{ marker.name, tag, @typeName(T) },
        ));
        const Implementation = @field(T, tag);
        if (@TypeOf(Implementation) == type) @compileError(std.fmt.comptimePrint(
            "Method '{s}' names '.{s}', but '{s}.{s}' is a type, not a function.",
            .{ marker.name, tag, @typeName(T), tag },
        ));
        if (@typeInfo(@TypeOf(Implementation)) != .@"fn") @compileError(std.fmt.comptimePrint(
            "Method '{s}' names '.{s}', but '{s}.{s}' is not a function.",
            .{ marker.name, tag, @typeName(T), tag },
        ));
        return MethodEntry(T, marker, Implementation);
    }
    return MethodEntry(T, marker, marker.target);
}

/// Resolved entry for one method. See docs/annotations.md.
fn MethodEntry(comptime T: type, comptime marker: type, comptime function: anytype) type {
    const Function = @TypeOf(function);
    const fn_info = @typeInfo(Function).@"fn";
    const OptionsT = @TypeOf(marker.options);
    const static_method: bool = if (@hasField(OptionsT, "is_static"))
        marker.options.is_static
    else
        false;
    const signature = validateSignature(T, marker.name, static_method, Function);
    const result = method_result.resolveResult(
        comptime std.fmt.comptimePrint("Method '{s}'", .{marker.name}),
        fn_info.return_type orelse void,
        method_result.parseResultOption(OptionsT, marker.options),
    );

    const has_arg_names = @hasField(OptionsT, "arg_names");
    const explicit_names: []const [:0]const u8 = if (has_arg_names)
        argNames(marker.options.arg_names)
    else
        &.{};
    if (has_arg_names and explicit_names.len != signature.arg_count) @compileError(
        std.fmt.comptimePrint(
            "Method '{s}' declares {d} '.arg_names' entry but has {d} engine argument(s).",
            .{ marker.name, explicit_names.len, signature.arg_count },
        ),
    );

    const spec = .{
        .name = marker.name,
        .implementation = function,
        .Fn = Function,
        .Return = result.Return,
        .result_mode = result.mode,
        .is_static = static_method,
        .is_const = signature.is_const,
        .arg_count = signature.arg_count,
        .arg_names = explicit_names,
    };

    return struct {
        pub const name = spec.name;
        pub const implementation = spec.implementation;
        pub const Fn = spec.Fn;
        pub const Return = spec.Return;
        pub const result_mode = spec.result_mode;
        pub const is_static = spec.is_static;
        /// True when the self parameter is `*const T`; false for a static method.
        pub const is_const = spec.is_const;
        pub const arg_count = spec.arg_count;
        pub const arg_names = spec.arg_names;

        /// Engine-facing name for engine argument `index`: the explicit
        /// `.arg_names` entry, or the `arg<index>` fallback.
        pub fn argName(comptime index: usize) [:0]const u8 {
            return comptime blk: {
                if (index >= arg_count) @compileError(std.fmt.comptimePrint(
                    "Method '{s}' has no engine argument {d}.",
                    .{ name, index },
                ));
                if (index < arg_names.len) break :blk arg_names[index];
                break :blk std.fmt.comptimePrint("arg{d}", .{index});
            };
        }
    };
}

/// Facts derived from an implementation signature.
const Signature = struct {
    is_const: bool,
    arg_count: usize,
};

fn validateSignature(
    comptime T: type,
    comptime name: [:0]const u8,
    comptime is_static: bool,
    comptime Function: type,
) Signature {
    const fn_info = @typeInfo(Function).@"fn";
    if (fn_info.is_generic) @compileError(std.fmt.comptimePrint(
        "Method '{s}' must be a non-generic function.",
        .{name},
    ));
    if (fn_info.attrs.varargs) @compileError(std.fmt.comptimePrint(
        "Method '{s}' must not be variadic.",
        .{name},
    ));

    const engine_offset = if (is_static) @as(usize, 0) else 1;
    var is_const = false;
    if (!is_static) {
        const self_param = if (fn_info.param_types.len == 0)
            @compileError(std.fmt.comptimePrint(
                "Method '{s}' must take a self parameter of type '*{s}' or '*const {s}' as its first " ++
                    "argument; mark it '.is_static = true' when it has no self parameter.",
                .{ name, @typeName(T), @typeName(T) },
            ))
        else
            fn_info.param_types[0] orelse @compileError(std.fmt.comptimePrint(
                "Method '{s}' self parameter has no concrete type; a generic method is not supported.",
                .{name},
            ));
        is_const = reflect.ptrConstness(T, self_param) orelse @compileError(std.fmt.comptimePrint(
            "Method '{s}' first parameter must be '*{s}' or '*const {s}'; found: {s}.",
            .{ name, @typeName(T), @typeName(T), @typeName(self_param) },
        ));
    } else if (fn_info.param_types.len != 0) {
        const first = fn_info.param_types[0] orelse @compileError(std.fmt.comptimePrint(
            "Method '{s}' argument 0 has no concrete type; a generic method is not supported.",
            .{name},
        ));
        if (reflect.ptrConstness(T, first) != null) @compileError(std.fmt.comptimePrint(
            "Method '{s}' is marked '.is_static = true' but takes a self parameter; remove the parameter " ++
                "or the flag.",
            .{name},
        ));
    }

    inline for (fn_info.param_types[engine_offset..], 0..) |maybe_param, index| {
        const Param = maybe_param orelse @compileError(std.fmt.comptimePrint(
            "Method '{s}' argument {d} has no concrete type; a generic method is not supported.",
            .{ name, index },
        ));
        const context = comptime std.fmt.comptimePrint(
            "Method '{s}' argument {d}",
            .{ name, index },
        );
        call.checkEngineArgument(Param, context, .method);
    }

    return .{
        .is_const = is_const,
        .arg_count = fn_info.param_types.len - engine_offset,
    };
}

/// The explicit `.arg_names` tuple as a comptime slice.
fn argNames(comptime arg_names: anytype) []const [:0]const u8 {
    var names: [arg_names.len][:0]const u8 = undefined;
    inline for (arg_names, 0..) |arg_name, index| names[index] = arg_name;
    const out = names;
    return &out;
}

fn checkDuplicateNames(comptime T: type, comptime entries: []const type) void {
    for (entries, 0..) |Entry, i| {
        for (entries[i + 1 ..]) |Other| {
            if (std.mem.eql(u8, Entry.name, Other.name)) @compileError(std.fmt.comptimePrint(
                "Class '{s}' declares method '{s}' twice. Rename one Method marker.",
                .{ @typeName(T), Entry.name },
            ));
        }
    }
}

const option_keys = std.StaticStringMap(void).initComptime(.{
    .{ "name", {} },
    .{ "arg_names", {} },
    .{ "is_static", {} },
    .{ "result", {} },
});

const std = @import("std");

const naming = @import("naming");

const call = @import("../call.zig");
const conversion = @import("../conversion.zig");
const reflect = @import("../reflect/reflect.zig");
const marker_kind = @import("marker.zig");
const method_result = @import("method_result.zig");
