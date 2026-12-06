pub const Error = error{
    TypeIdOutOfBounds,

    TypeUseFactMismatch,

    ScalarFactMismatch,

    PrimitiveTypeUseMismatch,

    DeclarationMismatch,

    PlanCoverageMismatch,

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

pub fn beginBundle(bundle: *Diagnostics) void {
    diagnostics.beginBundle(bundle);
}

pub fn endBundle() void {
    diagnostics.endBundle();
}

pub fn verifyTypeId(pool: *const TypePool, id: TypeId) Error!void {
    const index: usize = @intCast(@backingInt(id));
    if (index >= pool.len()) {
        report("plan type id {d} is out of bounds; the type pool has {d} entries", .{ index, pool.len() });
        return error.TypeIdOutOfBounds;
    }
}

pub fn verifyTypePool(pool: *const TypePool) Error!void {
    var index: usize = 0;
    while (index < pool.len()) : (index += 1) {
        const id: TypeId = @fromBackingInt(@intCast(index));
        try verifyTypeId(pool, id);
    }
}

pub fn verifyTypeUse(pool: *const TypePool, type_use: anytype) Error!void {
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
                report("plan type use {d} (`{s}`): enum reference has is_enum = false", .{ index, resolved.zig });
                return error.TypeUseFactMismatch;
            }
            if (is_bitfield != enum_info.bitfield) {
                report(
                    "plan type use {d} (`{s}`): is_bitfield = {}, resolved reference says {}",
                    .{ index, resolved.zig, is_bitfield, enum_info.bitfield },
                );
                return error.TypeUseFactMismatch;
            }
            if (bitfield_bits != enum_info.bitfield_bits) {
                report(
                    "plan type use {d} (`{s}`): bitfield_bits = {d}, resolved reference says {d}",
                    .{ index, resolved.zig, bitfield_bits, enum_info.bitfield_bits },
                );
                return error.TypeUseFactMismatch;
            }
            if (scalar != null) {
                report("plan type use {d} (`{s}`): enum reference cannot carry a scalar fact", .{ index, resolved.zig });
                return error.ScalarFactMismatch;
            }
        },
        else => {
            const index: usize = @intCast(@backingInt(id));
            if (is_enum) {
                report("plan type use {d} (`{s}`): non-enum reference has is_enum = true", .{ index, resolved.zig });
                return error.TypeUseFactMismatch;
            }
            if (is_bitfield) {
                report("plan type use {d} (`{s}`): non-enum reference has is_bitfield = true", .{ index, resolved.zig });
                return error.TypeUseFactMismatch;
            }
            if (scalar) |scalar_value| {
                const family = scalarFamily(resolved.ref) orelse {
                    report(
                        "plan type use {d} (`{s}`): scalar fact on a reference that is not int/float/bool",
                        .{ index, resolved.zig },
                    );
                    return error.ScalarFactMismatch;
                };
                if (!scalarMatchesFamily(family, scalar_value)) {
                    report(
                        "plan type use {d} (`{s}`): scalar slot {s} / public type `{s}` does not match the {s} reference",
                        .{ index, resolved.zig, @tagName(scalar_value.slot), scalar_value.public_type, @tagName(family) },
                    );
                    return error.ScalarFactMismatch;
                }
            } else if (scalarFamily(resolved.ref)) |family| {
                if (!spellingMatchesFamily(family, resolved.zig)) {
                    report(
                        "plan type use {d}: {s} reference renders `{s}`, not a {s} scalar spelling",
                        .{ index, @tagName(family), resolved.zig, @tagName(family) },
                    );
                    return error.PrimitiveTypeUseMismatch;
                }
            }
        },
    }
}

pub fn verifyScalarTypeUse(pool: *const TypePool, type_use: anytype) Error!void {
    try verifyTypeUse(pool, type_use);
    if (type_use.scalar != null) return;

    const resolved = pool.resolved(type_use.type_id);
    if (scalarFamily(resolved.ref) != null) {
        report(
            "plan type use {d} (`{s}`): primitive reference is missing its ptrcall scalar fact",
            .{ @backingInt(type_use.type_id), resolved.zig },
        );
        return error.PrimitiveTypeUseMismatch;
    }
}

pub fn expectCount(label: []const u8, actual: usize, expected: usize) Error!void {
    if (actual == expected) return;
    report("plan coverage mismatch: {s}: planned {d}, schema declares {d}", .{ label, actual, expected });
    return error.PlanCoverageMismatch;
}

const ScalarFamily = enum {
    integer,
    boolean,
    float,
};

fn scalarFamily(ref: TypeRef) ?ScalarFamily {
    return switch (ref) {
        .integer => .integer,
        .boolean => .boolean,
        .floatValue => .float,
        else => null,
    };
}

fn scalarMatchesFamily(family: ScalarFamily, value: abi.Scalar) bool {
    return switch (family) {
        .integer => switch (value.slot) {
            .int64, .uint64 => isIntegerSpelling(value.public_type),
            else => false,
        },
        .boolean => value.slot == .bool8 and std.mem.eql(u8, value.public_type, "bool"),
        .float => value.slot == .float64 and isFloatSpelling(value.public_type),
    };
}

fn spellingMatchesFamily(family: ScalarFamily, zig: []const u8) bool {
    return switch (family) {
        .integer => isIntegerSpelling(zig),
        .boolean => std.mem.eql(u8, zig, "bool"),
        .float => isFloatSpelling(zig),
    };
}

fn isIntegerSpelling(zig: []const u8) bool {
    const integer_spellings = [_][]const u8{ "i8", "u8", "i16", "u16", "i32", "u32", "i64", "u64" };
    for (integer_spellings) |spelling| {
        if (std.mem.eql(u8, zig, spelling)) return true;
    }
    return false;
}

fn isFloatSpelling(zig: []const u8) bool {
    return std.mem.eql(u8, zig, "f32") or std.mem.eql(u8, zig, "f64");
}

pub const StructureError = Error;

pub fn verifySemanticTable(semantic: *const SemanticTypes) StructureError!void {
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

pub fn verifySemanticId(semantic: *const SemanticTypes, id: SemanticTypeId) StructureError!void {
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
) StructureError!void {
    try verifySemanticId(semantic, id);
    const scalar_value = scalar orelse return;
    const family = scalarFamily(semantic.ref(id)) orelse {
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

pub fn verifyProjectedTypeUse(
    pool: *const TypePool,
    type_use: anytype,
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
        report("plan type use {d}: closed surface is missing its semantic type id", .{@backingInt(type_use.type_id)});
        return error.EmptyFact;
    };
    try verifySemanticId(&pool.semantic, id);
    const projected = pool.resolved(type_use.type_id);
    if (!type_ref.eql(pool.semantic.ref(id), projected.ref)) {
        report(
            "plan type use {d}: projected reference disagrees with semantic type {d}",
            .{ @backingInt(type_use.type_id), @backingInt(id) },
        );
        return error.FactDisagreement;
    }
}

pub fn verifyBuiltinMemberType(pool: *const TypePool, member: anytype) StructureError!void {
    const type_id: ?TypeId = member.type_id;
    const semantic_id: ?SemanticTypeId = member.semantic_id;
    if (type_id == null) {
        if (semantic_id != null) {
            report("builtin layout member `{s}`: scalar member carries a semantic type id", .{member.name});
            return error.FactDisagreement;
        }
        return;
    }
    try verifyTypeId(pool, type_id.?);
    const id = semantic_id orelse {
        report("builtin layout member `{s}`: declared-builtin member is missing its semantic type id", .{member.name});
        return error.EmptyFact;
    };
    try verifySemanticId(&pool.semantic, id);
    if (!type_ref.eql(pool.semantic.ref(id), pool.resolved(type_id.?).ref)) {
        report(
            "builtin layout member `{s}`: projected reference disagrees with semantic type {d}",
            .{ member.name, @backingInt(id) },
        );
        return error.FactDisagreement;
    }
}

pub fn verifyNonEmpty(label: []const u8, text: []const u8) StructureError!void {
    if (text.len != 0) return;
    report("closed plan fact `{s}` is empty", .{label});
    return error.EmptyFact;
}

pub fn verifyOptionalNonEmpty(label: []const u8, text: ?[]const u8) StructureError!void {
    const value = text orelse return;
    return verifyNonEmpty(label, value);
}

pub fn verifyDefaultOrder(owner: []const u8, arguments: anytype) StructureError!void {
    var saw_default = false;
    for (arguments) |argument| {
        const has_default = if (@hasField(@TypeOf(argument), "default_value"))
            argument.default_value != null
        else
            argument.default != null;
        if (has_default) {
            saw_default = true;
        } else if (saw_default) {
            report("closed plan fact `{s}`: required argument {s} follows a defaulted one", .{ owner, argument.name });
            return error.DefaultOrderMismatch;
        }
    }
}

pub fn verifyInlineDefaultLiteral(default: anytype) StructureError!void {
    if (!default.inline_default) {
        if (default.inline_zig != null) {
            report("planned default `{s}`: optional field carries an inline literal", .{default.value});
            return error.FactDisagreement;
        }
        return;
    }
    const literal: ?[]const u8 = default.inline_zig;
    const rendered = literal orelse {
        report("planned default `{s}`: inline field is missing its rendered literal", .{default.value});
        return error.EmptyFact;
    };
    if (rendered.len == 0) {
        report("planned default `{s}`: rendered inline literal is empty", .{default.value});
        return error.EmptyFact;
    }
}

pub fn verifyClassStructure(classes: anytype, shell: anytype) StructureError!void {
    try verifyNonEmpty("class name", shell.name);
    try verifyNonEmpty("class zig name", shell.zig_class_name);
    try verifyNonEmpty("class root prefix", shell.root_prefix);
    try verifyNonEmpty("class path", shell.path);
    try verifyOptionalNonEmpty("class API type", shell.api_type);
    try verifyOptionalNonEmpty("class inherits", shell.inherits);
    try verifyOptionalNonEmpty("class inherits zig", shell.inherits_zig);

    for (shell.ancestors) |ancestor| try verifyNonEmpty("class ancestor", ancestor);
    for (shell.template_ancestry) |ancestor| try verifyNonEmpty("class template ancestor", ancestor);

    if (shell.ancestors.len == 0) {
        if (shell.inherits != null or shell.inherits_zig != null) {
            report("class {s}: root class carries an inheritance fact", .{shell.name});
            return error.FactDisagreement;
        }
        if (shell.template_ancestry.len != 1 or !std.mem.eql(u8, shell.template_ancestry[0], shell.name)) {
            report("class {s}: root template ancestry is not just the class itself", .{shell.name});
            return error.FactDisagreement;
        }
    } else {
        if (shell.inherits == null or shell.inherits_zig == null) {
            report("class {s}: derived class is missing its inheritance fact", .{shell.name});
            return error.EmptyFact;
        }
        if (!std.mem.eql(u8, shell.inherits.?, shell.ancestors[0])) {
            report(
                "class {s}: inherits `{s}` but the first ancestor is `{s}`",
                .{ shell.name, shell.inherits.?, shell.ancestors[0] },
            );
            return error.FactDisagreement;
        }
        if (shell.template_ancestry.len != shell.ancestors.len + 1) {
            report(
                "class {s}: template ancestry has {d} entries for {d} ancestors",
                .{ shell.name, shell.template_ancestry.len, shell.ancestors.len },
            );
            return error.FactDisagreement;
        }
        if (!std.mem.eql(u8, shell.template_ancestry[0], shell.name)) {
            report("class {s}: template ancestry does not begin at the class", .{shell.name});
            return error.FactDisagreement;
        }
        for (shell.ancestors, shell.template_ancestry[1..]) |ancestor, template_ancestor| {
            if (!std.mem.eql(u8, ancestor, template_ancestor)) {
                report("class {s}: template ancestry disagrees at `{s}`", .{ shell.name, ancestor });
                return error.FactDisagreement;
            }
            if (!containsClassName(classes, ancestor)) {
                report("class {s}: ancestor `{s}` has no planned class shell", .{ shell.name, ancestor });
                return error.IndexOutOfBounds;
            }
        }
    }

    for (shell.methods) |method| {
        try verifyNonEmpty("class method name", method.name);
        try verifyNonEmpty("class method zig name", method.zig_name);
        for (method.arguments) |argument| try verifyNonEmpty("class argument name", argument.name);
        switch (method.origin) {
            .own => {},
            .inherited => |inherited| {
                const ancestor_index: usize = inherited.ancestor_index;
                if (ancestor_index >= shell.ancestors.len) {
                    report(
                        "class {s} method {s}: inherited origin index {d} is out of bounds ({d} ancestors)",
                        .{ shell.name, method.name, ancestor_index, shell.ancestors.len },
                    );
                    return error.IndexOutOfBounds;
                }
                const owner = if (@hasField(@TypeOf(inherited), "class_name"))
                    inherited.class_name
                else
                    inherited.owner_zig;
                try verifyNonEmpty("inherited wrapper owner", owner);
                if (@hasField(@TypeOf(inherited), "wrapper_name")) {
                    if ((inherited.wrapper_name != null) != method.is_virtual) {
                        report(
                            "class {s} method {s}: virtual forwarder name disagrees with is_virtual",
                            .{ shell.name, method.name },
                        );
                        return error.FactDisagreement;
                    }
                }
            },
        }
        if (@hasField(@TypeOf(method), "has_options")) {
            if (method.is_vararg and method.has_options) {
                report("class {s} method {s}: vararg wrapper declares an options struct", .{ shell.name, method.name });
                return error.FactDisagreement;
            }
        }
    }
}

pub fn verifyClassTypeUses(pool: *const TypePool, shell: anytype, require_scalar: bool) StructureError!void {
    for (shell.properties) |property| {
        try verifyNonEmpty("class property name", property.name);
        if (property.multi_type) {
            if (property.type_use != null) {
                report("class {s} property {s}: multi-type property carries a type use", .{ shell.name, property.name });
                return error.FactDisagreement;
            }
            continue;
        }
        const type_use = property.type_use orelse {
            report("class {s} property {s}: single-type property is missing its type use", .{ shell.name, property.name });
            return error.EmptyFact;
        };
        try verifyProjectedTypeUse(pool, type_use, true, require_scalar);
    }
    for (shell.signals) |signal| {
        try verifyNonEmpty("class signal name", signal.name);
        try verifyNonEmpty("class signal zig name", signal.zig_name);
        for (signal.arguments) |argument| {
            try verifyNonEmpty("class signal argument name", argument.name);
            try verifyProjectedTypeUse(pool, argument.type_use, true, false);
        }
    }
    for (shell.virtuals) |virtual| {
        try verifyNonEmpty("class virtual name", virtual.name);
        try verifyNonEmpty("class virtual zig name", virtual.zig_name);
        for (virtual.arguments) |argument| {
            try verifyNonEmpty("class virtual argument name", argument.name);
            try verifyProjectedTypeUse(pool, argument.type_use, true, require_scalar);
        }
        try verifyProjectedTypeUse(pool, virtual.returns.*, true, require_scalar);
    }
}

fn containsClassName(classes: anytype, name: []const u8) bool {
    for (classes) |candidate| {
        if (std.mem.eql(u8, candidate.name, name)) return true;
    }
    return false;
}

fn internTestType(pool: *TypePool, ref: TypeRef, zig: []const u8) !TypeId {
    return pool.intern(.{ .ref = ref, .zig = zig });
}

test "verifyTypeId checks bounds and verifies the pool" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var pool: TypePool = .init(arena_state.allocator());

    const builtin_id = try internTestType(&pool, .{ .builtin = "Vector2" }, "builtins.Vector2");
    const enum_id = try internTestType(&pool, .{ .enum_ref = .{ .name = "Error" } }, "enums.Error");
    const class_id = try internTestType(&pool, .{ .class_ptr = .{ .name = "Node", .nullable = true } }, "?*Node");

    try verifyTypeId(&pool, builtin_id);
    try verifyTypeId(&pool, enum_id);
    try verifyTypeId(&pool, class_id);
    try verifyTypePool(&pool);

    const out_of_bounds: TypeId = @fromBackingInt(99);
    try std.testing.expectError(error.TypeIdOutOfBounds, verifyTypeId(&pool, out_of_bounds));
}

test "verifyBuiltinMemberType requires id/ref agreement and scalar nullability" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var pool: TypePool = .init(arena_state.allocator());

    const vector3_id = try internTestType(&pool, .{ .builtin = "Vector3" }, "Vector3");
    const vector3_semantic = try pool.semantic.intern(.{ .builtin = "Vector3" });
    const Member = struct {
        name: []const u8 = "value",
        type_id: ?TypeId = null,
        semantic_id: ?SemanticTypeId = null,
    };

    try verifyBuiltinMemberType(&pool, Member{ .type_id = vector3_id, .semantic_id = vector3_semantic });
    try verifyBuiltinMemberType(&pool, Member{});
    try std.testing.expectError(
        error.EmptyFact,
        verifyBuiltinMemberType(&pool, Member{ .type_id = vector3_id }),
    );
    try std.testing.expectError(
        error.FactDisagreement,
        verifyBuiltinMemberType(&pool, Member{ .semantic_id = vector3_semantic }),
    );
    const vector2_semantic = try pool.semantic.intern(.{ .builtin = "Vector2" });
    try std.testing.expectError(
        error.FactDisagreement,
        verifyBuiltinMemberType(&pool, Member{ .type_id = vector3_id, .semantic_id = vector2_semantic }),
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
    const Use = struct {
        type_id: TypeId,
        scalar: ?abi.Scalar = null,
        is_enum: bool = false,
        is_bitfield: bool = false,
        bitfield_bits: u8 = 32,
    };

    try verifyTypeUse(&pool, Use{ .type_id = mask_id, .is_enum = true, .is_bitfield = true, .bitfield_bits = 64 });
    try std.testing.expectError(
        error.TypeUseFactMismatch,
        verifyTypeUse(&pool, Use{ .type_id = mask_id }),
    );
    try std.testing.expectError(
        error.TypeUseFactMismatch,
        verifyTypeUse(&pool, Use{ .type_id = mask_id, .is_enum = true, .bitfield_bits = 64 }),
    );
    try std.testing.expectError(
        error.TypeUseFactMismatch,
        verifyTypeUse(&pool, Use{ .type_id = mask_id, .is_enum = true, .is_bitfield = true, .bitfield_bits = 32 }),
    );
    try std.testing.expectError(
        error.ScalarFactMismatch,
        verifyTypeUse(&pool, Use{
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
    const Use = struct {
        type_id: TypeId,
        scalar: ?abi.Scalar = null,
        is_enum: bool = false,
        is_bitfield: bool = false,
        bitfield_bits: u8 = 32,
    };

    try verifyTypeUse(&pool, Use{ .type_id = int_id, .scalar = .{ .slot = .int64, .public_type = "i32" } });
    try verifyTypeUse(&pool, Use{ .type_id = bool_id, .scalar = .{ .slot = .bool8, .public_type = "bool" } });

    try verifyTypeUse(&pool, Use{ .type_id = float_id, .scalar = .{ .slot = .float64, .public_type = "f64" } });

    try std.testing.expectError(
        error.ScalarFactMismatch,
        verifyTypeUse(&pool, Use{ .type_id = int_id, .scalar = .{ .slot = .bool8, .public_type = "bool" } }),
    );
    try std.testing.expectError(
        error.ScalarFactMismatch,
        verifyTypeUse(&pool, Use{ .type_id = builtin_id, .scalar = .{ .slot = .int64, .public_type = "i64" } }),
    );
}

test "verifyTypeUse checks scalar-free primitive spellings and scalar-carrying policy" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var pool: TypePool = .init(arena_state.allocator());

    const int_id = try internTestType(&pool, .integer, "i64");
    const broken_float_id = try internTestType(&pool, .floatValue, "builtins.Vector2");
    const Use = struct {
        type_id: TypeId,
        scalar: ?abi.Scalar = null,
        is_enum: bool = false,
        is_bitfield: bool = false,
        bitfield_bits: u8 = 32,
    };

    try verifyTypeUse(&pool, Use{ .type_id = int_id });
    try std.testing.expectError(
        error.PrimitiveTypeUseMismatch,
        verifyTypeUse(&pool, Use{ .type_id = broken_float_id }),
    );

    try std.testing.expectError(
        error.PrimitiveTypeUseMismatch,
        verifyScalarTypeUse(&pool, Use{ .type_id = int_id }),
    );
    try verifyScalarTypeUse(&pool, Use{ .type_id = int_id, .scalar = .{ .slot = .int64, .public_type = "i64" } });
}

test "expectCount reports exact-coverage mismatches" {
    try expectCount("builtins", 38, 38);
    try std.testing.expectError(error.PlanCoverageMismatch, expectCount("builtins", 37, 38));
}

const std = @import("std");
const builtin = @import("builtin");

const diagnostics = @import("../diagnostics.zig");
const abi = @import("abi.zig");
const semantic_types = @import("semantic_types.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const SemanticTypes = semantic_types.SemanticTypes;
const type_pool = @import("type_pool.zig");
const TypeId = type_pool.TypeId;
const TypePool = type_pool.TypePool;
const type_ref = @import("type_ref.zig");
const TypeRef = type_ref.TypeRef;

pub const Code = diagnostics.Code;

pub const DeclarationKind = diagnostics.DeclarationKind;

pub const Diagnostics = diagnostics.Collector;

pub const Input = diagnostics.Input;
