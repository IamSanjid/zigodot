fn FunctionTOf(comptime Of: type, comptime function: @EnumLiteral()) type {
    const function_name = @tagName(function);
    if (!@hasDecl(Of, function_name)) {
        @compileError("'" ++ function_name ++ "' method not found in '" ++ @typeName(Of) ++ "' binding type");
    }

    const FunctionT = @TypeOf(@field(Of, function_name));
    if (!meta.isFn(@field(Of, function_name))) {
        @compileError("'" ++ function_name ++ "' is not a function in '" ++ @typeName(Of) ++ "' binding type");
    }
    return FunctionT;
}

pub fn FunctionOf(comptime Of: type, comptime function: @EnumLiteral()) FunctionTOf(Of, function) {
    return @field(Of, @tagName(function));
}

/// Function type of a function type or function value.
fn FunctionType(comptime function: anytype) type {
    const T = @TypeOf(function);
    const FnT: type = if (T == type) function else T;
    if (@typeInfo(FnT) != .@"fn") {
        @compileError("Expected a function, found: " ++ @typeName(FnT));
    }
    return FnT;
}

pub fn FunctionReturnType(comptime function: anytype) type {
    return @typeInfo(FunctionType(function)).@"fn".return_type orelse void;
}

pub fn FunctionArgsAsTuple(comptime function: anytype) type {
    return std.meta.ArgsTuple(FunctionType(function));
}

/// Tuple of `function`'s argument types after the first `n` parameters.
pub fn FunctionArgsAsTupleSkip(comptime n: usize, function: anytype) type {
    const Args = FunctionArgsAsTuple(function);
    const args = @typeInfo(Args).@"struct".field_types;
    if (args.len <= n) return @Tuple(&[_]type{});
    var rest: [args.len - n]type = undefined;
    for (args[n..], 0..) |arg, i| rest[i] = arg;
    return @Tuple(&rest);
}

const std = @import("std");

const meta = @import("meta.zig");
