pub fn verify(
    plan: *const Plan,
    api: *const Api,
    io: Io,
    options: Options,
    templates: *const template_mod.Set,
) !void {
    var bundle: shared_verify.Diagnostics = .{};
    shared_verify.beginBundle(&bundle);
    defer shared_verify.endBundle();

    verifyAgainstSchema(plan, api, &bundle, io, options, templates) catch |err| {
        _ = bundle.finish() catch {};
        return err;
    };
    verifyStructure(plan, &bundle) catch |err| {
        _ = bundle.finish() catch {};
        return err;
    };
}

fn verifyStructure(plan: *const Plan, diagnostics: *shared_verify.Diagnostics) !void {
    try shared_verify.verifyTypePool(&plan.types);

    try declaration.verifyList(Declaration, plan.declarations, .{
        .builtin = plan.builtins,
        .class = plan.classes,
        .global_constant = plan.globals.constants,
        .global_enum = plan.globals.enums,
        .native_structure = plan.native_structures,
        .singleton = plan.singletons,
        .utility_function = plan.utility_functions,
    });

    for (plan.builtins) |builtin| {
        diagnostics.beginDeclaration(.builtin, builtin.name);
        diagnostics.check(builtin.name, "builtin", verifyBuiltinStructure(&plan.types, builtin));
    }
    for (plan.globals.constants) |constant| {
        diagnostics.beginDeclaration(.global_constant, constant.name);
        diagnostics.check(
            constant.name,
            "global constant name",
            shared_verify.verifyNonEmpty("global constant name", constant.name),
        );
    }
    for (plan.globals.enums) |enumeration| {
        diagnostics.beginDeclaration(.global_enum, enumeration.name);
        diagnostics.check(
            enumeration.name,
            "global enum name",
            shared_verify.verifyNonEmpty("global enum name", enumeration.name),
        );
    }
    for (plan.native_structures) |structure| {
        diagnostics.beginDeclaration(.native_structure, structure.name);
        diagnostics.check(structure.name, "native structure", verifyNativeStructureStructure(&plan.types, structure));
    }
    for (plan.singletons) |singleton| {
        diagnostics.beginDeclaration(.singleton, singleton.name);
        diagnostics.check(singleton.name, "singleton name", shared_verify.verifyNonEmpty("singleton name", singleton.name));
        diagnostics.check(
            singleton.name,
            "singleton class path",
            shared_verify.verifyNonEmpty("singleton class path", singleton.class_path),
        );
    }
    for (plan.utility_functions) |function| {
        diagnostics.beginDeclaration(.utility_function, function.name);
        diagnostics.check(function.name, "utility function", verifyUtilityStructure(&plan.types, function));
    }
    for (plan.classes) |class| {
        diagnostics.beginDeclaration(.class, class.name);
        diagnostics.check(class.name, "class", verifyClassStructureFacts(&plan.types, plan.classes, class));
    }
    try diagnostics.finish();
}

fn verifyStructureArguments(pool: *const TypePool, arguments: []const Argument, require_scalar: bool) !void {
    for (arguments) |argument| {
        try shared_verify.verifyProjectedTypeUse(pool, argument.type_use, true, require_scalar);
    }
}

fn verifyUtilityStructureArguments(pool: *const TypePool, arguments: []const UtilityArgument, require_scalar: bool) !void {
    for (arguments) |argument| {
        try shared_verify.verifyProjectedTypeUse(pool, argument.type_use, true, require_scalar);
    }
}

fn verifyBuiltinStructure(pool: *const TypePool, builtin: Builtin) shared_verify.StructureError!void {
    try shared_verify.verifyNonEmpty("builtin name", builtin.name);
    try shared_verify.verifyNonEmpty("builtin self type", builtin.self_type);
    if (builtin.layout) |members| {
        for (members) |member| {
            try shared_verify.verifyNonEmpty("builtin member name", member.name);
            try shared_verify.verifyBuiltinMemberType(pool, member);
        }
    }
    for (builtin.methods) |method| {
        try shared_verify.verifyNonEmpty("builtin method name", method.name);
        try verifyStructureArguments(pool, method.arguments, false);
        for (method.arguments) |argument| {
            if (argument.default) |default| try shared_verify.verifyInlineDefaultLiteral(
                default.value,
                default.inline_default,
                default.inline_zig,
            );
        }
        try shared_verify.verifyProjectedTypeUse(pool, method.returns, true, false);
        const expected_options = !method.is_vararg and plan_mod.argumentsHaveDefault(method.arguments);
        if (method.has_options != expected_options) {
            shared_verify.report(
                "builtin method {s}.{s}: has_options = {}, planned defaults require {}",
                .{ builtin.name, method.name, method.has_options, expected_options },
            );
            return error.FactDisagreement;
        }
    }
    for (builtin.constructors) |constructor| {
        try verifyStructureArguments(pool, constructor.arguments, false);
        for (constructor.arguments) |argument| {
            if (argument.default) |default| try shared_verify.verifyInlineDefaultLiteral(
                default.value,
                default.inline_default,
                default.inline_zig,
            );
        }
    }
    for (builtin.operators) |operator| {
        try shared_verify.verifyNonEmpty("builtin operator name", operator.name);
        try shared_verify.verifyProjectedTypeUse(pool, operator.returns, true, false);
        if (operator.right) |right| try shared_verify.verifyProjectedTypeUse(pool, right, true, false);
    }
}

fn verifyNativeStructureStructure(pool: *const TypePool, structure: NativeStructure) shared_verify.StructureError!void {
    try shared_verify.verifyNonEmpty("native structure name", structure.name);
    for (structure.members) |member| {
        try shared_verify.verifyNonEmpty("native member name", member.name);
        if (member.semantic_id) |id| try shared_verify.verifySemanticId(&pool.semantic, id);
    }
}

fn verifyUtilityStructure(pool: *const TypePool, function: UtilityFunction) shared_verify.StructureError!void {
    try shared_verify.verifyNonEmpty("utility function name", function.name);
    try shared_verify.verifyNonEmpty("utility function category", function.category);
    try verifyUtilityStructureArguments(pool, function.arguments, true);
    try shared_verify.verifyProjectedTypeUse(pool, function.returns, true, true);
}

fn verifyClassStructureFacts(pool: *const TypePool, classes: []const Class, class: Class) shared_verify.StructureError!void {
    try shared_verify.verifyNonEmpty("class binding path", class.binding_path);
    try verifyClassStructure(classes, class);
    try verifyClassTypeUses(pool, class, true);
    for (class.methods) |method| {
        const expected_options = !method.is_virtual and !method.is_vararg and
            plan_mod.classArgumentsHaveDefault(method.arguments);
        if ((method.options != null) != expected_options) {
            shared_verify.report(
                "class {s} method {s}: options struct disagrees with the default policy",
                .{ class.name, method.name },
            );
            return error.FactDisagreement;
        }
        if (method.options) |options| {
            const options_name = method.options_name orelse {
                shared_verify.report(
                    "class {s} method {s}: options struct without options_name",
                    .{ class.name, method.name },
                );
                return error.FactDisagreement;
            };
            try shared_verify.verifyNonEmpty("class options name", options_name);
            for (options.fields) |field| {
                try shared_verify.verifyNonEmpty("class options field name", field.name);
                try shared_verify.verifyInlineDefaultLiteral(
                    field.value,
                    field.inline_default,
                    field.inline_zig,
                );
            }
        }
        for (method.arguments) |argument| try shared_verify.verifyProjectedTypeUse(pool, argument.type_use, true, true);
        try shared_verify.verifyProjectedTypeUse(pool, method.returns.type_use, true, true);
    }
    for (class.virtuals) |virtual| {
        for (virtual.arguments) |argument| try shared_verify.verifyProjectedTypeUse(pool, argument.type_use, true, true);
    }
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const model = @import("../../model/Api.zig");
const Api = model.Api;
const Schema = model.Schema;
const builtin_catalog = @import("../../model/builtin_catalog.zig");
const declaration = @import("../../model/decl.zig");
const defaults = @import("../../model/defaults.zig");
const docs = @import("../../emit/docs.zig");
const lowered = @import("../../model/lowered.zig");
const shared_verify = @import("../../model/verify/plan.zig");
const type_resolver = @import("../../model/types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const TypePool = @import("../../model/types/pool.zig").TypePool;
const Options = @import("../Options.zig");

const plan_mod = @import("../plan.zig");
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
const UtilityArgument = plan_mod.UtilityArgument;
const UtilityFunction = plan_mod.UtilityFunction;
const exposedConstant = plan_mod.exposedConstant;
const exposedMethod = plan_mod.exposedMethod;
const exposedProperty = plan_mod.exposedProperty;
const exposedSignal = plan_mod.exposedSignal;
const exposedVirtual = plan_mod.exposedVirtual;

const template_mod = @import("../templates.zig");

const plan_schema = @import("verify/schema.zig");
const verifyAgainstSchema = plan_schema.verifyAgainstSchema;
const plan_class = @import("verify/class.zig");
const verifyClassStructure = plan_class.verifyClassStructure;
const verifyClassTypeUses = plan_class.verifyClassTypeUses;
