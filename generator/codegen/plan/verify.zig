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
        diagnostics.check(builtin.name, "builtin self type", common_verify.verifyNonEmpty("builtin self type", builtin.self_type));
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
                verifyStructureArguments(&planned.types, method.arguments, false),
            );
            for (method.arguments) |argument| {
                diagnostics.check(
                    method.name,
                    "argument default facts",
                    helpers.verifyArgumentDefault(builtin.name, method.name, argument),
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
                shared_verify.verifyProjectedTypeUse(&planned.types, method.returns, true, false),
            );
            diagnostics.check(method.name, "options policy", verifyBuiltinOptionsPolicy(builtin.name, method));
            diagnostics.check(method.name, "vararg return", verifyNoVarargReturn(builtin.name, method));
        }
        for (builtin.constructors) |constructor| {
            diagnostics.check(
                builtin.name,
                "constructor arguments",
                verifyStructureArguments(&planned.types, constructor.arguments, false),
            );
            for (constructor.arguments) |argument| {
                diagnostics.check(
                    builtin.name,
                    "argument default facts",
                    helpers.verifyArgumentDefault(builtin.name, "constructor", argument),
                );
                if (argument.default) |default| {
                    diagnostics.check(
                        builtin.name,
                        "inline default literal",
                        shared_verify.verifyInlineDefaultLiteral(default.value, default.inline_default, default.inline_zig),
                    );
                }
            }
        }
        for (builtin.operators) |operator| {
            diagnostics.check(
                operator.name,
                "operator return type use",
                shared_verify.verifyProjectedTypeUse(&planned.types, operator.returns, true, false),
            );
            diagnostics.check(operator.name, "operator right type", verifyOperatorRight(builtin.name, operator));
            if (operator.right) |right| {
                diagnostics.check(
                    operator.name,
                    "operator right type use",
                    shared_verify.verifyProjectedTypeUse(&planned.types, right, true, false),
                );
            }
        }
    }
    for (planned.native_structures) |structure| {
        diagnostics.beginDeclaration(.native_structure, structure.name);
        for (structure.members) |member| {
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
    }
    for (planned.classes) |class| {
        diagnostics.beginDeclaration(.class, class.name);
        diagnostics.check(
            class.name,
            "class binding path",
            common_verify.verifyNonEmpty("class binding path", class.binding_path),
        );
        diagnostics.check(class.name, "class shell", verifyClassStructure(planned.classes, class, true));
        diagnostics.check(class.name, "class type uses", verifyClassTypeUses(&planned.types, class, true, false));
        diagnostics.check(class.name, "singleton fact", verifySingletonFact(planned, class));
        diagnostics.check(class.name, "ancestor custom paths", verifyAncestorCustomPathsEmpty(class));
        diagnostics.check(class.name, "api method names", verifyApiMethodNamesEmpty(class));
        for (class.signals) |signal| {
            diagnostics.check(signal.name, "signal facts", verifySignalFacts(&planned.types, class.name, signal));
        }
        for (class.methods) |method| {
            diagnostics.check(method.name, "options policy", verifyClassOptionsPolicy(class.name, method));
            diagnostics.check(method.name, "hash compatibility", verifyHashCompatibilityEmpty(class.name, method));
            diagnostics.check(method.name, "options fields", verifyClassOptionsFields(&planned.types, class.name, method));
            if (method.options) |options| {
                for (options.fields) |field| {
                    diagnostics.check(
                        method.name,
                        "inline default literal",
                        shared_verify.verifyInlineDefaultLiteral(field.value, field.inline_default, field.inline_zig),
                    );
                }
            }
            for (method.arguments) |argument| {
                diagnostics.check(
                    method.name,
                    "argument type use",
                    shared_verify.verifyProjectedTypeUse(&planned.types, argument.type_use, true, true),
                );
            }
            diagnostics.check(
                method.name,
                "return type use",
                shared_verify.verifyProjectedTypeUse(&planned.types, method.returns.type_use, true, true),
            );
        }
        for (class.virtuals) |virtual| {
            diagnostics.check(virtual.name, "virtual facts", verifyVirtualFacts(class.name, virtual));
        }
        diagnostics.check(class.name, "constant exposures", shared_exposure.verifyClassConstantExposures(planned, class));
        diagnostics.check(class.name, "property exposures", shared_exposure.verifyClassPropertyExposures(planned, class));
        diagnostics.check(class.name, "signal exposures", shared_exposure.verifyClassSignalExposures(planned, class, false));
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

fn verifyBuiltinOptionsPolicy(builtin_name: []const u8, method: Method) shared_verify.StructureError!void {
    const expected_options = !method.is_vararg and plan.argumentsHaveDefault(method.arguments);
    if (method.has_options == expected_options) return;
    common_verify.report(
        "builtin method {s}.{s}: has_options = {}, planned defaults require {}",
        .{ builtin_name, method.name, method.has_options, expected_options },
    );
    return error.FactDisagreement;
}

fn verifyClassOptionsPolicy(class_name: []const u8, method: ClassMethod) shared_verify.StructureError!void {
    const expected_options = !method.is_virtual and !method.is_vararg and
        plan.classArgumentsHaveDefault(method.arguments);
    if ((method.options != null) != expected_options) {
        common_verify.report(
            "class {s} method {s}: options struct disagrees with the default policy",
            .{ class_name, method.name },
        );
        return error.FactDisagreement;
    }
    if ((method.options_name != null) != expected_options) {
        common_verify.report(
            "class {s} method {s}: options_name presence disagrees with the default policy",
            .{ class_name, method.name },
        );
        return error.FactDisagreement;
    }
    if (method.options != null) {
        const options_name = method.options_name orelse {
            common_verify.report(
                "class {s} method {s}: options struct without options_name",
                .{ class_name, method.name },
            );
            return error.FactDisagreement;
        };
        try common_verify.verifyNonEmpty("class options name", options_name);
    }
}

fn verifyBuiltinFacts(builtin: Builtin) !void {
    if (builtin.top_level) {
        const prefix = "builtins.";
        if (!std.mem.startsWith(u8, builtin.self_type, prefix) or
            !std.mem.eql(u8, builtin.self_type[prefix.len..], builtin.name))
        {
            return common_verify.fail(
                "builtin {s}: top-level self type `{s}` is not `builtins.{s}`",
                .{ builtin.name, builtin.self_type, builtin.name },
            );
        }
    } else if (!std.mem.eql(u8, builtin.self_type, builtin.name)) {
        return common_verify.fail("builtin {s}: self type `{s}`", .{ builtin.name, builtin.self_type });
    }
    for (builtin.enums) |class_enum| {
        if (class_enum.binding_path.len != 0) {
            return common_verify.fail(
                "builtin {s} enum {s}: planned binding path `{s}`, codegen plans carry none",
                .{ builtin.name, class_enum.name, class_enum.binding_path },
            );
        }
    }
}

fn verifyNoVarargReturn(builtin_name: []const u8, method: Method) !void {
    if (method.vararg_return != null) {
        return common_verify.fail(
            "builtin {s} method {s}: planned vararg return is present, codegen plans carry none",
            .{ builtin_name, method.name },
        );
    }
}

fn verifyOperatorRight(builtin_name: []const u8, operator: Operator) !void {
    if ((operator.right != null) != (operator.right_type != null)) {
        return common_verify.fail(
            "builtin {s} operator {s}: planned right operand disagrees with the declaration",
            .{ builtin_name, operator.name },
        );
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

fn verifyAncestorCustomPathsEmpty(class: Class) !void {
    if (class.ancestor_custom_paths.len != 0) {
        return common_verify.fail(
            "class {s}: planned ancestor custom paths are present, codegen plans carry none",
            .{class.name},
        );
    }
}

fn verifyApiMethodNamesEmpty(class: Class) !void {
    if (class.api_method_names.len != 0) {
        return common_verify.fail(
            "class {s}: planned API method names are present, codegen plans carry none",
            .{class.name},
        );
    }
}

fn verifySignalFacts(pool: *const TypePool, class_name: []const u8, signal: ClassSignal) !void {
    if (signal.class_name.len != 0) {
        return common_verify.fail(
            "class {s} signal {s}: planned class name `{s}`, codegen plans carry none",
            .{ class_name, signal.name, signal.class_name },
        );
    }
    if (signal.is_object) {
        return common_verify.fail(
            "class {s} signal {s}: is_object is set, codegen plans carry none",
            .{ class_name, signal.name },
        );
    }
    for (signal.arguments) |argument| {
        if (argument.member_name.len != 0) {
            return common_verify.fail(
                "class {s} signal {s} argument {s}: planned member name `{s}`, codegen plans carry none",
                .{ class_name, signal.name, argument.name, argument.member_name },
            );
        }
        try shared_verify.verifyScalarTypeUse(pool, argument.type_use);
        const expected_borrowed = pool.resolved(argument.type_use.type_id).ref.isClassPtr();
        if (argument.borrowed_object != expected_borrowed) {
            return common_verify.fail(
                "class {s} signal {s} argument {s}: borrowed_object is {}, resolved reference says {}",
                .{ class_name, signal.name, argument.name, argument.borrowed_object, expected_borrowed },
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
    if (!std.mem.eql(u8, virtual.return_raw, "void")) {
        return common_verify.fail(
            "class {s} virtual {s}: planned return raw `{s}`, expected `void`",
            .{ class_name, virtual.name, virtual.return_raw },
        );
    }
}

fn verifyHashCompatibilityEmpty(class_name: []const u8, method: ClassMethod) !void {
    if (method.hash_compatibility.len != 0) {
        return common_verify.fail(
            "class {s} method {s}: planned hash compatibility entries are present, codegen plans carry none",
            .{ class_name, method.name },
        );
    }
}

fn verifyClassOptionsFields(pool: *const TypePool, class_name: []const u8, method: ClassMethod) !void {
    const options = method.options orelse return;

    switch (method.origin) {
        .own => {},
        .inherited => {
            try shared_verify.expectCount("class inherited options fields", options.fields.len, 0);
            return;
        },
    }

    var expected_fields: usize = 0;
    for (method.arguments) |argument| {
        if (argument.default_value != null) expected_fields += 1;
    }
    try shared_verify.expectCount("class options fields", options.fields.len, expected_fields);

    var field_index: usize = 0;
    for (method.arguments) |argument| {
        const default_value = argument.default_value orelse continue;
        const field = options.fields[field_index];
        field_index += 1;
        if (!std.mem.eql(u8, field.name, argument.name)) {
            return common_verify.fail(
                "class {s} method {s}: options field `{s}` does not match argument `{s}`",
                .{ class_name, method.name, field.name, argument.name },
            );
        }
        try shared_verify.verifyScalarTypeUse(pool, field.type_use);
        try shared_verify.verifyDefaultFacts(
            argument.type,
            field.parsed,
            default_value,
            field.inline_default,
            "class {s} method {s} field {s}",
            .{ class_name, method.name, argument.name },
            "declaration",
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
const ClassMethod = plan.ClassMethod;
const ClassSignal = plan.ClassSignal;
const ClassVirtual = plan.ClassVirtual;
const Declaration = plan.Declaration;
const Method = plan.Method;
const Operator = plan.Operator;
const UtilityArgument = plan.UtilityArgument;

const helpers = @import("verify/facts.zig");
const shared_class = @import("../../model/verify/class.zig");
const verifyClassStructure = shared_class.verifyClassStructure;
const verifyClassTypeUses = shared_class.verifyClassTypeUses;
