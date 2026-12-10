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

pub fn code(err: Error) diagnostics.Code {
    return switch (err) {
        error.TypeIdOutOfBounds => .type_id_out_of_bounds,
        error.TypeUseFactMismatch => .type_use_fact_mismatch,
        error.ScalarFactMismatch => .scalar_fact_mismatch,
        error.PrimitiveTypeUseMismatch => .primitive_type_use_mismatch,
        error.DeclarationMismatch => .declaration_mismatch,
        error.PlanCoverageMismatch => .plan_coverage_mismatch,
        error.SemanticIdOutOfBounds => .semantic_id_out_of_bounds,
        error.SemanticTableMismatch => .semantic_table_mismatch,
        error.EmptyFact => .empty_fact,
        error.IndexOutOfBounds => .index_out_of_bounds,
        error.FactDisagreement => .fact_disagreement,
        error.DefaultOrderMismatch => .default_order_mismatch,
        error.UnsupportedVarargDefault => .unsupported_vararg_default,
        error.UnsupportedVirtualDefault => .unsupported_virtual_default,
    };
}

pub fn report(comptime fmt: []const u8, args: anytype) void {
    diagnostics.note(fmt, args);
}

pub const VerifyFailure = error{
    PlanInvariant,

    AncestorIndexOutOfBounds,
};

pub fn fail(comptime fmt: []const u8, args: anytype) VerifyFailure {
    report(fmt, args);
    return error.PlanInvariant;
}

pub fn importsEqual(a: Imports, b: Imports) bool {
    return a.classes == b.classes and a.enums == b.enums and a.native == b.native and
        a.interface == b.interface and a.lazy == b.lazy and a.std == b.std and
        a.variant_args == b.variant_args;
}

pub fn optionalStringsEqual(a: ?[]const u8, b: ?[]const u8) bool {
    const left = a orelse return b == null;
    const right = b orelse return false;
    return std.mem.eql(u8, left, right);
}

pub fn hasText(description: ?[]const u8) bool {
    const text = description orelse return false;
    return std.mem.trim(u8, text, " \t\r\n").len != 0;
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
                const family = resolved.ref.primitive() orelse {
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
            } else if (resolved.ref.primitive()) |family| {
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

pub fn verifyScalarTypeUse(pool: *const TypePool, type_use: TypeUse) Error!void {
    try verifyTypeUse(pool, type_use);
    if (type_use.scalar != null) return;

    const resolved = pool.resolved(type_use.type_id);
    if (resolved.ref.primitive() != null) {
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

fn scalarMatchesFamily(family: type_ref.Primitive, value: abi.Scalar) bool {
    return switch (family) {
        .integer => switch (value.slot) {
            .int64, .uint64 => abi.isIntegerSpelling(value.public_type),
            else => false,
        },
        .boolean => value.slot == .bool8 and std.mem.eql(u8, value.public_type, "bool"),
        .float => value.slot == .float64 and abi.isFloatSpelling(value.public_type),
    };
}

fn spellingMatchesFamily(family: type_ref.Primitive, zig: []const u8) bool {
    return switch (family) {
        .integer => abi.isIntegerSpelling(zig),
        .boolean => std.mem.eql(u8, zig, "bool"),
        .float => abi.isFloatSpelling(zig),
    };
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

pub fn verifyBuiltinMemberType(pool: *const TypePool, member: Member) StructureError!void {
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

pub fn verifyDefaultOrderFor(comptime T: type, owner: []const u8, arguments: []const T) StructureError!void {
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

pub fn verifyDefaultOrder(owner: []const u8, arguments: []const Argument) StructureError!void {
    return verifyDefaultOrderFor(Argument, owner, arguments);
}

pub fn verifyClassDefaultOrder(owner: []const u8, arguments: []const ClassArgument) StructureError!void {
    return verifyDefaultOrderFor(ClassArgument, owner, arguments);
}

pub fn verifyInlineDefaultLiteral(
    value: []const u8,
    inline_default: bool,
    inline_zig: ?[]const u8,
) StructureError!void {
    if (!inline_default) {
        if (inline_zig != null) {
            report("planned default `{s}`: optional field carries an inline literal", .{value});
            return error.FactDisagreement;
        }
        return;
    }
    const rendered = inline_zig orelse {
        report("planned default `{s}`: inline field is missing its rendered literal", .{value});
        return error.EmptyFact;
    };
    if (rendered.len == 0) {
        report("planned default `{s}`: rendered inline literal is empty", .{value});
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
        return fail(
            owner_fmt ++ ": parsed default facts do not belong to " ++ facts_target ++ " `{s}`",
            owner_args ++ .{declared},
        );
    }
    const expected_inline = defaults.inlineEligible(parsed);
    if (inline_default != expected_inline) {
        return fail(
            owner_fmt ++ ": inline_default is {}, shared policy says {}",
            owner_args ++ .{ inline_default, expected_inline },
        );
    }
}

pub fn verifyAncestry(
    class_name: []const u8,
    ancestors: []const []const u8,
    template_ancestry: []const []const u8,
    inherits: ?[]const u8,
) StructureError!void {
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
            report("class {s} {s} argument {s}: zig_name exceeds the verifier buffer", .{ class_name, member_name, name });
            return error.FactDisagreement;
        };
        if (!std.mem.eql(u8, zig_name, zig_fixed.buffered())) {
            report(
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
            report("class {s} {s} argument {s}: member_name exceeds the verifier buffer", .{ class_name, member_name, name });
            return error.FactDisagreement;
        };
        if (!std.mem.eql(u8, argument_member_name, member_fixed.buffered())) {
            report(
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
            report("class {s} {s} argument {s}: actual_name exceeds the verifier buffer", .{ class_name, member_name, name });
            return error.FactDisagreement;
        };
        if (!std.mem.eql(u8, actual_name, actual_fixed.buffered())) {
            report(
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

const diagnostics = @import("../../diagnostics.zig");
const abi = @import("../abi.zig");
const defaults = @import("../defaults.zig");
const names = @import("../names.zig");
const plan_model = @import("../plan.zig");
const Argument = plan_model.Argument;
const ClassArgument = plan_model.ClassArgument;
const Imports = plan_model.Imports;
const Member = plan_model.Member;
const TypeUse = plan_model.TypeUse;
const semantic_types = @import("../types/semantic.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const SemanticTypes = semantic_types.SemanticTypes;
const type_pool = @import("../types/pool.zig");
const TypeId = type_pool.TypeId;
const TypePool = type_pool.TypePool;
const type_ref = @import("../types/ref.zig");
const TypeRef = type_ref.TypeRef;

pub const Diagnostics = diagnostics.Collector;
