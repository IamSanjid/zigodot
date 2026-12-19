pub fn verifyArgumentDefault(builtin_name: []const u8, method_name: []const u8, argument: Argument) !void {
    const default = argument.default orelse return;
    try shared_verify.verifyDefaultFacts(
        argument.type,
        default.parsed,
        default.value,
        default.inline_default,
        "builtin {s} {s} argument {s}",
        .{ builtin_name, method_name, argument.name },
        "planned literal",
    );
}

const shared_verify = @import("../../../model/verify/plan.zig");

const plan = @import("../../../model/plan.zig");
const Argument = plan.Argument;
