pub fn verify(lowered: *const Lowered, semantic: *const SemanticTypes) anyerror!void {
    var diagnostics: common_verify.Diagnostics = .{};

    common_verify.beginBundle(&diagnostics);
    defer common_verify.endBundle();
    diagnostics.beginDeclaration(.unknown, "semantic table");
    diagnostics.check("semantic table", "canonical table", common_verify.verifySemanticTable(semantic));
    diagnostics.beginDeclaration(.builtin, null);
    diagnostics.check("builtins", "builtin structures", verifyBuiltins(lowered.builtins, semantic));
    diagnostics.beginDeclaration(.class, null);
    diagnostics.check("classes", "class structures", verifyClasses(lowered.classes, semantic));
    diagnostics.beginDeclaration(.unknown, "globals");
    diagnostics.check("globals", "global structures", verifyGlobals(lowered.globals));
    diagnostics.beginDeclaration(.native_structure, null);
    diagnostics.check("native structures", "native structures", verifyNativeStructures(lowered.native_structures, semantic));
    diagnostics.beginDeclaration(.singleton, null);
    diagnostics.check("singletons", "singleton structures", verifySingletons(lowered.singletons));
    diagnostics.beginDeclaration(.utility_function, null);
    diagnostics.check("utility functions", "utility structures", verifyUtilityFunctions(lowered.utility_functions, semantic));
    try diagnostics.finish();
}

fn verifyBuiltins(builtins: []const Builtin, semantic: *const SemanticTypes) common_verify.Error!void {
    for (builtins) |builtin| {
        try common_verify.verifyNonEmpty("builtin name", builtin.name);
        for (builtin.members) |member| {
            try common_verify.verifyNonEmpty("builtin member name", member.name);
            try common_verify.verifyNonEmpty("builtin member meta", member.meta);
            switch (member.type) {
                .builtin => try requireUse(member.semantic_id, semantic, "builtin member"),
                else => try requireScalarMember(member.semantic_id, "builtin member"),
            }
        }
        for (builtin.methods) |method| {
            try common_verify.verifyNonEmpty("builtin method name", method.name);
            try verifyArguments("builtin method", method.arguments, semantic);
            try verifyBuiltinUse(method.returns, semantic);
            try verifyBuiltinMethodDefaults("builtin method", builtin.name, method.name, method.is_vararg, method.arguments);
        }
        for (builtin.constructors, 0..) |constructor, index| {
            for (builtin.constructors[0..index]) |previous| {
                if (previous.index == constructor.index) {
                    common_verify.report("builtin {s}: duplicate constructor index {d}", .{ builtin.name, constructor.index });
                    return error.FactDisagreement;
                }
            }
            try verifyArguments("builtin constructor", constructor.arguments, semantic);
        }
        for (builtin.operators) |operator| {
            try common_verify.verifyNonEmpty("builtin operator name", operator.name);
            try verifyBuiltinUse(operator.returns, semantic);
            if ((operator.right_type != null) != (operator.right != null)) {
                common_verify.report("builtin {s} operator {s}: right operands disagree", .{ builtin.name, operator.name });
                return error.FactDisagreement;
            }
            if (operator.right) |right| try verifyBuiltinUse(right, semantic);
        }
        try verifyEnums("builtin", builtin.enums);
    }
}

fn verifyArguments(owner: []const u8, arguments: []const BuiltinArgument, semantic: *const SemanticTypes) common_verify.Error!void {
    for (arguments) |argument| {
        try common_verify.verifyNonEmpty("argument name", argument.name);
        try common_verify.verifyNonEmpty("argument type spelling", argument.type);
        try verifyBuiltinUse(argument.type_use, semantic);
    }
    try common_verify.verifyDefaultOrderFor(BuiltinArgument, owner, arguments);
}

fn verifyBuiltinUse(use: BuiltinTypeUse, semantic: *const SemanticTypes) common_verify.Error!void {
    try common_verify.verifyNonEmpty("type use spelling", use.raw);
    try common_verify.verifySemanticId(semantic, use.semantic_id);
}

fn requireUse(
    id: ?SemanticTypeId,
    semantic: *const SemanticTypes,
    label: []const u8,
) common_verify.Error!void {
    const value = id orelse {
        common_verify.report("closed lowered fact `{s}` is missing its semantic type id", .{label});
        return error.EmptyFact;
    };
    return common_verify.verifySemanticId(semantic, value);
}

fn requireScalarMember(id: ?SemanticTypeId, label: []const u8) common_verify.Error!void {
    if (id != null) {
        common_verify.report("closed lowered fact `{s}`: scalar member carries a semantic type id", .{label});
        return error.FactDisagreement;
    }
}

fn verifyEnums(owner: []const u8, enums: []const ClassEnum) common_verify.Error!void {
    for (enums) |enumeration| {
        try common_verify.verifyNonEmpty("enum name", enumeration.name);
        try common_verify.verifyNonEmpty("enum zig name", enumeration.zig_name);
        for (enumeration.values) |value| {
            try common_verify.verifyNonEmpty("enum value name", value.name);
            if (enumeration.is_bitfield and value.value < 0) {
                common_verify.report("{s} bitfield {s}: variant {s} has a negative value", .{ owner, enumeration.name, value.name });
                return error.FactDisagreement;
            }
        }
    }
}

fn verifyClasses(classes: []const Class, semantic: *const SemanticTypes) common_verify.Error!void {
    for (classes, 0..) |class, index| {
        for (classes[0..index]) |previous| {
            if (std.mem.eql(u8, previous.name, class.name)) {
                common_verify.report("duplicate class shell `{s}`", .{class.name});
                return error.FactDisagreement;
            }
        }
        try common_verify.verifyNonEmpty("class name", class.name);
        try common_verify.verifyNonEmpty("class zig name", class.zig_class_name);
        try common_verify.verifyNonEmpty("class root prefix", class.root_prefix);
        try common_verify.verifyNonEmpty("class path", class.path);
        try common_verify.verifyOptionalNonEmpty("class API type", class.api_type);
        try verifyAncestry(classes, class);
        for (class.constants) |constant| try common_verify.verifyNonEmpty("class constant name", constant.name);
        try verifyEnums("class", class.enums);
        for (class.properties) |property| {
            try common_verify.verifyNonEmpty("class property name", property.name);
            try common_verify.verifyNonEmpty("class property type", property.type);
            if (property.multi_type) {
                if (property.semantic_id != null) {
                    common_verify.report("class {s} property {s}: multi-type property carries a semantic id", .{ class.name, property.name });
                    return error.FactDisagreement;
                }
            } else try requireUse(property.semantic_id, semantic, "class property");
        }
        for (class.signals) |signal| {
            try common_verify.verifyNonEmpty("class signal name", signal.name);
            try common_verify.verifyNonEmpty("class signal zig name", signal.zig_name);
            for (signal.arguments) |argument| {
                try common_verify.verifyNonEmpty("class signal argument name", argument.name);
                try common_verify.verifyNonEmpty("class signal argument type", argument.type);
                try common_verify.verifySemanticId(semantic, argument.semantic_id);
            }
        }
        for (class.virtuals) |virtual| {
            try common_verify.verifyNonEmpty("class virtual name", virtual.name);
            try common_verify.verifyNonEmpty("class virtual zig name", virtual.zig_name);
            try verifyClassArguments("class virtual", virtual.arguments, semantic);
            try common_verify.verifyNonEmpty("class virtual return type", virtual.returns.type);
            try common_verify.verifySemanticId(semantic, virtual.returns.semantic_id);
            try verifyClassMethodDefaults("class virtual", class.name, virtual.name, false, true, virtual.arguments);
        }
        for (class.methods) |method| {
            try common_verify.verifyNonEmpty("class method name", method.name);
            try common_verify.verifyNonEmpty("class method zig name", method.zig_name);
            try verifyClassArguments("class method", method.arguments, semantic);
            try common_verify.verifyNonEmpty("class method return type", method.returns.type);
            try common_verify.verifySemanticId(semantic, method.returns.semantic_id);
            try verifyClassMethodDefaults("class method", class.name, method.name, method.is_vararg, method.is_virtual, method.arguments);
        }
        try verifyInheritedExposures(classes, class);
    }
}

fn verifyInheritedExposures(classes: []const Class, class: Class) common_verify.Error!void {
    try verifyInheritedSurface(classes, class, "constants");
    try verifyInheritedSurface(classes, class, "properties");
    try verifyInheritedSurface(classes, class, "signals");
    try verifyInheritedSurface(classes, class, "virtuals");
    try verifyInheritedSurface(classes, class, "methods");
}

fn verifyInheritedSurface(
    classes: []const Class,
    class: Class,
    comptime surface: []const u8,
) common_verify.Error!void {
    const refs = @field(class.inherited, surface);

    for (refs, 0..) |ref, ref_index| {
        if (ref.ancestor_index >= class.ancestor_indices.len) {
            common_verify.report(
                "class {s} {s}: exposure {d} ancestor index {d} is out of bounds ({d} ancestors)",
                .{ class.name, surface, ref_index, ref.ancestor_index, class.ancestor_indices.len },
            );
            return error.IndexOutOfBounds;
        }
        const owner_index = class.ancestor_indices[ref.ancestor_index];
        if (owner_index >= classes.len) {
            common_verify.report(
                "class {s} {s}: exposure {d} indexes class {d} of {d}",
                .{ class.name, surface, ref_index, owner_index, classes.len },
            );
            return error.IndexOutOfBounds;
        }
        const owner = classes[owner_index];
        if (ref.member_index >= @field(owner, surface).len) {
            common_verify.report(
                "class {s} {s}: exposure {d} member index {d} is out of bounds ({d} own members of `{s}`)",
                .{ class.name, surface, ref_index, ref.member_index, @field(owner, surface).len, owner.name },
            );
            return error.IndexOutOfBounds;
        }
    }

    var expected_index: usize = 0;
    for (class.ancestor_indices, 0..) |owner_index, ancestor_index| {
        const owner = classes[owner_index];
        for (@field(owner, surface), 0..) |member, member_index| {
            if (ownSurfaceHas(class, surface, member.name)) continue;
            if (earlierExposureHas(classes, class, surface, refs[0..expected_index], member.name)) continue;
            if (expected_index >= refs.len) {
                common_verify.report(
                    "class {s} {s}: missing exposure for `{s}.{s}`",
                    .{ class.name, surface, owner.name, member.name },
                );
                return error.FactDisagreement;
            }
            const ref = refs[expected_index];
            if (ref.ancestor_index != ancestor_index or ref.member_index != member_index) {
                common_verify.report(
                    "class {s} {s}: exposure {d} is ({d},{d}) but expected ({d},{d}) for `{s}.{s}`",
                    .{
                        class.name,
                        surface,
                        expected_index,
                        ref.ancestor_index,
                        ref.member_index,
                        ancestor_index,
                        member_index,
                        owner.name,
                        member.name,
                    },
                );
                return error.FactDisagreement;
            }
            expected_index += 1;
        }
    }
    if (expected_index != refs.len) {
        common_verify.report(
            "class {s} {s}: {d} stored exposures but the own slices expose {d}",
            .{ class.name, surface, refs.len, expected_index },
        );
        return error.FactDisagreement;
    }
}

fn ownSurfaceHas(class: Class, comptime surface: []const u8, name: []const u8) bool {
    for (@field(class, surface)) |member| {
        if (std.mem.eql(u8, member.name, name)) return true;
    }
    return false;
}

fn earlierExposureHas(
    classes: []const Class,
    class: Class,
    comptime surface: []const u8,
    earlier: []const lowered_module.InheritedRef,
    name: []const u8,
) bool {
    for (earlier) |ref| {
        const owner = classes[class.ancestor_indices[ref.ancestor_index]];
        if (std.mem.eql(u8, @field(owner, surface)[ref.member_index].name, name)) return true;
    }
    return false;
}

/// Index identity is lowered-only; name shape is shared with the plan stage.
fn verifyAncestry(classes: []const Class, class: Class) common_verify.Error!void {
    if (class.ancestors.len != class.ancestor_indices.len) {
        common_verify.report(
            "class {s}: {d} ancestor names but {d} ancestor indexes",
            .{ class.name, class.ancestors.len, class.ancestor_indices.len },
        );
        return error.FactDisagreement;
    }
    for (class.ancestors, class.ancestor_indices) |ancestor, ancestor_index| {
        if (ancestor_index >= classes.len) {
            common_verify.report(
                "class {s}: ancestor `{s}` indexes class {d} of {d}",
                .{ class.name, ancestor, ancestor_index, classes.len },
            );
            return error.IndexOutOfBounds;
        }
        if (!std.mem.eql(u8, classes[ancestor_index].name, ancestor)) {
            common_verify.report(
                "class {s}: ancestor `{s}` indexes `{s}`",
                .{ class.name, ancestor, classes[ancestor_index].name },
            );
            return error.FactDisagreement;
        }
    }
    try common_verify.verifyAncestryShape(
        class.name,
        class.ancestors,
        class.template_ancestry,
        class.inherits,
    );
}

fn verifyClassArguments(owner: []const u8, arguments: []const ClassMethodArgument, semantic: *const SemanticTypes) common_verify.Error!void {
    for (arguments) |argument| {
        try common_verify.verifyNonEmpty("class argument name", argument.name);
        try common_verify.verifyNonEmpty("class argument type", argument.type);
        try common_verify.verifySemanticId(semantic, argument.semantic_id);
    }
    try common_verify.verifyDefaultOrderFor(ClassMethodArgument, owner, arguments);
}

fn verifyBuiltinMethodDefaults(
    kind: []const u8,
    owner: []const u8,
    name: []const u8,
    is_vararg: bool,
    arguments: []const BuiltinArgument,
) common_verify.Error!void {
    return verifyMethodDefaultsFor(BuiltinArgument, kind, owner, name, is_vararg, false, arguments);
}

fn verifyClassMethodDefaults(
    kind: []const u8,
    owner: []const u8,
    name: []const u8,
    is_vararg: bool,
    is_virtual: bool,
    arguments: []const ClassMethodArgument,
) common_verify.Error!void {
    return verifyMethodDefaultsFor(ClassMethodArgument, kind, owner, name, is_vararg, is_virtual, arguments);
}

fn verifyMethodDefaultsFor(
    comptime T: type,
    kind: []const u8,
    owner: []const u8,
    name: []const u8,
    is_vararg: bool,
    is_virtual: bool,
    arguments: []const T,
) common_verify.Error!void {
    comptime {
        if (!@hasField(T, "name")) {
            @compileError(std.fmt.comptimePrint("{s} must carry a `name` field for verifyMethodDefaultsFor", .{@typeName(T)}));
        }
        if (@FieldType(T, "name") != []const u8) {
            @compileError(std.fmt.comptimePrint("{s}.name must be []const u8", .{@typeName(T)}));
        }
        if (!@hasField(T, "default_value")) {
            @compileError(std.fmt.comptimePrint("{s} must carry a `default_value` field for verifyMethodDefaultsFor", .{@typeName(T)}));
        }
        if (@FieldType(T, "default_value") != ?[]const u8) {
            @compileError(std.fmt.comptimePrint("{s}.default_value must be ?[]const u8", .{@typeName(T)}));
        }
    }
    if (!is_vararg and !is_virtual) return;
    for (arguments) |argument| {
        const default_value = argument.default_value orelse continue;
        if (is_vararg) {
            common_verify.report(
                "{s} {s}.{s}: argument `{s}` has default value `{s}`; a vararg wrapper writes every fixed argument as required and cannot forward it",
                .{ kind, owner, name, argument.name, default_value },
            );
            return error.UnsupportedVarargDefault;
        }
        common_verify.report(
            "{s} {s}.{s}: argument `{s}` has default value `{s}`; a virtual hook has no options struct to render it",
            .{ kind, owner, name, argument.name, default_value },
        );
        return error.UnsupportedVirtualDefault;
    }
}

fn verifyGlobals(globals: Globals) common_verify.Error!void {
    for (globals.constants) |constant| try common_verify.verifyNonEmpty("global constant name", constant.name);
    for (globals.enums) |enumeration| {
        try common_verify.verifyNonEmpty("global enum name", enumeration.name);
        for (enumeration.values) |value| {
            try common_verify.verifyNonEmpty("global enum value name", value.name);
            if (enumeration.is_bitfield and value.value < 0) {
                common_verify.report("global bitfield {s}: variant {s} is negative", .{ enumeration.name, value.name });
                return error.FactDisagreement;
            }
        }
    }
}

fn verifyNativeStructures(structures: []const NativeStructure, semantic: *const SemanticTypes) common_verify.Error!void {
    for (structures) |structure| {
        try common_verify.verifyNonEmpty("native structure name", structure.name);
        for (structure.members) |member| {
            try common_verify.verifyNonEmpty("native member name", member.name);
            const id = member.semantic_id orelse {
                common_verify.report("native structure {s} member {s}: missing semantic type id", .{ structure.name, member.name });
                return error.EmptyFact;
            };
            try common_verify.verifySemanticId(semantic, id);
            if (!nativeTypeMatches(member.type, semantic.ref(id))) {
                common_verify.report(
                    "native structure {s} member {s}: classified type disagrees with semantic type {d}",
                    .{ structure.name, member.name, @backingInt(id) },
                );
                return error.FactDisagreement;
            }
            if (member.array_len) |length| {
                if (length == 0) {
                    common_verify.report("native structure {s} member {s}: zero-length array", .{ structure.name, member.name });
                    return error.FactDisagreement;
                }
            }
        }
    }
}

fn nativeTypeMatches(member_type: NativeMemberType, ref: TypeRef) bool {
    return switch (member_type) {
        .class => |class| switch (ref) {
            .class_ptr => |class_ref| !class_ref.nullable and std.mem.eql(u8, class_ref.name, class.name),
            else => false,
        },
        .builtin => |name| if (std.mem.eql(u8, name, "Variant"))
            ref.isVariant()
        else switch (ref) {
            .builtin => |ref_name| std.mem.eql(u8, ref_name, name),
            else => false,
        },
        .native_structure => |name| switch (ref) {
            .native_structure => |ref_name| std.mem.eql(u8, ref_name, name),
            else => false,
        },
        .class_enum => |enum_ref| switch (ref) {
            .enum_ref => |info| (info.owner != null and
                std.mem.eql(u8, info.owner.?, enum_ref.class.name) and
                std.mem.eql(u8, info.name, enum_ref.name)),
            else => false,
        },
        .primitive => |zig| switch (ref) {
            .native_primitive => |ref_zig| std.mem.eql(u8, ref_zig, zig),
            else => false,
        },
        .real_t => switch (ref) {
            .floatValue => true,
            else => false,
        },
        .object_id => switch (ref) {
            .object_id => true,
            else => false,
        },
    };
}

fn verifySingletons(singletons: []const Singleton) common_verify.Error!void {
    for (singletons) |singleton| {
        try common_verify.verifyNonEmpty("singleton name", singleton.name);
        try common_verify.verifyNonEmpty("singleton class name", singleton.class.name);
    }
}

fn verifyUtilityFunctions(functions: []const UtilityFunction, semantic: *const SemanticTypes) common_verify.Error!void {
    for (functions) |function| {
        try common_verify.verifyNonEmpty("utility function name", function.name);
        try common_verify.verifyNonEmpty("utility function category", function.category);
        for (function.arguments) |argument| {
            try common_verify.verifyNonEmpty("utility argument name", argument.name);
            try verifyUtilityUse(argument.type_use, semantic);
        }
        try verifyUtilityUse(function.returns, semantic);
    }
}

fn verifyUtilityUse(use: TypeUse, semantic: *const SemanticTypes) common_verify.Error!void {
    try common_verify.verifyNonEmpty("utility type use spelling", use.raw);
    try common_verify.verifySemanticScalar(semantic, use.semantic_id, use.scalar);
}

test "verifies an empty graded lowered form and its canonical semantic table" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var semantic = SemanticTypes.init(arena_state.allocator());

    _ = try semantic.intern(.void);
    const lowered: Lowered = .{
        .builtins = &.{},
        .classes = &.{},
        .globals = .{ .constants = &.{}, .enums = &.{} },
        .native_structures = &.{},
        .singletons = &.{},
        .utility_functions = &.{},
    };
    try verify(&lowered, &semantic);
}

test "rejects an out-of-bounds utility semantic id and a missing native id" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var semantic = SemanticTypes.init(arena_state.allocator());
    _ = try semantic.intern(.void);

    var lowered: Lowered = .{
        .builtins = &.{},
        .classes = &.{},
        .globals = .{ .constants = &.{}, .enums = &.{} },
        .native_structures = &.{},
        .singletons = &.{},
        .utility_functions = &.{},
    };
    try verify(&lowered, &semantic);

    const out_of_bounds: UtilityFunction = .{
        .name = "print",
        .category = "global",
        .arguments = &.{},
        .returns = .{
            .raw = "void",
            .position = .return_value,
            .semantic_id = @fromBackingInt(7),
        },
    };
    lowered.utility_functions = &.{out_of_bounds};
    try std.testing.expectError(error.SemanticIdOutOfBounds, verify(&lowered, &semantic));

    lowered.utility_functions = &.{};

    const member: NativeMember = .{
        .name = "data",
        .type = .{ .primitive = "*u8" },
        .semantic_id = null,
    };
    lowered.native_structures = &.{.{ .name = "Frame", .members = &.{member} }};
    try std.testing.expectError(error.EmptyFact, verify(&lowered, &semantic));
}

const std = @import("std");

const lowered_module = @import("../lowered.zig");
const Lowered = lowered_module.Lowered;
const Builtin = lowered_module.Builtin;
const BuiltinArgument = lowered_module.BuiltinArgument;
const BuiltinTypeUse = lowered_module.BuiltinTypeUse;
const Class = lowered_module.Class;
const ClassEnum = lowered_module.ClassEnum;
const ClassMethodArgument = lowered_module.ClassMethodArgument;
const Globals = lowered_module.Globals;
const NativeMember = lowered_module.NativeMember;
const NativeMemberType = lowered_module.NativeMemberType;
const NativeStructure = lowered_module.NativeStructure;
const Singleton = lowered_module.Singleton;
const TypeUse = lowered_module.TypeUse;
const UtilityFunction = lowered_module.UtilityFunction;
const semantic_types = @import("../types/semantic.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const SemanticTypes = semantic_types.SemanticTypes;
const type_ref = @import("../types/ref.zig");
const TypeRef = type_ref.TypeRef;
const common_verify = @import("common.zig");
