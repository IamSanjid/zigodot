pub const Error = common_verify.Error || error{
    TypeIdOutOfBounds,

    TypeUseFactMismatch,

    PrimitiveTypeUseMismatch,

    DeclarationMismatch,

    PlanCoverageMismatch,
};

pub const VerifyFailure = common_verify.VerifyFailure || error{
    AncestorIndexOutOfBounds,
};

pub fn verifyTypeId(pool: *const TypePool, id: TypeId) Error!void {
    const index: usize = @intCast(@backingInt(id));
    if (index >= pool.len()) {
        common_verify.report("plan type id {d} is out of bounds; the type pool has {d} entries", .{ index, pool.len() });
        return error.TypeIdOutOfBounds;
    }
}

pub fn verifyTypeUse(pool: *const TypePool, type_use: TypeUse) Error!void {
    const id: TypeId = type_use.type_id;
    try verifyTypeId(pool, id);

    const resolved = pool.resolved(id);
    const is_enum: bool = type_use.is_enum;
    const is_bitfield: bool = type_use.is_bitfield;
    const bitfield_bits: u8 = type_use.bitfield_bits;
    const scalar: ?abi.Scalar = type_use.scalar;

    switch (resolved.ref) {
        .enum_ref => |enum_info| {
            const index: usize = @intCast(@backingInt(id));
            if (!is_enum) {
                common_verify.report("plan type use {d} (`{s}`): enum reference has is_enum = false", .{ index, resolved.zig });
                return error.TypeUseFactMismatch;
            }
            if (is_bitfield != enum_info.bitfield) {
                common_verify.report(
                    "plan type use {d} (`{s}`): is_bitfield = {}, resolved reference says {}",
                    .{ index, resolved.zig, is_bitfield, enum_info.bitfield },
                );
                return error.TypeUseFactMismatch;
            }
            if (bitfield_bits != enum_info.bitfield_bits) {
                common_verify.report(
                    "plan type use {d} (`{s}`): bitfield_bits = {d}, resolved reference says {d}",
                    .{ index, resolved.zig, bitfield_bits, enum_info.bitfield_bits },
                );
                return error.TypeUseFactMismatch;
            }
            if (scalar != null) {
                common_verify.report("plan type use {d} (`{s}`): enum reference cannot carry a scalar fact", .{ index, resolved.zig });
                return error.ScalarFactMismatch;
            }
        },
        else => {
            const index: usize = @intCast(@backingInt(id));
            if (is_enum) {
                common_verify.report("plan type use {d} (`{s}`): non-enum reference has is_enum = true", .{ index, resolved.zig });
                return error.TypeUseFactMismatch;
            }
            if (is_bitfield) {
                common_verify.report("plan type use {d} (`{s}`): non-enum reference has is_bitfield = true", .{ index, resolved.zig });
                return error.TypeUseFactMismatch;
            }
            if (scalar) |scalar_value| {
                const family = resolved.ref.primitive() orelse {
                    common_verify.report(
                        "plan type use {d} (`{s}`): scalar fact on a reference that is not int/float/bool",
                        .{ index, resolved.zig },
                    );
                    return error.ScalarFactMismatch;
                };
                if (!common_verify.scalarMatchesFamily(family, scalar_value)) {
                    common_verify.report(
                        "plan type use {d} (`{s}`): scalar slot {s} / public type `{s}` does not match the {s} reference",
                        .{ index, resolved.zig, @tagName(scalar_value.slot), scalar_value.public_type, @tagName(family) },
                    );
                    return error.ScalarFactMismatch;
                }
            } else if (resolved.ref.primitive()) |family| {
                if (!spellingMatchesFamily(family, resolved.zig)) {
                    common_verify.report(
                        "plan type use {d}: {s} reference renders `{s}`, not a {s} scalar spelling",
                        .{ index, @tagName(family), resolved.zig, @tagName(family) },
                    );
                    return error.PrimitiveTypeUseMismatch;
                }
            }
        },
    }
}

pub fn verifyScalarTypeUse(pool: *const TypePool, type_use: TypeUse) Error!void {
    try verifyTypeUse(pool, type_use);
    if (type_use.scalar != null) return;

    const resolved = pool.resolved(type_use.type_id);
    if (resolved.ref.primitive() != null) {
        common_verify.report(
            "plan type use {d} (`{s}`): primitive reference is missing its ptrcall scalar fact",
            .{ @backingInt(type_use.type_id), resolved.zig },
        );
        return error.PrimitiveTypeUseMismatch;
    }
}

pub fn expectCount(label: []const u8, actual: usize, expected: usize) Error!void {
    if (actual == expected) return;
    common_verify.report("plan coverage mismatch: {s}: planned {d}, schema declares {d}", .{ label, actual, expected });
    return error.PlanCoverageMismatch;
}

fn spellingMatchesFamily(family: type_ref.Primitive, zig: []const u8) bool {
    return switch (family) {
        .integer => abi.isIntegerSpelling(zig),
        .boolean => std.mem.eql(u8, zig, "bool"),
        .float => abi.isFloatSpelling(zig),
    };
}

pub const StructureError = Error;

pub fn verifyProjectedTypeUse(
    pool: *const TypePool,
    type_use: TypeUse,
    require_semantic: bool,
    require_scalar: bool,
) StructureError!void {
    if (require_scalar) {
        try verifyScalarTypeUse(pool, type_use);
    } else {
        try verifyTypeUse(pool, type_use);
    }
    const semantic_id: ?SemanticTypeId = type_use.semantic_id;
    const id = semantic_id orelse {
        if (!require_semantic) return;
        common_verify.report("plan type use {d}: closed surface is missing its semantic type id", .{@backingInt(type_use.type_id)});
        return error.EmptyFact;
    };
    try common_verify.verifySemanticId(&pool.semantic, id);
    const projected = pool.resolved(type_use.type_id);
    if (!type_ref.eql(pool.semantic.ref(id), projected.ref)) {
        common_verify.report(
            "plan type use {d}: projected reference disagrees with semantic type {d}",
            .{ @backingInt(type_use.type_id), @backingInt(id) },
        );
        return error.FactDisagreement;
    }
}

pub fn verifyBuiltinMemberType(pool: *const TypePool, member: Member) StructureError!void {
    const type_id: ?TypeId = member.type_id;
    const semantic_id: ?SemanticTypeId = member.semantic_id;
    if (type_id == null) {
        if (semantic_id != null) {
            common_verify.report("builtin layout member `{s}`: scalar member carries a semantic type id", .{member.name});
            return error.FactDisagreement;
        }
        return;
    }
    try verifyTypeId(pool, type_id.?);
    const id = semantic_id orelse {
        common_verify.report("builtin layout member `{s}`: declared-builtin member is missing its semantic type id", .{member.name});
        return error.EmptyFact;
    };
    try common_verify.verifySemanticId(&pool.semantic, id);
    if (!type_ref.eql(pool.semantic.ref(id), pool.resolved(type_id.?).ref)) {
        common_verify.report(
            "builtin layout member `{s}`: projected reference disagrees with semantic type {d}",
            .{ member.name, @backingInt(id) },
        );
        return error.FactDisagreement;
    }
}

pub fn verifyInlineDefaultLiteral(
    value: []const u8,
    inline_default: bool,
    inline_zig: ?[]const u8,
) StructureError!void {
    if (!inline_default) {
        if (inline_zig != null) {
            common_verify.report("planned default `{s}`: optional field carries an inline literal", .{value});
            return error.FactDisagreement;
        }
        return;
    }
    const rendered = inline_zig orelse {
        common_verify.report("planned default `{s}`: inline field is missing its rendered literal", .{value});
        return error.EmptyFact;
    };
    if (rendered.len == 0) {
        common_verify.report("planned default `{s}`: rendered inline literal is empty", .{value});
        return error.EmptyFact;
    }
}

pub fn verifyDefaultFacts(
    raw_type: []const u8,
    parsed: ?defaults.ParsedDefault,
    declared: []const u8,
    inline_default: bool,
    comptime owner_fmt: []const u8,
    owner_args: anytype,
    comptime facts_target: []const u8,
) VerifyFailure!void {
    if (!defaults.factsMatchDeclaration(raw_type, parsed, declared)) {
        return common_verify.fail(
            owner_fmt ++ ": parsed default facts do not belong to " ++ facts_target ++ " `{s}`",
            owner_args ++ .{declared},
        );
    }
    const expected_inline = defaults.inlineEligible(parsed);
    if (inline_default != expected_inline) {
        return common_verify.fail(
            owner_fmt ++ ": inline_default is {}, shared policy says {}",
            owner_args ++ .{ inline_default, expected_inline },
        );
    }
}

pub fn verifyClassArgumentNames(
    class_name: []const u8,
    member_name: []const u8,
    name: []const u8,
    planned_zig_name: ?[]const u8,
    planned_member_name: ?[]const u8,
    planned_actual_name: ?[]const u8,
) StructureError!void {
    if (planned_zig_name) |zig_name| {
        var zig_buffer: [512]u8 = undefined;
        var zig_fixed: Io.Writer = .fixed(&zig_buffer);
        names.writeArgName(&zig_fixed, name, 0) catch {
            common_verify.report("class {s} {s} argument {s}: zig_name exceeds the verifier buffer", .{ class_name, member_name, name });
            return error.FactDisagreement;
        };
        if (!std.mem.eql(u8, zig_name, zig_fixed.buffered())) {
            common_verify.report(
                "class {s} {s} argument {s}: planned zig_name `{s}`, shared naming policy spells `{s}`",
                .{ class_name, member_name, name, zig_name, zig_fixed.buffered() },
            );
            return error.FactDisagreement;
        }
    }
    if (planned_member_name) |argument_member_name| {
        var member_buffer: [512]u8 = undefined;
        var member_fixed: Io.Writer = .fixed(&member_buffer);
        names.writeMemberIdent(&member_fixed, name) catch {
            common_verify.report("class {s} {s} argument {s}: member_name exceeds the verifier buffer", .{ class_name, member_name, name });
            return error.FactDisagreement;
        };
        if (!std.mem.eql(u8, argument_member_name, member_fixed.buffered())) {
            common_verify.report(
                "class {s} {s} argument {s}: planned member_name `{s}`, shared naming policy spells `{s}`",
                .{ class_name, member_name, name, argument_member_name, member_fixed.buffered() },
            );
            return error.FactDisagreement;
        }
    }
    if (planned_actual_name) |actual_name| {
        var actual_buffer: [512]u8 = undefined;
        var actual_fixed: Io.Writer = .fixed(&actual_buffer);
        names.writePrefixedIdent(&actual_fixed, "actual_", name) catch {
            common_verify.report("class {s} {s} argument {s}: actual_name exceeds the verifier buffer", .{ class_name, member_name, name });
            return error.FactDisagreement;
        };
        if (!std.mem.eql(u8, actual_name, actual_fixed.buffered())) {
            common_verify.report(
                "class {s} {s} argument {s}: planned actual_name `{s}`, shared naming policy spells `{s}`",
                .{ class_name, member_name, name, actual_name, actual_fixed.buffered() },
            );
            return error.FactDisagreement;
        }
    }
}

fn internTestType(pool: *TypePool, ref: TypeRef, zig: []const u8) !TypeId {
    return pool.intern(.{ .ref = ref, .zig = zig });
}

fn makeMember(type_id: ?TypeId, semantic_id: ?SemanticTypeId) Member {
    return .{
        .name = "value",
        .offset = 0,
        .member_type = .{ .builtin = "Vector3" },
        .type_id = type_id,
        .semantic_id = semantic_id,
    };
}

test "verifyTypeId checks bounds" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var pool: TypePool = .init(arena_state.allocator());

    const builtin_id = try internTestType(&pool, .{ .builtin = "Vector2" }, "builtins.Vector2");
    const enum_id = try internTestType(&pool, .{ .enum_ref = .{ .name = "Error" } }, "enums.Error");
    const class_id = try internTestType(&pool, .{ .class_ptr = .{ .name = "Node", .nullable = true } }, "?*Node");

    try verifyTypeId(&pool, builtin_id);
    try verifyTypeId(&pool, enum_id);
    try verifyTypeId(&pool, class_id);

    const out_of_bounds: TypeId = @fromBackingInt(99);
    try std.testing.expectError(error.TypeIdOutOfBounds, verifyTypeId(&pool, out_of_bounds));
}

test "verifyBuiltinMemberType requires id/ref agreement and scalar nullability" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var pool: TypePool = .init(arena_state.allocator());

    const vector3_id = try internTestType(&pool, .{ .builtin = "Vector3" }, "Vector3");
    const vector3_semantic = try pool.semantic.intern(.{ .builtin = "Vector3" });
    try verifyBuiltinMemberType(&pool, makeMember(vector3_id, vector3_semantic));
    try verifyBuiltinMemberType(&pool, makeMember(null, null));
    try std.testing.expectError(
        error.EmptyFact,
        verifyBuiltinMemberType(&pool, makeMember(vector3_id, null)),
    );
    try std.testing.expectError(
        error.FactDisagreement,
        verifyBuiltinMemberType(&pool, makeMember(null, vector3_semantic)),
    );
    const vector2_semantic = try pool.semantic.intern(.{ .builtin = "Vector2" });
    try std.testing.expectError(
        error.FactDisagreement,
        verifyBuiltinMemberType(&pool, makeMember(vector3_id, vector2_semantic)),
    );
}

test "verifyTypeUse requires the enum facts to match the reference" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var pool: TypePool = .init(arena_state.allocator());

    const mask_id = try internTestType(
        &pool,
        .{ .enum_ref = .{ .name = "MouseButtonMask", .bitfield = true, .bitfield_bits = 64 } },
        "enums.MouseButtonMask",
    );
    try verifyTypeUse(&pool, TypeUse{ .type_id = mask_id, .is_enum = true, .is_bitfield = true, .bitfield_bits = 64 });
    try std.testing.expectError(
        error.TypeUseFactMismatch,
        verifyTypeUse(&pool, TypeUse{ .type_id = mask_id }),
    );
    try std.testing.expectError(
        error.TypeUseFactMismatch,
        verifyTypeUse(&pool, TypeUse{ .type_id = mask_id, .is_enum = true, .bitfield_bits = 64 }),
    );
    try std.testing.expectError(
        error.TypeUseFactMismatch,
        verifyTypeUse(&pool, TypeUse{ .type_id = mask_id, .is_enum = true, .is_bitfield = true, .bitfield_bits = 32 }),
    );
    try std.testing.expectError(
        error.ScalarFactMismatch,
        verifyTypeUse(&pool, TypeUse{
            .type_id = mask_id,
            .is_enum = true,
            .is_bitfield = true,
            .bitfield_bits = 64,
            .scalar = .{ .slot = .int64, .public_type = "i64" },
        }),
    );
}

test "verifyTypeUse accepts scalar facts on int/float/bool references only" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var pool: TypePool = .init(arena_state.allocator());

    const int_id = try internTestType(&pool, .integer, "i64");
    const bool_id = try internTestType(&pool, .boolean, "bool");
    const float_id = try internTestType(&pool, .floatValue, "f32");
    const builtin_id = try internTestType(&pool, .{ .builtin = "Vector2" }, "builtins.Vector2");
    try verifyTypeUse(&pool, TypeUse{ .type_id = int_id, .scalar = .{ .slot = .int64, .public_type = "i32" } });
    try verifyTypeUse(&pool, TypeUse{ .type_id = bool_id, .scalar = .{ .slot = .bool8, .public_type = "bool" } });

    try verifyTypeUse(&pool, TypeUse{ .type_id = float_id, .scalar = .{ .slot = .float64, .public_type = "f64" } });

    try std.testing.expectError(
        error.ScalarFactMismatch,
        verifyTypeUse(&pool, TypeUse{ .type_id = int_id, .scalar = .{ .slot = .bool8, .public_type = "bool" } }),
    );
    try std.testing.expectError(
        error.ScalarFactMismatch,
        verifyTypeUse(&pool, TypeUse{ .type_id = builtin_id, .scalar = .{ .slot = .int64, .public_type = "i64" } }),
    );
}

test "verifyTypeUse checks scalar-free primitive spellings and scalar-carrying policy" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var pool: TypePool = .init(arena_state.allocator());

    const int_id = try internTestType(&pool, .integer, "i64");
    const broken_float_id = try internTestType(&pool, .floatValue, "builtins.Vector2");
    try verifyTypeUse(&pool, TypeUse{ .type_id = int_id });
    try std.testing.expectError(
        error.PrimitiveTypeUseMismatch,
        verifyTypeUse(&pool, TypeUse{ .type_id = broken_float_id }),
    );

    try std.testing.expectError(
        error.PrimitiveTypeUseMismatch,
        verifyScalarTypeUse(&pool, TypeUse{ .type_id = int_id }),
    );
    try verifyScalarTypeUse(&pool, TypeUse{ .type_id = int_id, .scalar = .{ .slot = .int64, .public_type = "i64" } });
}

test "verifyDefaultFacts checks parsed facts and inline eligibility" {
    const parsed = defaults.parseDefault("int", "0");
    try verifyDefaultFacts("int", parsed, "0", true, "{s} argument {s}", .{ "owner", "arg" }, "declaration");
    try std.testing.expectError(
        error.PlanInvariant,
        verifyDefaultFacts("int", defaults.parseDefault("int", "1"), "0", true, "{s} argument {s}", .{ "owner", "arg" }, "declaration"),
    );
    try std.testing.expectError(
        error.PlanInvariant,
        verifyDefaultFacts("int", parsed, "0", false, "{s} argument {s}", .{ "owner", "arg" }, "declaration"),
    );
}

test "expectCount reports exact-coverage mismatches" {
    try expectCount("builtins", 38, 38);
    try std.testing.expectError(error.PlanCoverageMismatch, expectCount("builtins", 37, 38));
}

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

const abi = @import("../abi.zig");
const defaults = @import("../defaults.zig");
const names = @import("../names.zig");
const plan = @import("../plan.zig");
const Member = plan.Member;
const TypeUse = plan.TypeUse;
const semantic_types = @import("../types/semantic.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const type_pool = @import("../types/pool.zig");
const TypeId = type_pool.TypeId;
const TypePool = type_pool.TypePool;
const type_ref = @import("../types/ref.zig");
const TypeRef = type_ref.TypeRef;
const common_verify = @import("common.zig");
