pub fn HeldType(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .pointer => |info| info.child,
        else => T,
    };
}

/// Element type of a slice or array type.
pub fn ElementType(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .pointer => |info| if (info.size == .slice)
            info.child
        else
            @compileError(std.fmt.comptimePrint("{s} must be a slice or array type", .{@typeName(T)})),
        .array => |info| info.child,
        else => @compileError(std.fmt.comptimePrint("{s} must be a slice or array type", .{@typeName(T)})),
    };
}

/// `fields` are the field names the held type must carry.
pub fn requireFields(comptime T: type, comptime fields: anytype) void {
    const held = HeldType(T);
    inline for (fields) |field| {
        if (!@hasField(held, field)) {
            @compileError(std.fmt.comptimePrint("{s} is missing field `{s}`", .{ @typeName(T), field }));
        }
    }
}

pub fn requireFieldType(
    comptime T: type,
    comptime field: []const u8,
    comptime Expected: type,
) void {
    const held = HeldType(T);
    comptime {
        if (!@hasField(held, field)) {
            @compileError(std.fmt.comptimePrint("{s} is missing field `{s}`", .{ @typeName(T), field }));
        }
        if (@FieldType(held, field) != Expected) {
            @compileError(std.fmt.comptimePrint("{s} field `{s}` must be {s}, not {s}", .{
                @typeName(T),
                field,
                @typeName(Expected),
                @typeName(@FieldType(held, field)),
            }));
        }
    }
}

/// `params` are the expected parameter types in order; the return must be `!ReturnPayload`.
pub fn requireFnShape(
    comptime T: type,
    comptime name: []const u8,
    comptime ReturnPayload: type,
    comptime params: anytype,
) void {
    comptime {
        switch (@typeInfo(HeldType(T))) {
            .@"fn" => |info| {
                if (info.is_generic or info.attrs.varargs or info.attrs.@"callconv" != .auto) {
                    @compileError(std.fmt.comptimePrint("{s} hook `{s}` must be a plain function returning !{s}", .{
                        @typeName(T),
                        name,
                        @typeName(ReturnPayload),
                    }));
                }
                if (info.param_types.len != params.len) {
                    @compileError(std.fmt.comptimePrint("{s} hook `{s}` must take {d} parameters, not {d}", .{
                        @typeName(T),
                        name,
                        params.len,
                        info.param_types.len,
                    }));
                }
                for (params, 0..) |expected_param, index| {
                    const actual_param = info.param_types[index] orelse
                        @compileError(std.fmt.comptimePrint("{s} hook `{s}` parameter {d} must be concrete", .{
                            @typeName(T),
                            name,
                            index,
                        }));
                    if (actual_param != expected_param) {
                        @compileError(std.fmt.comptimePrint("{s} hook `{s}` parameter {d} must be {s}, not {s}", .{
                            @typeName(T),
                            name,
                            index,
                            @typeName(expected_param),
                            @typeName(actual_param),
                        }));
                    }
                }
                const return_type = info.return_type orelse
                    @compileError(std.fmt.comptimePrint("{s} hook `{s}` must return !{s}", .{
                        @typeName(T),
                        name,
                        @typeName(ReturnPayload),
                    }));
                if (@typeInfo(return_type) != .error_union or @typeInfo(return_type).error_union.payload != ReturnPayload) {
                    @compileError(std.fmt.comptimePrint("{s} hook `{s}` must return !{s}, not {s}", .{
                        @typeName(T),
                        name,
                        @typeName(ReturnPayload),
                        @typeName(return_type),
                    }));
                }
            },
            else => @compileError(std.fmt.comptimePrint("{s} hook `{s}` must be a function, not {s}", .{
                @typeName(T),
                name,
                @typeName(T),
            })),
        }
    }
}

const std = @import("std");
