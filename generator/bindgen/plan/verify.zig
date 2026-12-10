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
        diagnostics.check(builtin.name, "builtin name", shared_verify.verifyNonEmpty("builtin name", builtin.name));
        if (builtin.layout) |members| {
            for (members) |member| {
                diagnostics.check(
                    member.name,
                    "builtin member name",
                    shared_verify.verifyNonEmpty("builtin member name", member.name),
                );
                diagnostics.check(
                    member.name,
                    "builtin member type",
                    shared_verify.verifyBuiltinMemberType(&plan.types, member),
                );
            }
        }
        for (builtin.methods) |method| {
            diagnostics.check(
                method.name,
                "builtin method name",
                shared_verify.verifyNonEmpty("builtin method name", method.name),
            );
            diagnostics.check(
                method.name,
                "argument default order",
                shared_verify.verifyDefaultOrder(method.name, method.arguments),
            );
            diagnostics.check(
                method.name,
                "argument type uses",
                verifyStructureArguments(&plan.types, method.arguments, true),
            );
            diagnostics.check(
                method.name,
                "return type use",
                shared_verify.verifyProjectedTypeUse(&plan.types, method.returns, true, true),
            );
            diagnostics.check(method.name, "options policy", verifyBuiltinOptionsPolicy(method));
            for (method.arguments) |argument| {
                if (argument.default) |default| {
                    diagnostics.check(
                        method.name,
                        "inline default literal",
                        shared_verify.verifyInlineDefaultLiteral(default.value, default.inline_default, default.inline_zig),
                    );
                }
            }
        }
        for (builtin.constructors) |constructor| {
            diagnostics.check(
                builtin.name,
                "constructor arguments",
                verifyStructureArguments(&plan.types, constructor.arguments, true),
            );
        }
        for (builtin.operators) |operator| {
            diagnostics.check(
                operator.name,
                "builtin operator name",
                shared_verify.verifyNonEmpty("builtin operator name", operator.name),
            );
            diagnostics.check(
                operator.name,
                "operator return type use",
                shared_verify.verifyProjectedTypeUse(&plan.types, operator.returns, true, true),
            );
            if (operator.right) |right| {
                diagnostics.check(
                    operator.name,
                    "operator right type use",
                    shared_verify.verifyProjectedTypeUse(&plan.types, right, true, true),
                );
            }
        }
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
        diagnostics.check(
            enumeration.name,
            "global enum zig name",
            shared_verify.verifyNonEmpty("global enum zig name", enumeration.zig_name),
        );
    }
    for (plan.native_structures) |structure| {
        diagnostics.beginDeclaration(.native_structure, structure.name);
        diagnostics.check(
            structure.name,
            "native structure name",
            shared_verify.verifyNonEmpty("native structure name", structure.name),
        );
        for (structure.members) |member| {
            diagnostics.check(
                member.name,
                "native member name",
                shared_verify.verifyNonEmpty("native member name", member.name),
            );
            diagnostics.check(
                member.name,
                "native member zig",
                shared_verify.verifyOptionalNonEmpty("native member zig", member.zig),
            );
            if (member.semantic_id) |id| {
                diagnostics.check(
                    member.name,
                    "native member semantic id",
                    shared_verify.verifySemanticId(&plan.types.semantic, id),
                );
            }
        }
    }
    for (plan.singletons) |singleton| {
        diagnostics.beginDeclaration(.singleton, singleton.name);
        diagnostics.check(
            singleton.name,
            "singleton name",
            shared_verify.verifyNonEmpty("singleton name", singleton.name),
        );
    }
    for (plan.utility_functions) |function| {
        diagnostics.beginDeclaration(.utility_function, function.name);
        diagnostics.check(
            function.name,
            "utility function name",
            shared_verify.verifyNonEmpty("utility function name", function.name),
        );
        diagnostics.check(
            function.name,
            "utility function category",
            shared_verify.verifyNonEmpty("utility function category", function.category),
        );
        diagnostics.check(
            function.name,
            "utility argument type uses",
            verifyUtilityStructureArguments(&plan.types, function.arguments, true),
        );
        diagnostics.check(
            function.name,
            "utility return type use",
            shared_verify.verifyProjectedTypeUse(&plan.types, function.returns, true, true),
        );
    }
    for (plan.classes) |class| {
        diagnostics.beginDeclaration(.class, class.name);
        diagnostics.check(class.name, "class shell", verifyClassStructure(plan.classes, class));
        diagnostics.check(class.name, "class type uses", verifyClassTypeUses(&plan.types, class, true));
        for (class.signals) |signal| {
            for (signal.arguments) |argument| {
                diagnostics.check(
                    signal.name,
                    "signal argument type use",
                    shared_verify.verifyProjectedTypeUse(&plan.types, argument.type_use, true, true),
                );
            }
        }
        for (class.methods) |method| {
            diagnostics.check(
                method.name,
                "argument default order",
                shared_verify.verifyClassDefaultOrder(method.name, method.arguments),
            );
            for (method.arguments) |argument| {
                diagnostics.check(
                    method.name,
                    "argument type use",
                    shared_verify.verifyProjectedTypeUse(&plan.types, argument.type_use, true, true),
                );
                if (argument.default) |default| {
                    diagnostics.check(
                        method.name,
                        "inline default literal",
                        shared_verify.verifyInlineDefaultLiteral(default.value, default.inline_default, default.inline_zig),
                    );
                }
            }
            diagnostics.check(
                method.name,
                "return type use",
                shared_verify.verifyProjectedTypeUse(&plan.types, method.returns.type_use, true, true),
            );
            diagnostics.check(method.name, "options policy", verifyClassOptionsPolicy(class.name, method));
        }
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

fn verifyBuiltinOptionsPolicy(method: Method) shared_verify.StructureError!void {
    const expected_options = !method.is_vararg and plan_mod.argumentsHaveDefault(method.arguments);
    if (method.has_options == expected_options) return;
    shared_verify.report(
        "builtin method {s}: has_options is {}, planned defaults require {}",
        .{ method.name, method.has_options, expected_options },
    );
    return error.FactDisagreement;
}

fn verifyClassOptionsPolicy(class_name: []const u8, method: ClassMethod) shared_verify.StructureError!void {
    const expected_options = !method.is_virtual and !method.is_vararg and
        plan_mod.classArgumentsHaveDefault(method.arguments);
    if (method.has_options != expected_options or (method.options_name != null) != expected_options) {
        shared_verify.report(
            "class {s} method {s}: has_options is {}, planned defaults require {}",
            .{ class_name, method.name, method.has_options, expected_options },
        );
        return error.FactDisagreement;
    }
    if (method.options_name) |options_name| {
        try shared_verify.verifyNonEmpty("class method options_name", options_name);
    }
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const abi = @import("../../model/abi.zig");
const builtin_catalog = @import("../../model/builtin_catalog.zig");
const declaration = @import("../../model/decl.zig");
const defaults = @import("../../model/defaults.zig");
const docs = @import("../../emit/docs.zig");
const lowered = @import("../../model/lowered.zig");
const model = @import("../../model/Api.zig");
const names = @import("../../model/names.zig");
const shared_verify = @import("../../model/verify/plan.zig");
const type_resolver = @import("../../model/types/resolver.zig");

const Api = model.Api;
const Schema = model.Schema;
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
const ClassSignalExposure = plan_mod.ClassSignalExposure;
const ClassVirtual = plan_mod.ClassVirtual;
const Declaration = plan_mod.Declaration;
const Globals = plan_mod.Globals;
const GlobalEnum = plan_mod.GlobalEnum;
const Imports = plan_mod.Imports;
const Method = plan_mod.Method;
const NativeStructure = plan_mod.NativeStructure;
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

const schema = @import("verify/schema.zig");
const verifyAgainstSchema = schema.verifyAgainstSchema;
const plan_class = @import("verify/class.zig");
const verifyClassStructure = plan_class.verifyClassStructure;
const verifyClassTypeUses = plan_class.verifyClassTypeUses;
