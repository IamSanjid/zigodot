pub fn verifyAgainstSchema(
    plan: *const Plan,
    api: *const Api,
    diagnostics: *shared_verify.Diagnostics,
    io: Io,
    options: Options,
    templates: *const template_mod.Set,
) !void {
    const schema = api.schema;
    const resolver = &api.resolver;

    try shared_verify.expectCount("builtins", plan.builtins.len, api.catalog.len);
    try shared_verify.expectCount("native structures", plan.native_structures.len, schema.native_structures.len);
    try shared_verify.expectCount("singletons", plan.singletons.len, schema.singletons.len);
    try shared_verify.expectCount("utility functions", plan.utility_functions.len, schema.utility_functions.len);
    try shared_verify.expectCount("classes", plan.classes.len, resolver.infos.len);
    try shared_verify.expectCount("global constants", plan.globals.constants.len, schema.global_constants.len);
    try shared_verify.expectCount("global enums", plan.globals.enums.len, schema.global_enums.len);
    try shared_schema.verifyGlobals(plan.globals, schema, .generated);

    try shared_verify.verifyTypePool(&plan.types);

    const offsets = schema.offsetsFor(@tagName(api.config)) orelse {
        shared_verify.report("No builtin_class_member_offsets entry for {s}", .{@tagName(api.config)});
        return error.MissingBuildConfiguration;
    };

    for (plan.builtins, api.catalog) |builtin, entry| {
        diagnostics.beginDeclaration(.builtin, builtin.name);
        try verifyBuiltin(&plan.types, api, builtin, entry, offsets);
    }
    for (plan.native_structures, schema.native_structures) |structure, declared| {
        diagnostics.beginDeclaration(.native_structure, structure.name);
        try verifyNativeStructure(structure, declared);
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
        try verifyClass(&plan.types, api, plan, class, io, options, templates);
    }
    try shared_exposure.verifySharedClassArguments(plan);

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

fn verifyBuiltin(
    pool: *const TypePool,
    api: *const Api,
    builtin: Builtin,
    entry: builtin_catalog.Entry,
    offsets: []const model.ClassOffsets,
) !void {
    if (!std.mem.eql(u8, builtin.name, entry.name)) {
        return fail("builtin `{s}` was planned for catalog entry `{s}`", .{ builtin.name, entry.name });
    }
    var file_buffer: [256]u8 = undefined;
    var fixed: Io.Writer = .fixed(&file_buffer);
    names.writeSnake(&fixed, entry.name) catch {
        return fail("builtin {s}: file name exceeds the verifier buffer", .{entry.name});
    };
    if (!std.mem.eql(u8, builtin.file_name, fixed.buffered())) {
        return fail(
            "builtin {s}: planned file name `{s}`, schema spells `{s}`",
            .{ entry.name, builtin.file_name, fixed.buffered() },
        );
    }
    const declared = api.resolver.builtinClass(entry.name);
    if (declared) |class| {
        try verifyBuiltinShell(builtin, class);
    } else if (builtin.docs.brief != null or builtin.docs.description != null or
        builtin.has_destructor or builtin.methods.len != 0 or builtin.constructors.len != 0 or
        builtin.operators.len != 0 or builtin.enums.len != 0)
    {
        return fail("builtin {s}: custom-only catalog entry carries declared class facts", .{entry.name});
    }
    if (builtin.size != entry.size) {
        return fail("builtin {s}: planned size {any}, catalog size {d}", .{ entry.name, builtin.size, entry.size });
    }
    if (builtin.top_level) {
        return fail("builtin {s}: planned top_level is set, bindgen plans carry none", .{entry.name});
    }
    if (builtin.self_type.len != 0) {
        return fail(
            "builtin {s}: planned self type `{s}`, bindgen plans carry none",
            .{ entry.name, builtin.self_type },
        );
    }
    for (builtin.enums) |class_enum| {
        if (class_enum.binding_path.len != 0) {
            return fail(
                "builtin {s} enum {s}: planned binding path `{s}`, bindgen plans carry none",
                .{ entry.name, class_enum.name, class_enum.binding_path },
            );
        }
    }
    const expected_alignment = type_rules.builtinAlignment(api.config, entry.name);
    if (builtin.alignment != expected_alignment) {
        return fail(
            "builtin {s}: planned alignment {d}, build configuration {s} requires {d}",
            .{ entry.name, builtin.alignment, @tagName(api.config), expected_alignment },
        );
    }

    const expected_layout: ?[]const model.MemberOffset = if (declared != null)
        builtin_catalog.findOffsets(offsets, entry.name)
    else
        null;
    if (builtin.layout) |members| {
        const expected = expected_layout orelse return fail(
            "builtin {s}: layout planned without matching builtin_class_member_offsets entry",
            .{entry.name},
        );
        try shared_verify.expectCount("builtin layout members", members.len, expected.len);
        for (members, expected) |member, decl| {
            if (!std.mem.eql(u8, member.name, decl.member)) {
                return fail(
                    "builtin {s}: layout member `{s}`, offset entry `{s}`",
                    .{ entry.name, member.name, decl.member },
                );
            }
            if (member.offset != decl.offset) {
                return fail(
                    "builtin {s} member {s}: planned offset {d}, offset entry has {d}",
                    .{ entry.name, decl.member, member.offset, decl.offset },
                );
            }
            switch (member.member_type) {
                .builtin => |name| {
                    const type_id = member.type_id orelse return fail(
                        "builtin {s} member {s}: declared builtin `{s}` has no interned type id",
                        .{ entry.name, decl.member, name },
                    );
                    try shared_verify.verifyTypeId(pool, type_id);
                    const resolved = pool.resolved(type_id);
                    const resolved_name = resolved.ref.builtinName() orelse return fail(
                        "builtin {s} member {s}: interned type `{s}` is not a declared builtin",
                        .{ entry.name, decl.member, resolved.zig },
                    );
                    if (!std.mem.eql(u8, resolved_name, name)) {
                        return fail(
                            "builtin {s} member {s}: meta `{s}` interned as `{s}`",
                            .{ entry.name, decl.member, name, resolved_name },
                        );
                    }
                },
                else => if (member.type_id != null) {
                    return fail(
                        "builtin {s} member {s}: scalar member carries a builtin type id",
                        .{ entry.name, decl.member },
                    );
                },
            }
        }
    } else if (expected_layout != null) {
        return fail("builtin {s}: offset entry has no planned layout", .{entry.name});
    }

    var expected_imports: Imports = .{};
    for (builtin.methods) |method| {
        try shared_verify.verifyScalarTypeUse(pool, method.returns);
        try verifyResultInit(pool, entry.name, method.name, method.returns);
        const expected_has_options = !method.is_vararg and
            plan_mod.argumentsHaveDefault(method.arguments);
        if (method.has_options != expected_has_options) {
            return fail(
                "builtin {s} method {s}: has_options is {}, option fields require {}",
                .{ entry.name, method.name, method.has_options, expected_has_options },
            );
        }
        accountImports(&expected_imports, pool, method.returns);
        for (method.arguments) |argument| {
            try shared_verify.verifyScalarTypeUse(pool, argument.type_use);
            try verifyBuiltinArgumentDefault(entry.name, method.name, argument);
            accountImports(&expected_imports, pool, argument.type_use);
        }
    }
    for (builtin.constructors) |constructor| {
        for (constructor.arguments) |argument| {
            try shared_verify.verifyScalarTypeUse(pool, argument.type_use);
            try verifyBuiltinArgumentDefault(entry.name, "constructor", argument);
            accountImports(&expected_imports, pool, argument.type_use);
        }
    }
    for (builtin.operators) |operator| {
        try shared_verify.verifyScalarTypeUse(pool, operator.returns);
        try verifyResultInit(pool, entry.name, operator.name, operator.returns);
        accountImports(&expected_imports, pool, operator.returns);
        if (operator.right) |right| {
            try shared_verify.verifyScalarTypeUse(pool, right);
            accountImports(&expected_imports, pool, right);
        }
    }
    expected_imports.lazy = builtinUsesLazy(
        builtin.has_destructor,
        builtin.constructors.len,
        builtin.operators.len,
        builtin.methods,
    );
    if (!importsEqual(builtin.imports, expected_imports)) {
        return fail(
            "builtin {s}: planned imports {{classes={}, enums={}, native={}, interface={}, lazy={}}}, signatures require {{classes={}, enums={}, native={}, interface={}, lazy={}}}",
            .{
                entry.name,
                builtin.imports.classes,
                builtin.imports.enums,
                builtin.imports.native,
                builtin.imports.interface,
                builtin.imports.lazy,
                expected_imports.classes,
                expected_imports.enums,
                expected_imports.native,
                expected_imports.interface,
                expected_imports.lazy,
            },
        );
    }
}

fn verifyBuiltinArgumentDefault(owner: []const u8, member: []const u8, argument: Argument) !void {
    const planned = argument.default orelse return;
    try shared_verify.verifyDefaultFacts(
        argument.type,
        planned.parsed,
        planned.value,
        planned.inline_default,
        "{s} {s} argument {s}",
        .{ owner, member, argument.name },
        "planned literal",
    );
    const expected_deinit = defaults.needsDeinit(argument.type, planned.parsed);
    if (planned.needs_deinit != expected_deinit) {
        return fail(
            "{s} {s} argument {s}: needs_deinit is {}, shared policy says {}",
            .{ owner, member, argument.name, planned.needs_deinit, expected_deinit },
        );
    }
    const expected_empty = defaults.isEmptyConstructor(planned.parsed);
    if (planned.empty_constructor != expected_empty) {
        return fail(
            "{s} {s} argument {s}: empty_constructor is {}, shared policy says {}",
            .{ owner, member, argument.name, planned.empty_constructor, expected_empty },
        );
    }
}

fn verifyNativeStructure(structure: NativeStructure, declared: model.NativeStructure) !void {
    if (structure.name.len == 0) return fail("native structure with an empty name", .{});
    if (!std.mem.eql(u8, structure.name, declared.name)) {
        return fail(
            "native structure `{s}` planned out of schema order (`{s}`)",
            .{ structure.name, declared.name },
        );
    }

    try shared_verify.expectCount(
        "native structure members",
        structure.members.len,
        lowering.countNativeMembers(declared.format),
    );
    for (structure.members) |member| {
        if (member.name.len == 0) return fail("native structure {s}: member with an empty name", .{structure.name});
        if (member.zig.len == 0) return fail("native structure {s}: member {s} has no Zig spelling", .{ structure.name, member.name });
        if (member.type != null) {
            return fail(
                "native structure {s}: member {s} carries a lowered member type, bindgen plans carry none",
                .{ structure.name, member.name },
            );
        }
    }
}

fn verifyUtilityFunction(
    pool: *const TypePool,
    function: UtilityFunction,
    declared: model.UtilityFunction,
) !void {
    try shared_schema.verifyUtilityFunction(pool, function, declared);
    try verifyResultInit(pool, "utility", function.name, function.returns);
}

const std = @import("std");
const Io = std.Io;

const builtin_catalog = @import("../../../model/builtin_catalog.zig");
const declaration = @import("../../../model/decl.zig");
const defaults = @import("../../../model/defaults.zig");
const lowering = @import("../../../model/lowering.zig");
const model = @import("../../../model/Api.zig");
const names = @import("../../../model/names.zig");
const shared_verify = @import("../../../model/verify/plan.zig");
const shared_exposure = @import("../../../model/verify/exposure.zig");
const shared_schema = @import("../../../model/verify/schema.zig");
const verifyBuiltinShell = shared_schema.verifyBuiltinShell;
const verifySingleton = shared_schema.verifySingleton;

const Api = model.Api;
const TypePool = @import("../../../model/types/pool.zig").TypePool;
const Options = @import("../../Options.zig");

const plan_mod = @import("../../plan.zig");
const Plan = plan_mod.Plan;
const Argument = plan_mod.Argument;
const Builtin = plan_mod.Builtin;
const Declaration = plan_mod.Declaration;
const Imports = plan_mod.Imports;
const NativeStructure = plan_mod.NativeStructure;
const UtilityFunction = plan_mod.UtilityFunction;

const helpers = @import("facts.zig");
const fail = helpers.fail;
const importsEqual = helpers.importsEqual;
const verifyResultInit = helpers.verifyResultInit;

const shared_build = @import("../imports.zig");
const template_mod = @import("../../templates.zig");
const builtinUsesLazy = shared_build.builtinUsesLazy;
const accountImports = shared_build.accountImports;

const verify_class = @import("class.zig");
const verifyClass = verify_class.verifyClass;

const type_rules = @import("../../../model/types/rules.zig");
