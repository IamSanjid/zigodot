pub fn verifyAgainstSchema(plan: *const Plan, api: *const Api, diagnostics: *shared_verify.Diagnostics) !void {
    const schema = api.schema;
    const resolver = &api.resolver;

    try verifyBuiltinOrder(plan, api.catalog);
    try shared_verify.expectCount("native structures", plan.native_structures.len, schema.native_structures.len);
    try shared_verify.expectCount("singletons", plan.singletons.len, schema.singletons.len);
    try shared_verify.expectCount("utility functions", plan.utility_functions.len, schema.utility_functions.len);
    try shared_verify.expectCount("classes", plan.classes.len, resolver.infos.len);
    try shared_verify.expectCount("global constants", plan.globals.constants.len, schema.global_constants.len);
    try shared_verify.expectCount("global enums", plan.globals.enums.len, schema.global_enums.len);
    try verifyGlobals(plan.globals, schema);

    try shared_verify.verifyTypePool(&plan.types);

    const sizes = schema.sizesFor(@tagName(api.config));
    const offsets = schema.offsetsFor(@tagName(api.config));

    for (plan.builtins, api.catalog) |builtin, entry| {
        diagnostics.beginDeclaration(.builtin, builtin.name);
        try verifyBuiltin(&plan.types, builtin, resolver.builtinClass(entry.name), sizes, offsets);
    }
    for (plan.native_structures, schema.native_structures) |planned, declared| {
        diagnostics.beginDeclaration(.native_structure, planned.name);
        try verifyNativeStructure(planned, declared);
    }
    for (plan.singletons, schema.singletons) |singleton, declared| {
        diagnostics.beginDeclaration(.singleton, singleton.name);
        try verifySingleton(resolver, singleton, declared);
    }
    for (plan.utility_functions, schema.utility_functions) |function, declared| {
        diagnostics.beginDeclaration(.utility_function, function.name);
        try verifyUtilityFunction(&plan.types, function, declared);
    }
    for (plan.classes) |class| {
        diagnostics.beginDeclaration(.class, class.name);
        try verifyClass(&plan.types, api, plan, class);
    }
    try verifySharedClassArguments(plan);

    try declaration.verifyList(Declaration, plan.declarations, .{
        .builtin = plan.builtins,
        .class = plan.classes,
        .global_constant = plan.globals.constants,
        .global_enum = plan.globals.enums,
        .native_structure = plan.native_structures,
        .singleton = plan.singletons,
        .utility_function = plan.utility_functions,
    });
}

fn verifySharedClassArguments(plan: *const Plan) !void {
    for (plan.classes) |class| {
        for (class.method_exposures) |exposure| {
            if (exposure.owner_class_index >= plan.classes.len or
                exposure.member_index >= plan.classes[exposure.owner_class_index].methods.len)
            {
                return fail(
                    "class {s} method exposure: owner entry is out of bounds",
                    .{class.name},
                );
            }
            const owned = plan.classes[exposure.owner_class_index].methods[exposure.member_index];
            const view = exposedMethod(plan.classes, exposure);
            try expectSharedArguments("method", class.name, owned.name, view.arguments, owned.arguments);
            try expectSharedReturns("method", class.name, owned.name, view.returns, owned.returns);
        }
        for (class.virtual_exposures) |exposure| {
            if (exposure.owner_class_index >= plan.classes.len or
                exposure.member_index >= plan.classes[exposure.owner_class_index].virtuals.len)
            {
                return fail("class {s} virtual exposure: owner entry is out of bounds", .{class.name});
            }
            const owned = plan.classes[exposure.owner_class_index].virtuals[exposure.member_index];
            const view = exposedVirtual(plan.classes, exposure);
            try expectSharedArguments("virtual", class.name, owned.name, view.arguments, owned.arguments);
            try expectSharedReturns("virtual", class.name, owned.name, view.returns, owned.returns);
        }
        for (class.signal_exposures) |exposure| {
            if (exposure.owner_class_index >= plan.classes.len or
                exposure.member_index >= plan.classes[exposure.owner_class_index].signals.len)
            {
                return fail("class {s} signal exposure: owner entry is out of bounds", .{class.name});
            }
            const owned = plan.classes[exposure.owner_class_index].signals[exposure.member_index];
            const view = exposedSignal(plan.classes, exposure);
            try expectSharedArguments("signal", class.name, owned.name, view.arguments, owned.arguments);
        }
    }
}

fn expectSharedArguments(
    comptime kind: []const u8,
    class_name: []const u8,
    member_name: []const u8,
    borrowed: anytype,
    owned: @TypeOf(borrowed),
) !void {
    if (borrowed.len != owned.len) {
        return fail(
            "class {s} {s} {s}: inherited argument count {d}, declaring entry has {d}",
            .{ class_name, kind, member_name, borrowed.len, owned.len },
        );
    }
    if (borrowed.len != 0 and @intFromPtr(borrowed.ptr) != @intFromPtr(owned.ptr)) {
        return fail(
            "class {s} {s} {s}: inherited arguments are a copy, not the declaring entry's slice",
            .{ class_name, kind, member_name },
        );
    }
}

fn expectSharedReturns(
    comptime kind: []const u8,
    class_name: []const u8,
    member_name: []const u8,
    borrowed: anytype,
    owned: @TypeOf(borrowed),
) !void {
    if (@intFromPtr(borrowed) != @intFromPtr(owned)) {
        return fail(
            "class {s} {s} {s}: inherited return spec is a copy, not the declaring entry's",
            .{ class_name, kind, member_name },
        );
    }
}

fn verifyGlobals(globals: Globals, schema: Schema) !void {
    for (globals.constants, schema.global_constants) |planned, declared| {
        if (!std.mem.eql(u8, planned.name, declared.name)) {
            return fail(
                "global constant `{s}` planned out of schema order (`{s}`)",
                .{ planned.name, declared.name },
            );
        }
        if (planned.value != declared.value) {
            return fail(
                "global constant {s}: planned value {d}, declaration has {d}",
                .{ declared.name, planned.value, declared.value },
            );
        }
    }
    for (globals.enums, schema.global_enums) |planned, declared| {
        if (!std.mem.eql(u8, planned.name, declared.name)) {
            return fail(
                "global enum `{s}` planned out of schema order (`{s}`)",
                .{ planned.name, declared.name },
            );
        }
    }
}

fn verifyBuiltinOrder(plan: *const Plan, catalog: []const builtin_catalog.Entry) !void {
    try shared_verify.expectCount("builtins", plan.builtins.len, catalog.len);
    for (catalog, 0..) |entry, index| {
        const planned = plan.builtins[index];
        if (!std.mem.eql(u8, planned.name, entry.name)) {
            return fail(
                "builtin {d} is `{s}`, catalog order requires `{s}`",
                .{ index, planned.name, entry.name },
            );
        }
    }
}

fn verifyBuiltin(
    type_pool_value: *const TypePool,
    builtin: Builtin,
    declared: ?*const model.BuiltinClass,
    sizes: ?[]const model.Size,
    offsets: ?[]const model.ClassOffsets,
) !void {
    const builtin_name = builtin.name;
    if (declared) |class| {
        try verifyBuiltinShell(builtin, class);
    }
    const expected_top_level = isHandwritten(builtin_name);
    if (builtin.top_level != expected_top_level) {
        return fail(
            "builtin {s}: planned top_level {}, handwritten-trait table says {}",
            .{ builtin_name, builtin.top_level, expected_top_level },
        );
    }
    if (builtin.top_level) {
        const prefix = "builtins.";
        if (!std.mem.startsWith(u8, builtin.self_type, prefix) or
            !std.mem.eql(u8, builtin.self_type[prefix.len..], builtin_name))
        {
            return fail(
                "builtin {s}: top-level self type `{s}` is not `builtins.{s}`",
                .{ builtin_name, builtin.self_type, builtin_name },
            );
        }
    } else if (!std.mem.eql(u8, builtin.self_type, builtin_name)) {
        return fail("builtin {s}: self type `{s}`", .{ builtin_name, builtin.self_type });
    }

    const expected_size: ?usize = builtin_catalog.findSize(sizes, builtin_name);
    if (builtin.size != expected_size) {
        return fail(
            "builtin {s}: planned size {any}, build configuration declares {any}",
            .{ builtin_name, builtin.size, expected_size },
        );
    }

    const expected_layout: ?[]const model.MemberOffset = builtin_catalog.findOffsets(offsets, builtin_name);
    if (builtin.layout) |members| {
        const expected = expected_layout orelse return fail(
            "builtin {s}: layout planned without a matching builtin_class_member_offsets entry",
            .{builtin_name},
        );
        try shared_verify.expectCount("builtin layout members", members.len, expected.len);
        for (members, expected) |member, decl| {
            if (!std.mem.eql(u8, member.name, decl.member)) {
                return fail(
                    "builtin {s}: layout member `{s}`, offset entry `{s}`",
                    .{ builtin_name, member.name, decl.member },
                );
            }
            if (member.offset != decl.offset) {
                return fail(
                    "builtin {s} member {s}: planned offset {d}, offset entry has {d}",
                    .{ builtin_name, decl.member, member.offset, decl.offset },
                );
            }
            switch (member.member_type) {
                .builtin => |name| {
                    const type_id = member.type_id orelse return fail(
                        "builtin {s} member {s}: declared builtin `{s}` has no interned type id",
                        .{ builtin_name, decl.member, name },
                    );
                    try shared_verify.verifyTypeId(type_pool_value, type_id);
                    const resolved = type_pool_value.resolved(type_id);
                    const resolved_name = resolved.ref.builtinName() orelse return fail(
                        "builtin {s} member {s}: interned type `{s}` is not a declared builtin",
                        .{ builtin_name, decl.member, resolved.zig },
                    );
                    if (!std.mem.eql(u8, resolved_name, name)) {
                        return fail(
                            "builtin {s} member {s}: meta `{s}` interned as `{s}`",
                            .{ builtin_name, decl.member, name, resolved_name },
                        );
                    }
                },
                else => if (member.type_id != null) {
                    return fail(
                        "builtin {s} member {s}: scalar member carries a builtin type id",
                        .{ builtin_name, decl.member },
                    );
                },
            }
        }
    } else if (expected_layout != null) {
        return fail("builtin {s}: offset entry has no planned layout", .{builtin_name});
    }

    var expected_imports: Imports = .{};
    if (!builtin.top_level) {
        if (builtin.layout) |members| {
            for (members) |member| {
                if (member.type_id) |type_id| {
                    accountResolvedImports(&expected_imports, type_pool_value.resolved(type_id));
                }
            }
        }
    }
    for (builtin.methods) |method| {
        const expected_has_options = !method.is_vararg and option_fields.hasBuiltinOptions(method.arguments);
        if (method.has_options != expected_has_options) {
            return fail(
                "builtin {s} method {s}: has_options is {}, argument defaults say {}",
                .{ builtin_name, method.name, method.has_options, expected_has_options },
            );
        }
        try shared_verify.verifyTypeUse(type_pool_value, method.returns);
        accountImports(&expected_imports, type_pool_value, method.returns);
        for (method.arguments) |argument| {
            try shared_verify.verifyTypeUse(type_pool_value, argument.type_use);
            accountImports(&expected_imports, type_pool_value, argument.type_use);
            try verifyArgumentDefault(builtin_name, method.name, argument);
        }
    }
    for (builtin.constructors) |constructor| {
        for (constructor.arguments) |argument| {
            try shared_verify.verifyTypeUse(type_pool_value, argument.type_use);
            accountImports(&expected_imports, type_pool_value, argument.type_use);
            try verifyArgumentDefault(builtin_name, "constructor", argument);
        }
    }
    for (builtin.operators) |operator| {
        if ((operator.right != null) != (operator.right_type != null)) {
            return fail(
                "builtin {s} operator {s}: planned right operand disagrees with the declaration",
                .{ builtin_name, operator.name },
            );
        }
        try shared_verify.verifyTypeUse(type_pool_value, operator.returns);
        accountImports(&expected_imports, type_pool_value, operator.returns);
        if (operator.right) |right| {
            try shared_verify.verifyTypeUse(type_pool_value, right);
            accountImports(&expected_imports, type_pool_value, right);
        }
    }
    if (!importsEqual(builtin.imports, expected_imports)) {
        return fail(
            "builtin {s}: planned imports {{classes={}, enums={}, native={}}}, plan surfaces require {{classes={}, enums={}, native={}}}",
            .{
                builtin_name,
                builtin.imports.classes,
                builtin.imports.enums,
                builtin.imports.native,
                expected_imports.classes,
                expected_imports.enums,
                expected_imports.native,
            },
        );
    }
}

fn verifyBuiltinShell(builtin: Builtin, declared: *const model.BuiltinClass) !void {
    if (!optionalStringsEqual(builtin.docs.brief, declared.brief_description)) {
        return fail("builtin {s}: planned brief description differs from the declaration", .{builtin.name});
    }
    if (!optionalStringsEqual(builtin.docs.description, declared.description)) {
        return fail("builtin {s}: planned description differs from the declaration", .{builtin.name});
    }
    if (builtin.has_destructor != declared.has_destructor) {
        return fail("builtin {s}: planned has_destructor disagrees with the declaration", .{builtin.name});
    }
    try shared_verify.expectCount("builtin methods", builtin.methods.len, declared.methods.len);
    for (builtin.methods, declared.methods) |planned, decl| {
        if (!std.mem.eql(u8, planned.name, decl.name)) {
            return fail("builtin {s}: method `{s}` planned under `{s}`", .{ builtin.name, planned.name, decl.name });
        }
        if (!optionalStringsEqual(planned.description, decl.description)) {
            return fail("builtin {s} method {s}: planned description differs from the declaration", .{ builtin.name, decl.name });
        }
        if (planned.is_vararg != decl.is_vararg or planned.is_const != decl.is_const or
            planned.is_static != decl.is_static)
        {
            return fail("builtin {s} method {s}: planned flags disagree with the declaration", .{ builtin.name, decl.name });
        }
        if (planned.hash != decl.hash or !std.mem.eql(u32, planned.hash_compatibility, decl.hash_compatibility)) {
            return fail("builtin {s} method {s}: planned hashes disagree with the declaration", .{ builtin.name, decl.name });
        }
        try shared_verify.expectCount("builtin method arguments", planned.arguments.len, decl.arguments.len);
        for (planned.arguments, decl.arguments) |argument, declared_argument| {
            try verifyBuiltinArgument(argument, declared_argument, builtin.name, decl.name);
        }
    }
    try shared_verify.expectCount("builtin constructors", builtin.constructors.len, declared.constructors.len);
    for (builtin.constructors, declared.constructors) |planned, decl| {
        if (planned.index != decl.index) {
            return fail("builtin {s}: constructor {d} planned for index {d}", .{ builtin.name, decl.index, planned.index });
        }
        if (!optionalStringsEqual(planned.description, decl.description)) {
            return fail("builtin {s} constructor {d}: planned description differs from the declaration", .{ builtin.name, decl.index });
        }
        try shared_verify.expectCount("builtin constructor arguments", planned.arguments.len, decl.arguments.len);
        for (planned.arguments, decl.arguments) |argument, declared_argument| {
            try verifyBuiltinArgument(argument, declared_argument, builtin.name, "constructor");
        }
    }
    try shared_verify.expectCount("builtin operators", builtin.operators.len, declared.operators.len);
    for (builtin.operators, declared.operators) |planned, decl| {
        if (!std.mem.eql(u8, planned.name, decl.name)) {
            return fail("builtin {s}: operator `{s}` planned under `{s}`", .{ builtin.name, planned.name, decl.name });
        }
        if (!optionalStringsEqual(planned.description, decl.description)) {
            return fail("builtin {s} operator {s}: planned description differs from the declaration", .{ builtin.name, decl.name });
        }
        if (!optionalStringsEqual(planned.right_type, decl.right_type)) {
            return fail("builtin {s} operator {s}: planned right type differs from the declaration", .{ builtin.name, decl.name });
        }
    }
    try shared_verify.expectCount("builtin enums", builtin.enums.len, declared.enums.len);
    for (builtin.enums, declared.enums) |planned, decl| {
        if (!std.mem.eql(u8, planned.name, decl.name)) {
            return fail("builtin {s}: enum `{s}` planned under `{s}`", .{ builtin.name, planned.name, decl.name });
        }
    }
}

fn verifyBuiltinArgument(
    planned: Argument,
    declared: model.Argument,
    owner: []const u8,
    member: []const u8,
) !void {
    if (!std.mem.eql(u8, planned.name, declared.name)) {
        return fail("{s} {s}: argument `{s}` planned under `{s}`", .{ owner, member, planned.name, declared.name });
    }
    if (!std.mem.eql(u8, planned.type, declared.type)) {
        return fail("{s} {s} argument {s}: planned type `{s}`, declaration has `{s}`", .{
            owner, member, declared.name, planned.type, declared.type,
        });
    }
    if ((planned.default == null) != (declared.default_value == null)) {
        return fail("{s} {s} argument {s}: planned default disagrees with the declaration", .{
            owner, member, declared.name,
        });
    }
    if (planned.default) |default| {
        if (!std.mem.eql(u8, default.value, declared.default_value.?)) {
            return fail("{s} {s} argument {s}: planned default `{s}`, declaration has `{s}`", .{
                owner, member, declared.name, default.value, declared.default_value.?,
            });
        }
    }
}

fn verifyNativeStructure(planned: NativeStructure, declared: model.NativeStructure) !void {
    if (!std.mem.eql(u8, planned.name, declared.name)) {
        return fail(
            "native structure re-export `{s}` does not match schema entry `{s}`",
            .{ planned.name, declared.name },
        );
    }
    try shared_verify.expectCount(
        "native structure members",
        planned.members.len,
        lowered.countNativeMembers(declared.format),
    );
}

fn verifySingleton(
    resolver: *const TypeResolver,
    singleton: Singleton,
    declared: model.Singleton,
) !void {
    if (!std.mem.eql(u8, singleton.name, declared.name)) {
        return fail(
            "singleton `{s}` planned out of schema order (`{s}`)",
            .{ singleton.name, declared.name },
        );
    }
    const info = resolver.classInfo(declared.type) orelse return fail(
        "planned singleton {s} names unknown class type {s}",
        .{ singleton.name, declared.type },
    );
    var buf: [256]u8 = undefined;
    var fixed: Io.Writer = .fixed(&buf);
    try class_path.writeQualifiedName(&fixed, info.class);
    if (!std.mem.eql(u8, singleton.class_path, fixed.buffered())) {
        return fail(
            "singleton {s}: planned class path `{s}`, expected `{s}`",
            .{ singleton.name, singleton.class_path, fixed.buffered() },
        );
    }
}

fn verifyUtilityFunction(
    type_pool_value: *const TypePool,
    function: UtilityFunction,
    declared: model.UtilityFunction,
) !void {
    if (!std.mem.eql(u8, function.name, declared.name)) {
        return fail(
            "utility function `{s}` planned out of schema order (`{s}`)",
            .{ function.name, declared.name },
        );
    }
    try shared_verify.expectCount("utility arguments", function.arguments.len, declared.arguments.len);
    for (function.arguments) |argument| {
        try shared_verify.verifyScalarTypeUse(type_pool_value, argument.type_use);
    }
    try shared_verify.verifyScalarTypeUse(type_pool_value, function.returns);
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const model = @import("../../../model/Api.zig");
const Api = model.Api;
const Schema = model.Schema;
const builtin_catalog = @import("../../../model/builtin_catalog.zig");
const declaration = @import("../../../model/decl.zig");
const defaults = @import("../../../model/defaults.zig");
const docs = @import("../../../emit/docs.zig");
const lowered = @import("../../../model/lowered.zig");
const option_fields = @import("../../../model/options.zig");
const shared_verify = @import("../../../model/plan_verify.zig");
const class_path = @import("../../../model/class_path.zig");
const type_resolver = @import("../../../model/types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const TypePool = @import("../../../model/types/pool.zig").TypePool;
const Options = @import("../../Options.zig");

const plan_mod = @import("../../plan.zig");
const Plan = plan_mod.Plan;
const Argument = plan_mod.Argument;
const Builtin = plan_mod.Builtin;
const Class = plan_mod.Class;
const ClassArgument = plan_mod.ClassArgument;
const ClassMethod = plan_mod.ClassMethod;
const ClassMethodExposure = plan_mod.ClassMethodExposure;
const ClassProperty = plan_mod.ClassProperty;
const ClassReturn = plan_mod.ClassReturn;
const ClassVirtual = plan_mod.ClassVirtual;
const Declaration = plan_mod.Declaration;
const Globals = plan_mod.Globals;
const GlobalEnum = plan_mod.GlobalEnum;
const Imports = plan_mod.Imports;
const NativeStructure = plan_mod.NativeStructure;
const OptionField = plan_mod.OptionField;
const Singleton = plan_mod.Singleton;
const TypeUse = plan_mod.TypeUse;
const UtilityFunction = plan_mod.UtilityFunction;
const exposedConstant = plan_mod.exposedConstant;
const exposedMethod = plan_mod.exposedMethod;
const exposedProperty = plan_mod.exposedProperty;
const exposedSignal = plan_mod.exposedSignal;
const exposedVirtual = plan_mod.exposedVirtual;

const helpers = @import("facts.zig");
const fail = helpers.fail;
const importsEqual = helpers.importsEqual;
const optionalStringsEqual = helpers.optionalStringsEqual;
const verifyArgumentDefault = helpers.verifyArgumentDefault;

const shared_build = @import("../imports.zig");
const ClassImportBuilder = shared_build.ClassImportBuilder;
const accountClassImports = shared_build.accountClassImports;
const accountImports = shared_build.accountImports;
const accountResolvedImports = shared_build.accountResolvedImports;
const containsName = shared_build.containsName;
const isHandwritten = shared_build.isHandwritten;
const writeSingletonClassPath = shared_build.writeSingletonClassPath;

const plan_class = @import("class.zig");
const verifyClass = plan_class.verifyClass;
