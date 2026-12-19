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
    try shared_verify.verifyDefaultFacts(
        argument.type,
        planned.parsed,
        declared,
        planned.inline_default,
        "{s} {s} argument {s}",
        .{ owner, member, argument.name },
        "declaration",
    );
    try verifyDefaultDecisions(owner, member, argument.name, argument.type, planned);
}

pub fn verifyBuiltinArgumentDefault(owner: []const u8, member: []const u8, argument: Argument) !void {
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
    try verifyDefaultDecisions(owner, member, argument.name, argument.type, planned);
}

fn verifyDefaultDecisions(
    owner: []const u8,
    member: []const u8,
    argument_name: []const u8,
    raw_type: []const u8,
    planned: Default,
) !void {
    const expected_deinit = defaults.needsDeinit(raw_type, planned.parsed);
    if (planned.needs_deinit != expected_deinit) {
        return fail(
            "{s} {s} argument {s}: needs_deinit is {}, shared policy says {}",
            .{ owner, member, argument_name, planned.needs_deinit, expected_deinit },
        );
    }
    const expected_empty = defaults.isEmptyConstructor(planned.parsed);
    if (planned.empty_constructor != expected_empty) {
        return fail(
            "{s} {s} argument {s}: empty_constructor is {}, shared policy says {}",
            .{ owner, member, argument_name, planned.empty_constructor, expected_empty },
        );
    }
}

pub fn verifyResultInit(
    pool: *const TypePool,
    owner: []const u8,
    member: []const u8,
    returns: TypeUse,
) !void {
    try shared_verify.verifyTypeId(pool, returns.type_id);
    const resolved = pool.resolved(returns.type_id);
    const expected = classifyResultInit(resolved);
    if (returns.result_init != expected) {
        return fail(
            "{s} {s}: result initializer {s}, shared policy says {s} for `{s}`",
            .{ owner, member, @tagName(returns.result_init), @tagName(expected), resolved.zig },
        );
    }
}

const std = @import("std");

const defaults = @import("../../../model/defaults.zig");
const common_verify = @import("../../../model/verify/common.zig");
const fail = common_verify.fail;
const shared_verify = @import("../../../model/verify/plan.zig");

const TypePool = @import("../../../model/types/pool.zig").TypePool;

const plan = @import("../../../model/plan.zig");
const Argument = plan.Argument;
const ClassArgument = plan.ClassArgument;
const Default = plan.Default;
const TypeUse = plan.TypeUse;

const result_init = @import("../result_init.zig");
const classifyResultInit = result_init.classifyResultInit;
