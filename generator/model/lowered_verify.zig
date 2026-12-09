pub fn verify(lowered: *const Lowered, semantic: *const SemanticTypes) anyerror!void {
    var diagnostics: plan_verify.Diagnostics = .{};

    plan_verify.beginBundle(&diagnostics);
    defer plan_verify.endBundle();
    diagnostics.beginDeclaration(.unknown, "semantic table");
    diagnostics.check("semantic table", "canonical table", plan_verify.verifySemanticTable(semantic));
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

fn verifyBuiltins(builtins: []const Builtin, semantic: *const SemanticTypes) plan_verify.Error!void {
    for (builtins) |builtin| {
        try plan_verify.verifyNonEmpty("builtin name", builtin.name);
        for (builtin.members) |member| {
            try plan_verify.verifyNonEmpty("builtin member name", member.name);
            try plan_verify.verifyNonEmpty("builtin member meta", member.meta);
            switch (member.type) {
                .builtin => try requireUse(member.semantic_id, semantic, "builtin member"),
                else => try requireScalarMember(member.semantic_id, "builtin member"),
            }
        }
        for (builtin.methods) |method| {
            try plan_verify.verifyNonEmpty("builtin method name", method.name);
            try verifyArguments("builtin method", method.arguments, semantic);
            try verifyBuiltinUse(method.returns, semantic);
            try verifyMethodDefaults("builtin method", builtin.name, method.name, method.is_vararg, false, method.arguments);
        }
        for (builtin.constructors, 0..) |constructor, index| {
            for (builtin.constructors[0..index]) |previous| {
                if (previous.index == constructor.index) {
                    plan_verify.report("builtin {s}: duplicate constructor index {d}", .{ builtin.name, constructor.index });
                    return error.FactDisagreement;
                }
            }
            try verifyArguments("builtin constructor", constructor.arguments, semantic);
        }
        for (builtin.operators) |operator| {
            try plan_verify.verifyNonEmpty("builtin operator name", operator.name);
            try verifyBuiltinUse(operator.returns, semantic);
            if ((operator.right_type != null) != (operator.right != null)) {
                plan_verify.report("builtin {s} operator {s}: right operands disagree", .{ builtin.name, operator.name });
                return error.FactDisagreement;
            }
            if (operator.right) |right| try verifyBuiltinUse(right, semantic);
        }
        try verifyEnums("builtin", builtin.enums);
    }
}

fn verifyArguments(owner: []const u8, arguments: anytype, semantic: *const SemanticTypes) plan_verify.Error!void {
    for (arguments) |argument| {
        try plan_verify.verifyNonEmpty("argument name", argument.name);
        try plan_verify.verifyNonEmpty("argument type spelling", argument.type);
        try verifyBuiltinUse(argument.type_use, semantic);
    }
    try plan_verify.verifyDefaultOrder(owner, arguments);
}

fn verifyBuiltinUse(use: BuiltinTypeUse, semantic: *const SemanticTypes) plan_verify.Error!void {
    try plan_verify.verifyNonEmpty("type use spelling", use.raw);
    try plan_verify.verifySemanticId(semantic, use.semantic_id);
}

fn requireUse(
    id: ?SemanticTypeId,
    semantic: *const SemanticTypes,
    label: []const u8,
) plan_verify.Error!void {
    const value = id orelse {
        plan_verify.report("closed lowered fact `{s}` is missing its semantic type id", .{label});
        return error.EmptyFact;
    };
    return plan_verify.verifySemanticId(semantic, value);
}

fn requireScalarMember(id: ?SemanticTypeId, label: []const u8) plan_verify.Error!void {
    if (id != null) {
        plan_verify.report("closed lowered fact `{s}`: scalar member carries a semantic type id", .{label});
        return error.FactDisagreement;
    }
}

fn verifyEnums(owner: []const u8, enums: []const ClassEnum) plan_verify.Error!void {
    for (enums) |enumeration| {
        try plan_verify.verifyNonEmpty("enum name", enumeration.name);
        try plan_verify.verifyNonEmpty("enum zig name", enumeration.zig_name);
        for (enumeration.values) |value| {
            try plan_verify.verifyNonEmpty("enum value name", value.name);
            if (enumeration.is_bitfield and value.value < 0) {
                plan_verify.report("{s} bitfield {s}: variant {s} has a negative value", .{ owner, enumeration.name, value.name });
                return error.FactDisagreement;
            }
        }
    }
}

fn verifyClasses(classes: []const Class, semantic: *const SemanticTypes) plan_verify.Error!void {
    for (classes, 0..) |class, index| {
        for (classes[0..index]) |previous| {
            if (std.mem.eql(u8, previous.name, class.name)) {
                plan_verify.report("duplicate class shell `{s}`", .{class.name});
                return error.FactDisagreement;
            }
        }
        try plan_verify.verifyNonEmpty("class name", class.name);
        try plan_verify.verifyNonEmpty("class zig name", class.zig_class_name);
        try plan_verify.verifyNonEmpty("class root prefix", class.root_prefix);
        try plan_verify.verifyNonEmpty("class path", class.path);
        try plan_verify.verifyOptionalNonEmpty("class API type", class.api_type);
        try verifyAncestry(classes, class);
        for (class.constants) |constant| try plan_verify.verifyNonEmpty("class constant name", constant.name);
        try verifyEnums("class", class.enums);
        for (class.properties) |property| {
            try plan_verify.verifyNonEmpty("class property name", property.name);
            try plan_verify.verifyNonEmpty("class property type", property.type);
            if (property.multi_type) {
                if (property.semantic_id != null) {
                    plan_verify.report("class {s} property {s}: multi-type property carries a semantic id", .{ class.name, property.name });
                    return error.FactDisagreement;
                }
            } else try requireUse(property.semantic_id, semantic, "class property");
        }
        for (class.signals) |signal| {
            try plan_verify.verifyNonEmpty("class signal name", signal.name);
            try plan_verify.verifyNonEmpty("class signal zig name", signal.zig_name);
            for (signal.arguments) |argument| {
                try plan_verify.verifyNonEmpty("class signal argument name", argument.name);
                try plan_verify.verifyNonEmpty("class signal argument type", argument.type);
                try plan_verify.verifySemanticId(semantic, argument.semantic_id);
            }
        }
        for (class.virtuals) |virtual| {
            try plan_verify.verifyNonEmpty("class virtual name", virtual.name);
            try plan_verify.verifyNonEmpty("class virtual zig name", virtual.zig_name);
            try verifyClassArguments("class virtual", virtual.arguments, semantic);
            try plan_verify.verifyNonEmpty("class virtual return type", virtual.returns.type);
            try plan_verify.verifySemanticId(semantic, virtual.returns.semantic_id);
            try verifyMethodDefaults("class virtual", class.name, virtual.name, false, true, virtual.arguments);
        }
        for (class.methods) |method| {
            try plan_verify.verifyNonEmpty("class method name", method.name);
            try plan_verify.verifyNonEmpty("class method zig name", method.zig_name);
            try verifyClassArguments("class method", method.arguments, semantic);
            try plan_verify.verifyNonEmpty("class method return type", method.returns.type);
            try plan_verify.verifySemanticId(semantic, method.returns.semantic_id);
            try verifyMethodDefaults("class method", class.name, method.name, method.is_vararg, method.is_virtual, method.arguments);
        }
        try verifyInheritedExposures(classes, class);
    }
}

fn verifyInheritedExposures(classes: []const Class, class: Class) plan_verify.Error!void {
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
) plan_verify.Error!void {
    const refs = @field(class.inherited, surface);

    for (refs, 0..) |ref, ref_index| {
        if (ref.ancestor_index >= class.ancestor_indices.len) {
            plan_verify.report(
                "class {s} {s}: exposure {d} ancestor index {d} is out of bounds ({d} ancestors)",
                .{ class.name, surface, ref_index, ref.ancestor_index, class.ancestor_indices.len },
            );
            return error.IndexOutOfBounds;
        }
        const owner_index = class.ancestor_indices[ref.ancestor_index];
        if (owner_index >= classes.len) {
            plan_verify.report(
                "class {s} {s}: exposure {d} indexes class {d} of {d}",
                .{ class.name, surface, ref_index, owner_index, classes.len },
            );
            return error.IndexOutOfBounds;
        }
        const owner = classes[owner_index];
        if (ref.member_index >= @field(owner, surface).len) {
            plan_verify.report(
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
                plan_verify.report(
                    "class {s} {s}: missing exposure for `{s}.{s}`",
                    .{ class.name, surface, owner.name, member.name },
                );
                return error.FactDisagreement;
            }
            const ref = refs[expected_index];
            if (ref.ancestor_index != ancestor_index or ref.member_index != member_index) {
                plan_verify.report(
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
        plan_verify.report(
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

fn verifyAncestry(classes: []const Class, class: Class) plan_verify.Error!void {
    for (class.ancestors) |ancestor| try plan_verify.verifyNonEmpty("class ancestor", ancestor);
    if (class.ancestors.len != class.ancestor_indices.len) {
        plan_verify.report(
            "class {s}: {d} ancestor names but {d} ancestor indexes",
            .{ class.name, class.ancestors.len, class.ancestor_indices.len },
        );
        return error.FactDisagreement;
    }
    for (class.ancestors, class.ancestor_indices) |ancestor, ancestor_index| {
        if (ancestor_index >= classes.len) {
            plan_verify.report(
                "class {s}: ancestor `{s}` indexes class {d} of {d}",
                .{ class.name, ancestor, ancestor_index, classes.len },
            );
            return error.IndexOutOfBounds;
        }
        if (!std.mem.eql(u8, classes[ancestor_index].name, ancestor)) {
            plan_verify.report(
                "class {s}: ancestor `{s}` indexes `{s}`",
                .{ class.name, ancestor, classes[ancestor_index].name },
            );
            return error.FactDisagreement;
        }
    }
    if (class.ancestors.len == 0) {
        if (class.inherits != null) {
            plan_verify.report("root class {s} carries an inheritance fact", .{class.name});
            return error.FactDisagreement;
        }
        if (class.template_ancestry.len != 1 or !std.mem.eql(u8, class.template_ancestry[0], class.name)) {
            plan_verify.report("root class {s}: template ancestry is not just the class", .{class.name});
            return error.FactDisagreement;
        }
    } else {
        const inherits = class.inherits orelse {
            plan_verify.report("derived class {s} is missing its inherited name", .{class.name});
            return error.EmptyFact;
        };
        if (!std.mem.eql(u8, inherits, class.ancestors[0])) {
            plan_verify.report(
                "class {s}: inherits `{s}` but the first ancestor is `{s}`",
                .{ class.name, inherits, class.ancestors[0] },
            );
            return error.FactDisagreement;
        }
        if (class.template_ancestry.len != class.ancestors.len + 1) {
            plan_verify.report("class {s}: template ancestry disagrees with ancestors", .{class.name});
            return error.FactDisagreement;
        }
        if (!std.mem.eql(u8, class.template_ancestry[0], class.name)) {
            plan_verify.report("class {s}: template ancestry does not begin at the class", .{class.name});
            return error.FactDisagreement;
        }
        for (class.ancestors, class.template_ancestry[1..]) |ancestor, template_ancestor| {
            if (!std.mem.eql(u8, ancestor, template_ancestor)) {
                plan_verify.report("class {s}: template ancestry disagrees at `{s}`", .{ class.name, ancestor });
                return error.FactDisagreement;
            }
        }
    }
}

fn verifyClassArguments(owner: []const u8, arguments: []const ClassMethodArgument, semantic: *const SemanticTypes) plan_verify.Error!void {
    for (arguments) |argument| {
        try plan_verify.verifyNonEmpty("class argument name", argument.name);
        try plan_verify.verifyNonEmpty("class argument type", argument.type);
        try plan_verify.verifySemanticId(semantic, argument.semantic_id);
    }
    try plan_verify.verifyDefaultOrder(owner, arguments);
}

fn verifyMethodDefaults(
    kind: []const u8,
    owner: []const u8,
    name: []const u8,
    is_vararg: bool,
    is_virtual: bool,
    arguments: anytype,
) plan_verify.Error!void {
    if (!is_vararg and !is_virtual) return;
    for (arguments) |argument| {
        const default_value = argument.default_value orelse continue;
        if (is_vararg) {
            plan_verify.report(
                "{s} {s}.{s}: argument `{s}` has default value `{s}`; a vararg wrapper writes every fixed argument as required and cannot forward it",
                .{ kind, owner, name, argument.name, default_value },
            );
            return error.UnsupportedVarargDefault;
        }
        plan_verify.report(
            "{s} {s}.{s}: argument `{s}` has default value `{s}`; a virtual hook has no options struct to render it",
            .{ kind, owner, name, argument.name, default_value },
        );
        return error.UnsupportedVirtualDefault;
    }
}

fn verifyGlobals(globals: Globals) plan_verify.Error!void {
    for (globals.constants) |constant| try plan_verify.verifyNonEmpty("global constant name", constant.name);
    for (globals.enums) |enumeration| {
        try plan_verify.verifyNonEmpty("global enum name", enumeration.name);
        for (enumeration.values) |value| {
            try plan_verify.verifyNonEmpty("global enum value name", value.name);
            if (enumeration.is_bitfield and value.value < 0) {
                plan_verify.report("global bitfield {s}: variant {s} is negative", .{ enumeration.name, value.name });
                return error.FactDisagreement;
            }
        }
    }
}

fn verifyNativeStructures(structures: []const NativeStructure, semantic: *const SemanticTypes) plan_verify.Error!void {
    for (structures) |structure| {
        try plan_verify.verifyNonEmpty("native structure name", structure.name);
        for (structure.members) |member| {
            try plan_verify.verifyNonEmpty("native member name", member.name);
            const id = member.semantic_id orelse {
                plan_verify.report("native structure {s} member {s}: missing semantic type id", .{ structure.name, member.name });
                return error.EmptyFact;
            };
            try plan_verify.verifySemanticId(semantic, id);
            if (!nativeTypeMatches(member.type, semantic.ref(id))) {
                plan_verify.report(
                    "native structure {s} member {s}: classified type disagrees with semantic type {d}",
                    .{ structure.name, member.name, @backingInt(id) },
                );
                return error.FactDisagreement;
            }
            if (member.array_len) |length| {
                if (length == 0) {
                    plan_verify.report("native structure {s} member {s}: zero-length array", .{ structure.name, member.name });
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

fn verifySingletons(singletons: []const Singleton) plan_verify.Error!void {
    for (singletons) |singleton| {
        try plan_verify.verifyNonEmpty("singleton name", singleton.name);
        try plan_verify.verifyNonEmpty("singleton class name", singleton.class.name);
    }
}

fn verifyUtilityFunctions(functions: []const UtilityFunction, semantic: *const SemanticTypes) plan_verify.Error!void {
    for (functions) |function| {
        try plan_verify.verifyNonEmpty("utility function name", function.name);
        try plan_verify.verifyNonEmpty("utility function category", function.category);
        for (function.arguments) |argument| {
            try plan_verify.verifyNonEmpty("utility argument name", argument.name);
            try verifyUtilityUse(argument.type_use, semantic);
        }
        try verifyUtilityUse(function.returns, semantic);
    }
}

fn verifyUtilityUse(use: TypeUse, semantic: *const SemanticTypes) plan_verify.Error!void {
    try plan_verify.verifyNonEmpty("utility type use spelling", use.raw);
    try plan_verify.verifySemanticScalar(semantic, use.semantic_id, use.scalar);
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

const lowered_module = @import("lowered.zig");
const Lowered = lowered_module.Lowered;
const Builtin = lowered_module.Builtin;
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
const plan_verify = @import("plan_verify.zig");
const semantic_types = @import("types/semantic.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const SemanticTypes = semantic_types.SemanticTypes;
const type_ref = @import("types/ref.zig");
const TypeRef = type_ref.TypeRef;
