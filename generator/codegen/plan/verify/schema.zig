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
    try verifyGlobals(plan.globals, schema);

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
            try shared_exposure.expectSharedArguments(
                "method",
                class.name,
                owned.name,
                view.arguments.len,
                @intFromPtr(view.arguments.ptr),
                owned.arguments.len,
                @intFromPtr(owned.arguments.ptr),
            );
            try shared_exposure.expectSharedReturns(
                "method",
                class.name,
                owned.name,
                @intFromPtr(view.returns),
                @intFromPtr(owned.returns),
            );
        }
        for (class.virtual_exposures) |exposure| {
            if (exposure.owner_class_index >= plan.classes.len or
                exposure.member_index >= plan.classes[exposure.owner_class_index].virtuals.len)
            {
                return fail("class {s} virtual exposure: owner entry is out of bounds", .{class.name});
            }
            const owned = plan.classes[exposure.owner_class_index].virtuals[exposure.member_index];
            const view = exposedVirtual(plan.classes, exposure);
            try shared_exposure.expectSharedArguments(
                "virtual",
                class.name,
                owned.name,
                view.arguments.len,
                @intFromPtr(view.arguments.ptr),
                owned.arguments.len,
                @intFromPtr(owned.arguments.ptr),
            );
            try shared_exposure.expectSharedReturns(
                "virtual",
                class.name,
                owned.name,
                @intFromPtr(view.returns),
                @intFromPtr(owned.returns),
            );
        }
        for (class.signal_exposures) |exposure| {
            if (exposure.owner_class_index >= plan.classes.len or
                exposure.member_index >= plan.classes[exposure.owner_class_index].signals.len)
            {
                return fail("class {s} signal exposure: owner entry is out of bounds", .{class.name});
            }
            const owned = plan.classes[exposure.owner_class_index].signals[exposure.member_index];
            const view = exposedSignal(plan.classes, exposure);
            try shared_exposure.expectSharedArguments(
                "signal",
                class.name,
                owned.name,
                view.arguments.len,
                @intFromPtr(view.arguments.ptr),
                owned.arguments.len,
                @intFromPtr(owned.arguments.ptr),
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

fn builtinShellView(arena: Allocator, builtin: Builtin) !BuiltinShellView {
    const methods = try arena.alloc(BuiltinShellView.MethodFact, builtin.methods.len);
    for (builtin.methods, methods) |method, *fact| {
        fact.* = .{
            .name = method.name,
            .description = method.description,
            .is_vararg = method.is_vararg,
            .is_const = method.is_const,
            .is_static = method.is_static,
            .hash = method.hash,
            .hash_compatibility = method.hash_compatibility,
            .arguments = method.arguments,
        };
    }
    return .{
        .name = builtin.name,
        .docs = builtin.docs,
        .has_destructor = builtin.has_destructor,
        .methods = methods,
        .constructors = builtin.constructors,
        .operators = builtin.operators,
        .enums = builtin.enums,
    };
}

fn verifyBuiltin(
    type_pool_value: *const TypePool,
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
        try verifyBuiltinShell(try builtinShellView(arena, builtin), class);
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
        const expected_has_options = !method.is_vararg and plan_mod.argumentsHaveDefault(method.arguments);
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
    const custom_relative = try std.fmt.allocPrint(arena, "builtins/{s}.zig", .{builtin.file_name});
    const sections = (try custom_code.read(arena, io, custom_relative, options.custom_cache)) orelse custom_code.Sections{};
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
        lowered.countNativeMembers(declared.format),
    );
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
const names = @import("../../../model/names.zig");
const shared_verify = @import("../../../model/verify/plan.zig");
const shared_exposure = @import("../../../model/verify/exposure.zig");
const shared_schema = @import("../../../model/verify/schema.zig");
const verifyBuiltinShell = shared_schema.verifyBuiltinShell;
const BuiltinShellView = shared_schema.BuiltinShellView;
const verifySingleton = shared_schema.verifySingleton;
const verifyUtilityFunction = shared_schema.verifyUtilityFunction;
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
const custom_code = @import("../../custom.zig");
const template_mod = @import("../../templates.zig");
const accountBuiltinFlags = shared_build.accountBuiltinFlags;
const ClassImportBuilder = shared_build.ClassImportBuilder;
const accountClassImports = shared_build.accountClassImports;
const accountImports = shared_build.accountImports;
const accountResolvedImports = shared_build.accountResolvedImports;
const containsName = shared_build.containsName;
const isHandwritten = shared_build.isHandwritten;

const plan_class = @import("class.zig");
const verifyClass = plan_class.verifyClass;
