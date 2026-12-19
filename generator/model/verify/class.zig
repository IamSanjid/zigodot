pub fn verifyClassStructure(
    classes: []const plan.Class,
    shell: plan.Class,
    comptime check_options_fields: bool,
) shared_verify.StructureError!void {
    try common_verify.verifyOptionalNonEmpty("class inherits zig", shell.inherits_zig);

    // Ancestor name shape is plan-owned here; lowered owns index identity.
    try common_verify.verifyAncestryShape(shell.name, shell.ancestors, shell.template_ancestry, shell.inherits);

    if (shell.ancestors.len == 0) {
        if (shell.inherits_zig != null) {
            common_verify.report("class {s}: root class carries an inheritance fact", .{shell.name});
            return error.FactDisagreement;
        }
    } else if (shell.inherits_zig == null) {
        common_verify.report("class {s}: derived class is missing its inheritance fact", .{shell.name});
        return error.EmptyFact;
    }
    for (shell.ancestors) |ancestor| {
        var found = false;
        for (classes) |candidate| {
            if (std.mem.eql(u8, candidate.name, ancestor)) {
                found = true;
                break;
            }
        }
        if (!found) {
            common_verify.report("class {s}: ancestor `{s}` has no planned class shell", .{ shell.name, ancestor });
            return error.IndexOutOfBounds;
        }
    }

    for (shell.constants) |constant| {
        if (constant.origin != .own) {
            common_verify.report("class {s} constant {s}: inherited entries belong to constant exposures", .{ shell.name, constant.name });
            return error.FactDisagreement;
        }
    }
    for (shell.properties) |property| {
        if (property.origin != .own) {
            common_verify.report("class {s} property {s}: inherited entries belong to property exposures", .{ shell.name, property.name });
            return error.FactDisagreement;
        }
    }
    for (shell.signals) |signal| {
        if (signal.origin != .own) {
            common_verify.report("class {s} signal {s}: inherited entries belong to signal exposures", .{ shell.name, signal.name });
            return error.FactDisagreement;
        }
    }
    for (shell.virtuals) |virtual| {
        if (virtual.origin != .own) {
            common_verify.report("class {s} virtual {s}: inherited entries belong to virtual exposures", .{ shell.name, virtual.name });
            return error.FactDisagreement;
        }
    }
    for (shell.methods) |method| {
        for (method.arguments) |argument| {
            try shared_verify.verifyClassArgumentNames(
                shell.name,
                method.name,
                argument.name,
                argument.zig_name,
                argument.member_name,
                argument.actual_name,
            );
        }
        if (comptime check_options_fields) {
            if (method.options) |options| {
                for (options.fields) |field| {
                    try shared_verify.verifyClassArgumentNames(
                        shell.name,
                        method.name,
                        field.name,
                        null,
                        field.member_name,
                        null,
                    );
                }
            }
        }
        switch (method.origin) {
            .own => {},
            .inherited => {
                common_verify.report("class {s} method {s}: inherited entries belong to method exposures", .{ shell.name, method.name });
                return error.FactDisagreement;
            },
        }
    }
}

pub fn verifyClassTypeUses(
    pool: *const TypePool,
    shell: plan.Class,
    require_scalar: bool,
    comptime check_signal_argument_names: bool,
) shared_verify.StructureError!void {
    for (shell.properties) |property| {
        if (property.multi_type) {
            if (property.type_use != null) {
                common_verify.report("class {s} property {s}: multi-type property carries a type use", .{ shell.name, property.name });
                return error.FactDisagreement;
            }
            continue;
        }
        const type_use = property.type_use orelse {
            common_verify.report("class {s} property {s}: single-type property is missing its type use", .{ shell.name, property.name });
            return error.EmptyFact;
        };
        try shared_verify.verifyProjectedTypeUse(pool, type_use, true, require_scalar);
    }
    for (shell.signals) |signal| {
        for (signal.arguments) |argument| {
            if (comptime check_signal_argument_names) {
                try shared_verify.verifyClassArgumentNames(
                    shell.name,
                    signal.name,
                    argument.name,
                    null,
                    argument.member_name,
                    null,
                );
            }
            try shared_verify.verifyProjectedTypeUse(pool, argument.type_use, true, require_scalar);
        }
    }
    for (shell.virtuals) |virtual| {
        for (virtual.arguments) |argument| {
            try shared_verify.verifyClassArgumentNames(
                shell.name,
                virtual.name,
                argument.name,
                argument.zig_name,
                argument.member_name,
                argument.actual_name,
            );
            try shared_verify.verifyProjectedTypeUse(pool, argument.type_use, true, require_scalar);
        }
        try shared_verify.verifyProjectedTypeUse(pool, virtual.returns.*, true, require_scalar);
    }
}

pub fn verifyClassMethodExposures(
    planned: *const plan.Plan,
    class: plan.Class,
) !void {
    var previous_ancestor: usize = 0;
    var saw_inherited = false;
    for (class.method_exposures, 0..) |exposure, exposure_position| {
        if (exposure.ancestor_index >= class.ancestors.len) {
            common_verify.report(
                "class {s} method exposure: ancestor_index {d} is out of bounds for {d} ancestors",
                .{ class.name, exposure.ancestor_index, class.ancestors.len },
            );
            return error.AncestorIndexOutOfBounds;
        }
        if (saw_inherited and exposure.ancestor_index < previous_ancestor) {
            return fail(
                "class {s} method exposure: forwarders are not grouped by ancestor (index {d} after {d})",
                .{ class.name, exposure.ancestor_index, previous_ancestor },
            );
        }
        previous_ancestor = exposure.ancestor_index;
        saw_inherited = true;
        if (exposure.owner_class_index >= planned.classes.len) {
            return fail(
                "class {s} method exposure: owner class index {d} is out of bounds",
                .{ class.name, exposure.owner_class_index },
            );
        }
        const ancestor_name = class.ancestors[exposure.ancestor_index];
        const owner_class = planned.classes[exposure.owner_class_index];
        if (!std.mem.eql(u8, owner_class.name, ancestor_name)) {
            return fail(
                "class {s} method exposure: owner class `{s}`, ancestor {d} is `{s}`",
                .{ class.name, owner_class.name, exposure.ancestor_index, ancestor_name },
            );
        }
        const inherited = switch (exposure.origin) {
            .own => return fail("class {s} method exposure: materialized as an own wrapper", .{class.name}),
            .inherited => |value| value,
        };
        if (!std.mem.eql(u8, inherited.owner_zig, owner_class.zig_class_name)) {
            return fail(
                "class {s} method exposure: forwarder owner `{s}`, ancestor {d} is `{s}`",
                .{ class.name, inherited.owner_zig, exposure.ancestor_index, owner_class.zig_class_name },
            );
        }
        if (!std.mem.eql(u8, inherited.doc_owner, owner_class.zig_class_name)) {
            return fail(
                "class {s} method exposure {s}: doc owner `{s}`, expected `{s}`",
                .{ class.name, owner_class.name, inherited.doc_owner, owner_class.zig_class_name },
            );
        }
        if (exposure.member_index >= owner_class.methods.len) {
            return fail(
                "class {s} method exposure: owner member index {d} is out of bounds for {d} own wrappers",
                .{ class.name, exposure.member_index, owner_class.methods.len },
            );
        }
        const owner_method = owner_class.methods[exposure.member_index];
        if (owner_method.origin != .own) {
            return fail(
                "class {s} method exposure: owner entry {s} is not an own wrapper",
                .{ class.name, owner_method.name },
            );
        }
        if (exposure.owner_has_docs != plan.hasText(owner_method.description)) {
            return fail(
                "class {s} method exposure {s}: owner_has_docs is {}, declaring entry says {}",
                .{ class.name, owner_method.name, exposure.owner_has_docs, plan.hasText(owner_method.description) },
            );
        }
        for (class.methods) |method| {
            if (std.mem.eql(u8, method.name, owner_method.name)) {
                return fail(
                    "class {s} method exposure {s}: shadowed name is still exposed",
                    .{ class.name, owner_method.name },
                );
            }
        }
        for (class.method_exposures[0..exposure_position]) |previous| {
            const previous_owner = planned.classes[previous.owner_class_index];
            const previous_method = previous_owner.methods[previous.member_index];
            if (std.mem.eql(u8, previous_method.name, owner_method.name)) {
                return fail(
                    "class {s} method exposure {s}: shadowed name is still exposed",
                    .{ class.name, owner_method.name },
                );
            }
        }
    }
}

const std = @import("std");

const plan = @import("../plan.zig");
const TypePool = @import("../types/pool.zig").TypePool;
const common_verify = @import("common.zig");
const shared_verify = @import("plan.zig");

const fail = common_verify.fail;
