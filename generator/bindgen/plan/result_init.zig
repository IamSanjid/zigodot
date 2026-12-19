pub fn classifyResultInit(resolved: type_resolver.ResolvedType) ResultInit {
    if (resolved.ref.isVariant()) return .nil;
    const name = resolved.ref.builtinName() orelse return .undefined;
    return if (defaults.resultNeedsInit(name)) .init else .undefined;
}

const defaults = @import("../../model/defaults.zig");
const plan = @import("../../model/plan.zig");
const ResultInit = plan.ResultInit;
const type_resolver = @import("../../model/types/resolver.zig");
