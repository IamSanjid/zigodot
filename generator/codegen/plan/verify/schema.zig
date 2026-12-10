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

    try verifyBuiltinOrder(plan, api.catalog);
    try shared_verify.expectCount("native structures", plan.native_structures.len, schema.native_structures.len);
    try shared_verify.expectCount("singletons", plan.singletons.len, schema.singletons.len);
    try shared_verify.expectCount("utility functions", plan.utility_functions.len, schema.utility_functions.len);
    try shared_verify.expectCount("classes", plan.classes.len, resolver.infos.len);
    try shared_verify.expectCount("global constants", plan.globals.constants.len, schema.global_constants.len);
    try shared_verify.expectCount("global enums", plan.globals.enums.len, schema.global_enums.len);
    try shared_schema.verifyGlobals(plan.globals, schema, .absent);

    try shared_verify.verifyTypePool(&plan.types);

    const sizes = schema.sizesFor(@tagName(api.config));
    const offsets = schema.offsetsFor(@tagName(api.config));

    for (plan.builtins, api.catalog) |builtin, entry| {
        diagnostics.beginDeclaration(.builtin, builtin.name);
        try verifyBuiltin(&plan.types, builtin, resolver.builtinClass(entry.name), sizes, offsets, resolver.arena, io, options, templates);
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
    pool: *const TypePool,
    builtin: Builtin,
    declared: ?*const model.BuiltinClass,
    sizes: ?[]const model.Size,
    offsets: ?[]const model.ClassOffsets,
    arena: Allocator,
    io: Io,
    options: Options,
    templates: *const template_mod.Set,
) !void {
    const builtin_name = builtin.name;
    var file_buffer: [256]u8 = undefined;
    var fixed: Io.Writer = .fixed(&file_buffer);
    names.writeSnake(&fixed, builtin_name) catch {
        return fail("builtin {s}: file name exceeds the verifier buffer", .{builtin_name});
    };
    if (!std.mem.eql(u8, builtin.file_name, fixed.buffered())) {
        return fail(
            "builtin {s}: planned file name `{s}`, schema spells `{s}`",
            .{ builtin_name, builtin.file_name, fixed.buffered() },
        );
    }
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

    if (builtin.alignment != 0) {
        return fail(
            "builtin {s}: planned alignment {d}, codegen plans carry none",
            .{ builtin_name, builtin.alignment },
        );
    }
    for (builtin.enums) |class_enum| {
        if (class_enum.binding_path.len != 0) {
            return fail(
                "builtin {s} enum {s}: planned binding path `{s}`, codegen plans carry none",
                .{ builtin_name, class_enum.name, class_enum.binding_path },
            );
        }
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
                    try shared_verify.verifyTypeId(pool, type_id);
                    const resolved = pool.resolved(type_id);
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
                    accountResolvedImports(&expected_imports, pool.resolved(type_id));
                }
            }
        }
    }
    for (builtin.methods) |method| {
        if (method.vararg_return != null) {
            return fail(
                "builtin {s} method {s}: planned vararg return is present, codegen plans carry none",
                .{ builtin_name, method.name },
            );
        }
        const expected_has_options = !method.is_vararg and plan_mod.argumentsHaveDefault(method.arguments);
        if (method.has_options != expected_has_options) {
            return fail(
                "builtin {s} method {s}: has_options is {}, argument defaults say {}",
                .{ builtin_name, method.name, method.has_options, expected_has_options },
            );
        }
        try shared_verify.verifyTypeUse(pool, method.returns);
        accountImports(&expected_imports, pool, method.returns);
        for (method.arguments) |argument| {
            try shared_verify.verifyTypeUse(pool, argument.type_use);
            accountImports(&expected_imports, pool, argument.type_use);
            try verifyArgumentDefault(builtin_name, method.name, argument);
        }
    }
    for (builtin.constructors) |constructor| {
        for (constructor.arguments) |argument| {
            try shared_verify.verifyTypeUse(pool, argument.type_use);
            accountImports(&expected_imports, pool, argument.type_use);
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
        try shared_verify.verifyTypeUse(pool, operator.returns);
        accountImports(&expected_imports, pool, operator.returns);
        if (operator.right) |right| {
            try shared_verify.verifyTypeUse(pool, right);
            accountImports(&expected_imports, pool, right);
        }
    }
    const custom_relative = try class_path.customBuiltinPath(arena, builtin.file_name);
    const sections = (try custom_code.read(arena, io, options.custom_root, custom_relative, options.custom_cache)) orelse custom_code.Sections{};
    const active_templates = try templates.*.filtered(arena, .builtin, builtin_name, &.{});
    try accountBuiltinFlags(arena, &expected_imports, &builtin, sections, &active_templates);
    if (!importsEqual(builtin.imports, expected_imports)) {
        return fail(
            "builtin {s}: planned imports {{classes={}, enums={}, native={}, std={}, variant_args={}}}, plan surfaces require {{classes={}, enums={}, native={}, std={}, variant_args={}}}",
            .{
                builtin_name,
                builtin.imports.classes,
                builtin.imports.enums,
                builtin.imports.native,
                builtin.imports.std,
                builtin.imports.variant_args,
                expected_imports.classes,
                expected_imports.enums,
                expected_imports.native,
                expected_imports.std,
                expected_imports.variant_args,
            },
        );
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
        lowering.countNativeMembers(declared.format),
    );
    for (planned.members) |member| {
        if (member.zig.len != 0) {
            return fail(
                "native structure {s}: member {s} carries a Zig spelling `{s}`, codegen plans carry none",
                .{ planned.name, member.name, member.zig },
            );
        }
        if (member.type == null) {
            return fail(
                "native structure {s}: member {s} carries no lowered member type",
                .{ planned.name, member.name },
            );
        }
    }
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const model = @import("../../../model/Api.zig");
const Api = model.Api;
const builtin_catalog = @import("../../../model/builtin_catalog.zig");
const class_path = @import("../../../model/class_path.zig");
const declaration = @import("../../../model/decl.zig");
const lowering = @import("../../../model/lowering.zig");
const names = @import("../../../model/names.zig");
const shared_verify = @import("../../../model/verify/plan.zig");
const shared_exposure = @import("../../../model/verify/exposure.zig");
const shared_schema = @import("../../../model/verify/schema.zig");
const verifyBuiltinShell = shared_schema.verifyBuiltinShell;
const verifySingleton = shared_schema.verifySingleton;
const verifyUtilityFunction = shared_schema.verifyUtilityFunction;
const TypePool = @import("../../../model/types/pool.zig").TypePool;
const Options = @import("../../Options.zig");

const plan_mod = @import("../../plan.zig");
const Plan = plan_mod.Plan;
const Builtin = plan_mod.Builtin;
const Declaration = plan_mod.Declaration;
const Imports = plan_mod.Imports;
const NativeStructure = plan_mod.NativeStructure;

const helpers = @import("facts.zig");
const fail = helpers.fail;
const importsEqual = helpers.importsEqual;
const verifyArgumentDefault = helpers.verifyArgumentDefault;

const shared_build = @import("../imports.zig");
const custom_code = @import("../../custom.zig");
const template_mod = @import("../../templates.zig");
const accountBuiltinFlags = shared_build.accountBuiltinFlags;
const accountImports = shared_build.accountImports;
const accountResolvedImports = shared_build.accountResolvedImports;
const isHandwritten = shared_build.isHandwritten;

const verify_class = @import("class.zig");
const verifyClass = verify_class.verifyClass;
