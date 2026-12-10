pub const fail = shared_verify.fail;
pub const importsEqual = shared_verify.importsEqual;
pub const optionalStringsEqual = shared_verify.optionalStringsEqual;

pub fn verifyArgumentDefault(owner: []const u8, member: []const u8, argument: ClassArgument) !void {
    const declared = argument.default_value orelse {
        if (argument.default != null) {
            return fail(
                "{s} {s} argument {s}: planned default for an argument without one",
                .{ owner, member, argument.name },
            );
        }
        return;
    };
    const planned = argument.default orelse return fail(
        "{s} {s} argument {s}: missing planned default decision",
        .{ owner, member, argument.name },
    );
    if (!std.mem.eql(u8, planned.value, declared)) {
        return fail(
            "{s} {s} argument {s}: planned default `{s}`, declaration has `{s}`",
            .{ owner, member, argument.name, planned.value, declared },
        );
    }
    if (!defaults.factsMatchDeclaration(argument.type, planned.parsed, declared)) {
        return fail(
            "{s} {s} argument {s}: parsed default facts do not belong to declaration `{s}`",
            .{ owner, member, argument.name, declared },
        );
    }

    const expected_inline = defaults.inlineEligible(planned.parsed);
    if (planned.inline_default != expected_inline) {
        return fail(
            "{s} {s} argument {s}: inline_default is {}, shared policy says {}",
            .{ owner, member, argument.name, planned.inline_default, expected_inline },
        );
    }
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

pub fn verifyResultInit(
    types: *const TypePool,
    owner: []const u8,
    member: []const u8,
    returns: TypeUse,
) !void {
    const resolved = types.resolved(returns.type_id);
    const expected = classifyResultInit(resolved);
    if (returns.result_init != expected) {
        return fail(
            "{s} {s}: result initializer {s}, shared policy says {s} for `{s}`",
            .{ owner, member, @tagName(returns.result_init), @tagName(expected), resolved.zig },
        );
    }
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const abi = @import("../../../model/abi.zig");
const builtin_catalog = @import("../../../model/builtin_catalog.zig");
const declaration = @import("../../../model/decl.zig");
const defaults = @import("../../../model/defaults.zig");
const docs = @import("../../../emit/docs.zig");
const lowered = @import("../../../model/lowered.zig");
const model = @import("../../../model/Api.zig");
const names = @import("../../../model/names.zig");
const shared_verify = @import("../../../model/verify/plan.zig");
const type_resolver = @import("../../../model/types/resolver.zig");

const Api = model.Api;
const Schema = model.Schema;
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
const UtilityFunction = plan_mod.UtilityFunction;
const exposedConstant = plan_mod.exposedConstant;
const exposedMethod = plan_mod.exposedMethod;
const exposedProperty = plan_mod.exposedProperty;
const exposedSignal = plan_mod.exposedSignal;
const exposedVirtual = plan_mod.exposedVirtual;

const shared_build = @import("../imports.zig");
const classifyResultInit = plan_mod.classifyResultInit;
