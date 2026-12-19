//! Projection of lowered type uses to pool-addressed types for a backend file scope.

pub const ProjectedTypeUse = struct {
    type_id: TypeId,

    semantic_id: SemanticTypeId,

    scalar: ?abi.Scalar = null,

    is_enum: bool = false,

    is_bitfield: bool = false,

    bitfield_bits: u8 = 32,
};

pub fn internBuiltinMemberType(
    types: *TypePool,
    resolver: *TypeResolver,
    scope: type_resolver.Scope,
    member: BuiltinMember,
) !?TypeId {
    const name = switch (member.type) {
        .builtin => |name| name,
        else => return null,
    };
    if (!resolver.isBuiltin(name)) return unresolvedBuiltinMember(member);
    const resolved = resolver.resolveFor(name, .argument, scope) catch |err| {
        diagnostics.note("Builtin member meta `{s}` is not a declared builtin", .{member.meta});
        return err;
    };
    if (resolved.ref.builtinName() == null) return unresolvedBuiltinMember(member);
    try verifyProjectionSemantics(&types.semantic, member.semantic_id, resolved.ref);
    return try types.intern(resolved);
}

fn unresolvedBuiltinMember(member: BuiltinMember) error{UnresolvedBuiltinMember} {
    diagnostics.note("Builtin member meta `{s}` is not a declared builtin", .{member.meta});
    return error.UnresolvedBuiltinMember;
}

pub fn projectBuiltinTypeUse(
    types: *TypePool,
    resolver: *TypeResolver,
    scope: type_resolver.Scope,
    use: BuiltinTypeUse,
) !ProjectedTypeUse {
    return projectClassTypeUse(types, resolver, scope, use.raw, use.position, use.semantic_id);
}

pub fn projectUtilityTypeUse(
    types: *TypePool,
    resolver: *TypeResolver,
    use: TypeUse,
) !ProjectedTypeUse {
    var resolved = try resolver.resolveFor(use.raw, use.position, .utility_file);
    if (use.scalar) |scalar_value| resolved.zig = scalar_value.public_type;
    try verifyProjectionSemantics(&types.semantic, use.semantic_id, resolved.ref);

    var projected: ProjectedTypeUse = .{
        .type_id = try types.intern(resolved),
        .semantic_id = use.semantic_id,
        .scalar = use.scalar,
    };
    switch (types.semantic.ref(use.semantic_id)) {
        .enum_ref => |info| {
            projected.is_enum = true;
            projected.is_bitfield = info.bitfield;
            projected.bitfield_bits = info.bitfield_bits;
        },
        else => {},
    }
    return projected;
}

pub fn projectClassTypeUse(
    types: *TypePool,
    resolver: *TypeResolver,
    scope: type_resolver.Scope,
    raw: []const u8,
    position: TypePosition,
    semantic_id: SemanticTypeId,
) !ProjectedTypeUse {
    const resolved = try resolver.resolveFor(raw, position, scope);
    try verifyProjectionSemantics(&types.semantic, semantic_id, resolved.ref);
    var projected: ProjectedTypeUse = .{
        .type_id = try types.intern(resolved),
        .semantic_id = semantic_id,
    };
    switch (types.semantic.ref(semantic_id)) {
        .enum_ref => |info| {
            projected.is_enum = true;
            projected.is_bitfield = info.bitfield;
            projected.bitfield_bits = info.bitfield_bits;
        },
        else => {},
    }
    return projected;
}

fn verifyProjectionSemantics(
    semantic: *const SemanticTypes,
    expected: ?SemanticTypeId,
    resolved: TypeRef,
) !void {
    const id = expected orelse return;
    if (!type_ref.eql(semantic.ref(id), resolved)) {
        diagnostics.note("projected type does not match its lowered semantic type id", .{});
        return error.SemanticProjectionMismatch;
    }
}

test "builtin member types project per backend spelling scope" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var types: TypePool = .init(arena);

    var resolver = try TypeResolver.init(
        arena,
        .{},
        "f64",
        &.{ "Vector2", "Vector2i", "Vector3", "Vector4", "Basis" },
    );

    const Case = struct {
        meta: []const u8,
        builtin_file: ?[]const u8,
        utility_file: ?[]const u8,
    };
    const cases = [_]Case{
        .{ .meta = "float", .builtin_file = null, .utility_file = null },
        .{ .meta = "double", .builtin_file = null, .utility_file = null },
        .{ .meta = "int32", .builtin_file = null, .utility_file = null },
        .{ .meta = "int64", .builtin_file = null, .utility_file = null },
        .{ .meta = "bool", .builtin_file = null, .utility_file = null },
        .{ .meta = "Vector2", .builtin_file = "Vector2", .utility_file = "builtins.Vector2" },
        .{ .meta = "Vector3", .builtin_file = "Vector3", .utility_file = "builtins.Vector3" },
        .{ .meta = "Basis", .builtin_file = "Basis", .utility_file = "builtins.Basis" },
    };
    for (cases) |case| {
        const semantic_id: ?SemanticTypeId = if (case.builtin_file == null)
            null
        else
            try types.semantic.intern(.{ .builtin = case.meta });
        const member: BuiltinMember = .{
            .name = "value",
            .offset = 0,
            .meta = case.meta,
            .type = primitive_table.builtinMemberType(case.meta),
            .semantic_id = semantic_id,
        };
        if (case.builtin_file) |expected| {
            const type_id = (try internBuiltinMemberType(&types, &resolver, .builtin_file, member)).?;
            try std.testing.expectEqualStrings(expected, types.resolved(type_id).zig);
        } else {
            try std.testing.expect((try internBuiltinMemberType(&types, &resolver, .builtin_file, member)) == null);
        }
        if (case.utility_file) |expected| {
            const type_id = (try internBuiltinMemberType(&types, &resolver, .utility_file, member)).?;
            try std.testing.expectEqualStrings(expected, types.resolved(type_id).zig);
        } else {
            try std.testing.expect((try internBuiltinMemberType(&types, &resolver, .utility_file, member)) == null);
        }
    }

    try std.testing.expectEqual(@as(usize, 3), types.semantic.len());

    const unknown: BuiltinMember = .{
        .name = "value",
        .offset = 0,
        .meta = "int16",
        .type = primitive_table.builtinMemberType("int16"),
    };
    try std.testing.expectError(
        error.UnresolvedBuiltinMember,
        internBuiltinMemberType(&types, &resolver, .builtin_file, unknown),
    );
}

const std = @import("std");

const diagnostics = @import("../../diagnostics.zig");
const abi = @import("../abi.zig");
const lowered = @import("../lowered.zig");
const BuiltinMember = lowered.BuiltinMember;
const BuiltinTypeUse = lowered.BuiltinTypeUse;
const TypeUse = lowered.TypeUse;
const primitive_table = @import("../primitive.zig");
const type_pool = @import("pool.zig");
const TypeId = type_pool.TypeId;
const TypePool = type_pool.TypePool;
const type_ref = @import("ref.zig");
const TypeRef = type_ref.TypeRef;
const type_resolver = @import("resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const TypePosition = type_resolver.TypePosition;
const semantic_types = @import("semantic.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const SemanticTypes = semantic_types.SemanticTypes;
