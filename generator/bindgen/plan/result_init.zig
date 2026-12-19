pub fn classifyResultInit(resolved: type_resolver.ResolvedType) ResultInit {
    if (resolved.ref.isVariant()) return .nil;
    const name = resolved.ref.builtinName() orelse return .undefined;
    return if (defaults.resultNeedsInit(name)) .init else .undefined;
}

const model = @import("../../model.zig");
const defaults = model.defaults;
const plan = model.plan;
const ResultInit = plan.ResultInit;
const type_resolver = model.types.resolver;
