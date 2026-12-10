pub const fail = shared_verify.fail;
pub const importsEqual = shared_verify.importsEqual;
pub const optionalStringsEqual = shared_verify.optionalStringsEqual;

pub fn verifyArgumentDefault(builtin_name: []const u8, method_name: []const u8, argument: Argument) !void {
    const default = argument.default orelse return;
    if (!defaults.factsMatchDeclaration(argument.type, default.parsed, default.value)) {
        return fail(
            "builtin {s} {s} argument {s}: parsed default facts do not belong to planned literal `{s}`",
            .{ builtin_name, method_name, argument.name, default.value },
        );
    }
    const expected_inline = defaults.inlineEligible(default.parsed);
    if (default.inline_default != expected_inline) {
        return fail(
            "builtin {s} {s} argument {s}: inline_default is {}, shared policy says {}",
            .{ builtin_name, method_name, argument.name, default.inline_default, expected_inline },
        );
    }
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
const shared_verify = @import("../../../model/verify/plan.zig");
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
