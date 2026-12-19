//! Stage-neutral verifier vocabulary shared by lowered and plan verification.
//! Holds the neutral error codes and the checks that need no plan types.

pub const Error = error{
    ScalarFactMismatch,

    SemanticIdOutOfBounds,

    SemanticTableMismatch,

    EmptyFact,

    IndexOutOfBounds,

    FactDisagreement,

    DefaultOrderMismatch,

    UnsupportedVarargDefault,

    UnsupportedVirtualDefault,
};

pub fn report(comptime fmt: []const u8, args: anytype) void {
    diagnostics.note(fmt, args);
}

pub const VerifyFailure = error{
    PlanInvariant,
};

pub fn fail(comptime fmt: []const u8, args: anytype) VerifyFailure {
    report(fmt, args);
    return error.PlanInvariant;
}

pub fn beginBundle(bundle: *Diagnostics) void {
    diagnostics.beginBundle(bundle);
}

pub fn endBundle() void {
    diagnostics.endBundle();
}

pub fn verifySemanticTable(semantic: *const SemanticTypes) Error!void {
    var index: usize = 0;
    while (index < semantic.len()) : (index += 1) {
        const id: SemanticTypeId = @fromBackingInt(@intCast(index));
        const canonical = semantic.ref(id);
        const found = semantic.lookup(canonical) orelse {
            report("semantic type {d} is unreachable from its own reference", .{index});
            return error.SemanticTableMismatch;
        };
        if (found != id) {
            report("semantic type {d} resolves back to id {d}", .{ index, @backingInt(found) });
            return error.SemanticTableMismatch;
        }
    }
}

pub fn verifySemanticId(semantic: *const SemanticTypes, id: SemanticTypeId) Error!void {
    const index: usize = @intCast(@backingInt(id));
    if (index >= semantic.len()) {
        report("semantic type id {d} is out of bounds; the table has {d} entries", .{ index, semantic.len() });
        return error.SemanticIdOutOfBounds;
    }
}

pub fn verifySemanticScalar(
    semantic: *const SemanticTypes,
    id: SemanticTypeId,
    scalar: ?abi.Scalar,
) Error!void {
    try verifySemanticId(semantic, id);
    const scalar_value = scalar orelse return;
    const family = semantic.ref(id).primitive() orelse {
        report("semantic type {d}: scalar fact on a reference that is not int/float/bool", .{@backingInt(id)});
        return error.ScalarFactMismatch;
    };
    if (!scalarMatchesFamily(family, scalar_value)) {
        report(
            "semantic type {d}: scalar slot {s} does not match the {s} reference",
            .{ @backingInt(id), @tagName(scalar_value.slot), @tagName(family) },
        );
        return error.ScalarFactMismatch;
    }
}

pub fn scalarMatchesFamily(family: type_ref.Primitive, value: abi.Scalar) bool {
    return switch (family) {
        .integer => switch (value.slot) {
            .int64, .uint64 => abi.isIntegerSpelling(value.public_type),
            else => false,
        },
        .boolean => value.slot == .bool8 and std.mem.eql(u8, value.public_type, "bool"),
        .float => value.slot == .float64 and abi.isFloatSpelling(value.public_type),
    };
}

pub fn verifyNonEmpty(label: []const u8, text: []const u8) Error!void {
    if (text.len != 0) return;
    report("closed plan fact `{s}` is empty", .{label});
    return error.EmptyFact;
}

pub fn verifyOptionalNonEmpty(label: []const u8, text: ?[]const u8) Error!void {
    const value = text orelse return;
    return verifyNonEmpty(label, value);
}

pub fn verifyDefaultOrderFor(comptime T: type, owner: []const u8, arguments: []const T) Error!void {
    comptime {
        if (!@hasDecl(T, "hasDefault")) {
            @compileError(std.fmt.comptimePrint("{s} must declare hasDefault() for verifyDefaultOrderFor", .{@typeName(T)}));
        }
        const has_default = switch (@typeInfo(@TypeOf(T.hasDefault))) {
            .@"fn" => |info| info,
            else => @compileError(std.fmt.comptimePrint("{s}.hasDefault must be a function, not {s}", .{
                @typeName(T),
                @typeName(@TypeOf(T.hasDefault)),
            })),
        };
        if (has_default.param_types.len != 1) {
            @compileError(std.fmt.comptimePrint("{s}.hasDefault must take one parameter", .{@typeName(T)}));
        }
        const param_type = has_default.param_types[0] orelse
            @compileError(std.fmt.comptimePrint("{s}.hasDefault parameter must be concrete", .{@typeName(T)}));
        if (param_type != T) {
            @compileError(std.fmt.comptimePrint("{s}.hasDefault must take {s}, not {s}", .{
                @typeName(T),
                @typeName(T),
                @typeName(param_type),
            }));
        }
        const return_type = has_default.return_type orelse
            @compileError(std.fmt.comptimePrint("{s}.hasDefault must return bool", .{@typeName(T)}));
        if (return_type != bool) {
            @compileError(std.fmt.comptimePrint("{s}.hasDefault must return bool, not {s}", .{
                @typeName(T),
                @typeName(return_type),
            }));
        }
        if (!@hasField(T, "name")) {
            @compileError(std.fmt.comptimePrint("{s} must carry a `name` field for verifyDefaultOrderFor", .{@typeName(T)}));
        }
        if (@FieldType(T, "name") != []const u8) {
            @compileError(std.fmt.comptimePrint("{s}.name must be []const u8", .{@typeName(T)}));
        }
    }
    var saw_default = false;
    for (arguments) |argument| {
        if (argument.hasDefault()) {
            saw_default = true;
        } else if (saw_default) {
            report("closed plan fact `{s}`: required argument {s} follows a defaulted one", .{ owner, argument.name });
            return error.DefaultOrderMismatch;
        }
    }
}

pub fn verifyAncestryShape(
    class_name: []const u8,
    ancestors: []const []const u8,
    template_ancestry: []const []const u8,
    inherits: ?[]const u8,
) Error!void {
    for (ancestors) |ancestor| try verifyNonEmpty("class ancestor", ancestor);
    for (template_ancestry) |ancestor| try verifyNonEmpty("class template ancestor", ancestor);

    if (ancestors.len == 0) {
        if (inherits != null) {
            report("root class {s} carries an inheritance fact", .{class_name});
            return error.FactDisagreement;
        }
        if (template_ancestry.len != 1 or !std.mem.eql(u8, template_ancestry[0], class_name)) {
            report("root class {s}: template ancestry is not just the class", .{class_name});
            return error.FactDisagreement;
        }
        return;
    }

    const first = inherits orelse {
        report("derived class {s} is missing its inherited name", .{class_name});
        return error.EmptyFact;
    };
    if (!std.mem.eql(u8, first, ancestors[0])) {
        report(
            "class {s}: inherits `{s}` but the first ancestor is `{s}`",
            .{ class_name, first, ancestors[0] },
        );
        return error.FactDisagreement;
    }
    if (template_ancestry.len != ancestors.len + 1) {
        report(
            "class {s}: template ancestry has {d} entries for {d} ancestors",
            .{ class_name, template_ancestry.len, ancestors.len },
        );
        return error.FactDisagreement;
    }
    if (!std.mem.eql(u8, template_ancestry[0], class_name)) {
        report("class {s}: template ancestry does not begin at the class", .{class_name});
        return error.FactDisagreement;
    }
    for (ancestors, template_ancestry[1..]) |ancestor, template_ancestor| {
        if (!std.mem.eql(u8, ancestor, template_ancestor)) {
            report("class {s}: template ancestry disagrees at `{s}`", .{ class_name, ancestor });
            return error.FactDisagreement;
        }
    }
}

const std = @import("std");

const diagnostics = @import("../../diagnostics.zig");
const abi = @import("../abi.zig");
const semantic_types = @import("../types/semantic.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const SemanticTypes = semantic_types.SemanticTypes;
const type_ref = @import("../types/ref.zig");

pub const Diagnostics = diagnostics.Collector;
