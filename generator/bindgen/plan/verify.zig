pub fn verify(planned: *const Plan) !void {
    var bundle: common_verify.Diagnostics = .{};
    common_verify.beginBundle(&bundle);
    defer common_verify.endBundle();

    verifyStructure(planned, &bundle) catch |err| {
        _ = bundle.finish() catch {};
        return err;
    };
}

fn verifyStructure(planned: *const Plan, diagnostics: *common_verify.Diagnostics) !void {
    for (planned.builtins) |builtin| {
        diagnostics.beginDeclaration(.builtin, builtin.name);
        diagnostics.check(builtin.name, "builtin file name", common_verify.verifyNonEmpty("builtin file name", builtin.file_name));
        diagnostics.check(builtin.name, "builtin facts", verifyBuiltinFacts(builtin));
        if (builtin.layout) |members| {
            for (members) |member| {
                diagnostics.check(
                    member.name,
                    "builtin member type",
                    shared_verify.verifyBuiltinMemberType(&planned.types, member),
                );
            }
        }
        for (builtin.methods) |method| {
            diagnostics.check(
                method.name,
                "argument type uses",
                verifyStructureArguments(&planned.types, method.arguments, true),
            );
            diagnostics.check(
                method.name,
                "return type use",
                shared_verify.verifyProjectedTypeUse(&planned.types, method.returns, true, true),
            );
            diagnostics.check(
                method.name,
                "result initializer",
                helpers.verifyResultInit(&planned.types, builtin.name, method.name, method.returns),
            );
            diagnostics.check(method.name, "options policy", verifyBuiltinOptionsPolicy(method));
            for (method.arguments) |argument| {
                diagnostics.check(
                    method.name,
                    "argument default facts",
                    helpers.verifyBuiltinArgumentDefault(builtin.name, method.name, argument),
                );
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
                verifyStructureArguments(&planned.types, constructor.arguments, true),
            );
            for (constructor.arguments) |argument| {
                diagnostics.check(
                    builtin.name,
                    "argument default facts",
                    helpers.verifyBuiltinArgumentDefault(builtin.name, "constructor", argument),
                );
            }
        }
        for (builtin.operators) |operator| {
            diagnostics.check(
                operator.name,
                "operator return type use",
                shared_verify.verifyProjectedTypeUse(&planned.types, operator.returns, true, true),
            );
            diagnostics.check(
                operator.name,
                "result initializer",
                helpers.verifyResultInit(&planned.types, builtin.name, operator.name, operator.returns),
            );
            if (operator.right) |right| {
                diagnostics.check(
                    operator.name,
                    "operator right type use",
                    shared_verify.verifyProjectedTypeUse(&planned.types, right, true, true),
                );
            }
        }
    }
    for (planned.native_structures) |structure| {
        diagnostics.beginDeclaration(.native_structure, structure.name);
        for (structure.members) |member| {
            diagnostics.check(
                member.name,
                "native member zig",
                common_verify.verifyOptionalNonEmpty("native member zig", member.zig),
            );
            if (member.semantic_id) |id| {
                diagnostics.check(
                    member.name,
                    "native member semantic id",
                    common_verify.verifySemanticId(&planned.types.semantic, id),
                );
            }
        }
    }
    for (planned.singletons) |singleton| {
        diagnostics.beginDeclaration(.singleton, singleton.name);
        diagnostics.check(
            singleton.name,
            "singleton class path",
            common_verify.verifyNonEmpty("singleton class path", singleton.class_path),
        );
    }
    for (planned.utility_functions) |function| {
        diagnostics.beginDeclaration(.utility_function, function.name);
        diagnostics.check(
            function.name,
            "utility function category file",
            common_verify.verifyNonEmpty("utility function category file", function.category_file),
        );
        diagnostics.check(
            function.name,
            "utility argument type uses",
            verifyUtilityStructureArguments(&planned.types, function.arguments, true),
        );
        diagnostics.check(
            function.name,
            "utility return type use",
            shared_verify.verifyProjectedTypeUse(&planned.types, function.returns, true, true),
        );
        diagnostics.check(
            function.name,
            "result initializer",
            helpers.verifyResultInit(&planned.types, "utility", function.name, function.returns),
        );
    }
    for (planned.classes) |class| {
        diagnostics.beginDeclaration(.class, class.name);
        diagnostics.check(class.name, "class shell", verifyClassStructure(planned.classes, class, false));
        diagnostics.check(class.name, "class type uses", verifyClassTypeUses(&planned.types, class, true, true));
        diagnostics.check(class.name, "singleton fact", verifySingletonFact(planned, class));
        diagnostics.check(class.name, "binding path", verifyBindingPathEmpty(class));
        for (class.enums) |class_enum| {
            diagnostics.check(class_enum.name, "enum binding path", verifyEnumBindingPathEmpty(class.name, class_enum));
        }
        for (class.signals) |signal| {
            diagnostics.check(signal.name, "signal facts", verifySignalFacts(class, signal));
        }
        for (class.methods) |method| {
            diagnostics.check(method.name, "options facts", verifyMethodOptionsAbsent(class.name, method));
            for (method.arguments) |argument| {
                diagnostics.check(
                    method.name,
                    "argument type use",
                    shared_verify.verifyProjectedTypeUse(&planned.types, argument.type_use, true, true),
                );
                diagnostics.check(
                    method.name,
                    "argument default facts",
                    helpers.verifyArgumentDefault(class.name, method.name, argument),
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
                shared_verify.verifyProjectedTypeUse(&planned.types, method.returns.type_use, true, true),
            );
            diagnostics.check(
                method.name,
                "result initializer",
                helpers.verifyResultInit(&planned.types, class.name, method.name, method.returns.type_use),
            );
            diagnostics.check(method.name, "options policy", verifyClassOptionsPolicy(class.name, method));
        }
        for (class.virtuals) |virtual| {
            diagnostics.check(virtual.name, "virtual facts", verifyVirtualFacts(class.name, virtual));
            for (virtual.arguments) |argument| {
                diagnostics.check(
                    virtual.name,
                    "argument default facts",
                    helpers.verifyArgumentDefault(class.name, virtual.name, argument),
                );
            }
        }
        diagnostics.check(class.name, "constant exposures", shared_exposure.verifyClassConstantExposures(planned, class));
        diagnostics.check(class.name, "property exposures", shared_exposure.verifyClassPropertyExposures(planned, class));
        diagnostics.check(class.name, "signal exposures", shared_exposure.verifyClassSignalExposures(planned, class, true));
        diagnostics.check(class.name, "virtual exposures", shared_exposure.verifyClassVirtualExposures(planned, class));
        diagnostics.check(class.name, "method exposures", shared_class.verifyClassMethodExposures(planned, class));
    }
    try diagnostics.finish();

    try shared_exposure.verifySharedClassArguments(planned);

    try declaration.verifyList(Declaration, plan.Sources, planned.declarations, .{
        .builtin = planned.builtins,
        .class = planned.classes,
        .global_constant = planned.globals.constants,
        .global_enum = planned.globals.enums,
        .native_structure = planned.native_structures,
        .singleton = planned.singletons,
        .utility_function = planned.utility_functions,
    });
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
    const expected_options = !method.is_vararg and plan.argumentsHaveDefault(method.arguments);
    if (method.has_options == expected_options) return;
    common_verify.report(
        "builtin method {s}: has_options is {}, planned defaults require {}",
        .{ method.name, method.has_options, expected_options },
    );
    return error.FactDisagreement;
}

fn verifyClassOptionsPolicy(class_name: []const u8, method: ClassMethod) shared_verify.StructureError!void {
    const expected_options = !method.is_virtual and !method.is_vararg and
        plan.classArgumentsHaveDefault(method.arguments);
    if ((method.options_name != null) != expected_options) {
        common_verify.report(
            "class {s} method {s}: options_name presence disagrees with planned defaults {}",
            .{ class_name, method.name, expected_options },
        );
        return error.FactDisagreement;
    }
    if (method.options_name) |options_name| {
        try common_verify.verifyNonEmpty("class method options_name", options_name);
    }
}

fn verifyBuiltinFacts(builtin: Builtin) !void {
    if (builtin.top_level) {
        return common_verify.fail("builtin {s}: planned top_level is set, bindgen plans carry none", .{builtin.name});
    }
    if (builtin.self_type.len != 0) {
        return common_verify.fail(
            "builtin {s}: planned self type `{s}`, bindgen plans carry none",
            .{ builtin.name, builtin.self_type },
        );
    }
    for (builtin.enums) |class_enum| {
        if (class_enum.binding_path.len != 0) {
            return common_verify.fail(
                "builtin {s} enum {s}: planned binding path `{s}`, bindgen plans carry none",
                .{ builtin.name, class_enum.name, class_enum.binding_path },
            );
        }
    }
    if (!builtin.declared and (builtin.docs.brief != null or builtin.docs.description != null or
        builtin.has_destructor or builtin.methods.len != 0 or builtin.constructors.len != 0 or
        builtin.operators.len != 0 or builtin.enums.len != 0))
    {
        return common_verify.fail("builtin {s}: custom-only catalog entry carries declared class facts", .{builtin.name});
    }
}

fn verifySingletonFact(planned: *const Plan, class: Class) !void {
    var expected_singleton = false;
    for (planned.singletons) |singleton| {
        const class_path = singleton.class_path;
        if (std.mem.eql(u8, class_path, class.name)) {
            expected_singleton = true;
        } else if (class_path.len > class.name.len + 1 and
            class_path[class_path.len - class.name.len - 1] == '.' and
            std.mem.eql(u8, class_path[class_path.len - class.name.len ..], class.name))
        {
            expected_singleton = true;
        }
    }
    if (class.is_singleton != expected_singleton) {
        return common_verify.fail("class {s}: planned is_singleton disagrees with the planned singletons", .{class.name});
    }
}

fn verifyBindingPathEmpty(class: Class) !void {
    if (class.binding_path.len != 0) {
        return common_verify.fail(
            "class {s}: planned binding path `{s}`, bindgen plans carry none",
            .{ class.name, class.binding_path },
        );
    }
}

fn verifyEnumBindingPathEmpty(class_name: []const u8, class_enum: ClassEnum) !void {
    if (class_enum.binding_path.len != 0) {
        return common_verify.fail(
            "class {s} enum {s}: planned binding path `{s}`, bindgen plans carry none",
            .{ class_name, class_enum.name, class_enum.binding_path },
        );
    }
}

fn verifySignalFacts(class: Class, signal: ClassSignal) !void {
    if (!std.mem.eql(u8, signal.class_name, class.name)) {
        return common_verify.fail(
            "class {s} signal {s}: descriptor targets class {s}",
            .{ class.name, signal.name, signal.class_name },
        );
    }
    const expected_is_object = std.mem.eql(u8, class.name, "Object");
    if (signal.is_object != expected_is_object) {
        return common_verify.fail("class {s} signal {s}: is_object is wrong", .{ class.name, signal.name });
    }
    for (signal.arguments) |argument| {
        if (argument.borrowed_object) {
            return common_verify.fail(
                "class {s} signal {s} argument {s}: borrowed_object is set, bindgen plans carry none",
                .{ class.name, signal.name, argument.name },
            );
        }
    }
}

fn verifyVirtualFacts(class_name: []const u8, virtual: ClassVirtual) !void {
    if (virtual.owner_zig_name != null) {
        return common_verify.fail(
            "class {s} virtual {s}: owner name {?s}, expected null",
            .{ class_name, virtual.name, virtual.owner_zig_name },
        );
    }
    if (virtual.declaring_zig_name != null) {
        return common_verify.fail(
            "class {s} virtual {s}: declaring name {?s}, expected null",
            .{ class_name, virtual.name, virtual.declaring_zig_name },
        );
    }
    if (virtual.owner_has_docs) {
        return common_verify.fail("class {s} virtual {s}: own entry carries an inherited-docs flag", .{ class_name, virtual.name });
    }
}

fn verifyMethodOptionsAbsent(class_name: []const u8, method: ClassMethod) !void {
    if (method.options != null) {
        return common_verify.fail(
            "class {s} method {s}: planned options are present, bindgen plans carry none",
            .{ class_name, method.name },
        );
    }
}

const std = @import("std");

const declaration = @import("../../model/decl.zig");
const common_verify = @import("../../model/verify/common.zig");
const shared_verify = @import("../../model/verify/plan.zig");
const shared_exposure = @import("../../model/verify/exposure.zig");

const TypePool = @import("../../model/types/pool.zig").TypePool;

const plan = @import("../../model/plan.zig");
const Plan = plan.Plan;
const Argument = plan.Argument;
const Builtin = plan.Builtin;
const Class = plan.Class;
const ClassEnum = plan.ClassEnum;
const ClassMethod = plan.ClassMethod;
const ClassSignal = plan.ClassSignal;
const ClassVirtual = plan.ClassVirtual;
const Declaration = plan.Declaration;
const Method = plan.Method;
const UtilityArgument = plan.UtilityArgument;

const helpers = @import("verify/facts.zig");
const shared_class = @import("../../model/verify/class.zig");
const verifyClassStructure = shared_class.verifyClassStructure;
const verifyClassTypeUses = shared_class.verifyClassTypeUses;
