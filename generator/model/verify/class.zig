pub fn verifyClassStructure(
    classes: []const Class,
    shell: Class,
    comptime check_options_fields: bool,
) shared_verify.StructureError!void {
    try shared_verify.verifyNonEmpty("class name", shell.name);
    try shared_verify.verifyNonEmpty("class zig name", shell.zig_class_name);
    try shared_verify.verifyNonEmpty("class root prefix", shell.root_prefix);
    try shared_verify.verifyNonEmpty("class path", shell.path);
    try shared_verify.verifyOptionalNonEmpty("class API type", shell.api_type);
    try shared_verify.verifyOptionalNonEmpty("class inherits", shell.inherits);
    try shared_verify.verifyOptionalNonEmpty("class inherits zig", shell.inherits_zig);

    try shared_verify.verifyAncestry(shell.name, shell.ancestors, shell.template_ancestry, shell.inherits);

    if (shell.ancestors.len == 0) {
        if (shell.inherits_zig != null) {
            shared_verify.report("class {s}: root class carries an inheritance fact", .{shell.name});
            return error.FactDisagreement;
        }
    } else if (shell.inherits_zig == null) {
        shared_verify.report("class {s}: derived class is missing its inheritance fact", .{shell.name});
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
            shared_verify.report("class {s}: ancestor `{s}` has no planned class shell", .{ shell.name, ancestor });
            return error.IndexOutOfBounds;
        }
    }

    for (shell.methods) |method| {
        try shared_verify.verifyNonEmpty("class method name", method.name);
        try shared_verify.verifyNonEmpty("class method zig name", method.zig_name);
        for (method.arguments) |argument| {
            try shared_verify.verifyNonEmpty("class argument name", argument.name);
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
                shared_verify.report("class {s} method {s}: inherited entries belong to method exposures", .{ shell.name, method.name });
                return error.FactDisagreement;
            },
        }
    }
}

pub fn verifyClassTypeUses(
    pool: *const TypePool,
    shell: Class,
    require_scalar: bool,
    comptime check_signal_argument_names: bool,
) shared_verify.StructureError!void {
    for (shell.properties) |property| {
        try shared_verify.verifyNonEmpty("class property name", property.name);
        if (property.multi_type) {
            if (property.type_use != null) {
                shared_verify.report("class {s} property {s}: multi-type property carries a type use", .{ shell.name, property.name });
                return error.FactDisagreement;
            }
            continue;
        }
        const type_use = property.type_use orelse {
            shared_verify.report("class {s} property {s}: single-type property is missing its type use", .{ shell.name, property.name });
            return error.EmptyFact;
        };
        try shared_verify.verifyProjectedTypeUse(pool, type_use, true, require_scalar);
    }
    for (shell.signals) |signal| {
        try shared_verify.verifyNonEmpty("class signal name", signal.name);
        try shared_verify.verifyNonEmpty("class signal zig name", signal.zig_name);
        for (signal.arguments) |argument| {
            try shared_verify.verifyNonEmpty("class signal argument name", argument.name);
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
            try shared_verify.verifyProjectedTypeUse(pool, argument.type_use, true, false);
        }
    }
    for (shell.virtuals) |virtual| {
        try shared_verify.verifyNonEmpty("class virtual name", virtual.name);
        try shared_verify.verifyNonEmpty("class virtual zig name", virtual.zig_name);
        for (virtual.arguments) |argument| {
            try shared_verify.verifyNonEmpty("class virtual argument name", argument.name);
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

pub fn verifyClassConstants(
    plan: *const Plan,
    resolver: *const TypeResolver,
    info: *const type_resolver.Info,
    class: Class,
    comptime check_constant_values: bool,
) !void {
    for (class.constants) |constant| {
        if (constant.origin != .own) {
            return fail(
                "class {s} constant {s}: inherited constant is materialized in the own constants slice",
                .{ class.name, constant.name },
            );
        }
    }
    var seen: std.ArrayList([]const u8) = .empty;
    var own_index: usize = 0;
    var exposure_index: usize = 0;
    var current: ?*const type_resolver.Info = info;
    while (current) |class_info| {
        for (class_info.class.constants) |decl| {
            if (containsName(seen.items, decl.name)) continue;
            try seen.append(resolver.arena, decl.name);
            if (class_info == info) {
                if (own_index >= class.constants.len) {
                    return fail("class {s}: planned constants miss `{s}`", .{ class.name, decl.name });
                }
                const planned = class.constants[own_index];
                if (!std.mem.eql(u8, planned.name, decl.name)) {
                    return fail(
                        "class {s}: planned constant `{s}`, declaration has `{s}`",
                        .{ class.name, planned.name, decl.name },
                    );
                }
                if (comptime check_constant_values) {
                    if (planned.value != decl.value) {
                        return fail(
                            "class {s} constant {s}: planned value {d}, declaration has {d}",
                            .{ class.name, decl.name, planned.value, decl.value },
                        );
                    }
                }
                own_index += 1;
                continue;
            }
            if (exposure_index >= class.constant_exposures.len) {
                return fail("class {s}: planned constant exposures miss `{s}`", .{ class.name, decl.name });
            }
            const exposure = class.constant_exposures[exposure_index];
            if (exposure.owner_class_index >= plan.classes.len) {
                return fail(
                    "class {s} constant exposure: owner class index {d} is out of bounds",
                    .{ class.name, exposure.owner_class_index },
                );
            }
            const owner_class = plan.classes[exposure.owner_class_index];
            if (!std.mem.eql(u8, owner_class.name, class_info.class.name)) {
                return fail(
                    "class {s} constant exposure {s}: owner class `{s}`, expected `{s}`",
                    .{ class.name, decl.name, owner_class.name, class_info.class.name },
                );
            }
            if (exposure.member_index >= owner_class.constants.len) {
                return fail(
                    "class {s} constant exposure {s}: member index {d} is out of bounds for {d} own constants",
                    .{ class.name, decl.name, exposure.member_index, owner_class.constants.len },
                );
            }
            const planned = exposedConstant(plan.classes, exposure);
            if (!std.mem.eql(u8, planned.name, decl.name)) {
                return fail(
                    "class {s}: planned constant `{s}`, inheritance order has `{s}`",
                    .{ class.name, planned.name, decl.name },
                );
            }
            if (comptime check_constant_values) {
                if (planned.value != decl.value) {
                    return fail(
                        "class {s} constant {s}: planned value {d}, declaration has {d}",
                        .{ class.name, decl.name, planned.value, decl.value },
                    );
                }
            }
            exposure_index += 1;
        }
        current = resolver.baseInfo(class_info);
    }
    try shared_verify.expectCount("class own constants", class.constants.len, own_index);
    try shared_verify.expectCount("class constant exposures", class.constant_exposures.len, exposure_index);
}

pub fn verifyClassProperties(
    plan: *const Plan,
    pool: *const TypePool,
    resolver: *const TypeResolver,
    info: *const type_resolver.Info,
    class: Class,
    comptime use_planned_multi_type: bool,
) !void {
    for (class.properties) |property| {
        if (property.origin != .own) {
            return fail(
                "class {s} property {s}: inherited property is materialized in the own properties slice",
                .{ class.name, property.name },
            );
        }
    }
    try shared_verify.expectCount("class own properties", class.properties.len, info.class.properties.len);
    for (class.properties, info.class.properties) |planned, decl| {
        if (!std.mem.eql(u8, planned.name, decl.name)) {
            return fail(
                "class {s}: planned property `{s}`, declaration has `{s}`",
                .{ class.name, planned.name, decl.name },
            );
        }
        const planned_multi_type = if (comptime use_planned_multi_type)
            planned.multi_type
        else
            planned.type_use == null;
        if (lowered.isMultiTypeProperty(decl.type) != planned_multi_type) {
            return fail(
                "class {s} property {s}: multi-type special case disagrees with declared type `{s}`",
                .{ class.name, decl.name, decl.type },
            );
        }
        if (comptime use_planned_multi_type) {
            if (planned.multi_type != (planned.type_use == null)) {
                return fail("class {s} property {s}: multi-type flag disagrees with the resolved type use", .{ class.name, decl.name });
            }
        }
        if (planned.type_use) |type_use| {
            try shared_verify.verifyScalarTypeUse(pool, type_use);
        }
    }

    var seen: std.ArrayList([]const u8) = .empty;
    for (class.properties) |property| try seen.append(resolver.arena, property.name);
    var exposure_index: usize = 0;
    var current: ?*const type_resolver.Info = resolver.baseInfo(info);
    while (current) |class_info| {
        for (class_info.class.properties) |decl| {
            if (containsName(seen.items, decl.name)) continue;
            try seen.append(resolver.arena, decl.name);
            if (exposure_index >= class.property_exposures.len) {
                return fail("class {s}: planned property exposures miss `{s}`", .{ class.name, decl.name });
            }
            const exposure = class.property_exposures[exposure_index];
            if (exposure.owner_class_index >= plan.classes.len) {
                return fail(
                    "class {s} property exposure: owner class index {d} is out of bounds",
                    .{ class.name, exposure.owner_class_index },
                );
            }
            const owner_class = plan.classes[exposure.owner_class_index];
            if (!std.mem.eql(u8, owner_class.name, class_info.class.name)) {
                return fail(
                    "class {s} property exposure {s}: owner class `{s}`, expected `{s}`",
                    .{ class.name, decl.name, owner_class.name, class_info.class.name },
                );
            }
            if (exposure.member_index >= owner_class.properties.len) {
                return fail(
                    "class {s} property exposure {s}: member index {d} is out of bounds for {d} own properties",
                    .{ class.name, decl.name, exposure.member_index, owner_class.properties.len },
                );
            }
            const planned = exposedProperty(plan.classes, exposure);
            if (!std.mem.eql(u8, planned.name, decl.name)) {
                return fail(
                    "class {s}: planned property `{s}`, inheritance order has `{s}`",
                    .{ class.name, planned.name, decl.name },
                );
            }
            const planned_multi_type = if (comptime use_planned_multi_type)
                planned.multi_type
            else
                planned.type_use == null;
            if (lowered.isMultiTypeProperty(decl.type) != planned_multi_type) {
                return fail(
                    "class {s} property {s}: multi-type special case disagrees with declared type `{s}`",
                    .{ class.name, decl.name, decl.type },
                );
            }
            if (comptime use_planned_multi_type) {
                if (planned.multi_type != (planned.type_use == null)) {
                    return fail("class {s} property {s}: multi-type flag disagrees with the resolved type use", .{ class.name, decl.name });
                }
            }
            if (planned.type_use) |type_use| {
                try shared_verify.verifyScalarTypeUse(pool, type_use);
            }
            exposure_index += 1;
        }
        current = resolver.baseInfo(class_info);
    }
    try shared_verify.expectCount("class property exposures", class.property_exposures.len, exposure_index);
}

pub const MethodExposurePolicy = struct {
    seed_own_only: bool = false,

    spell_missing_wrapper_as_api_name: bool = false,
};

pub fn verifyClassMethodExposures(
    plan: *const Plan,
    api: *const Api,
    class: Class,
    policy: MethodExposurePolicy,
) !void {
    const resolver = &api.resolver;
    const info = resolver.classInfo(class.name) orelse return fail(
        "class {s}: planned name is not a resolver class",
        .{class.name},
    );
    var previous_ancestor: usize = 0;
    var saw_inherited = false;
    var seen_names: std.StringHashMapUnmanaged(void) = .empty;
    for (class.methods) |method| {
        if (policy.seed_own_only and method.origin != .own) continue;
        try seen_names.put(resolver.arena, method.name, {});
    }
    for (class.method_exposures) |exposure| {
        if (exposure.ancestor_index >= class.ancestors.len) {
            shared_verify.report(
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
        if (exposure.owner_class_index >= plan.classes.len) {
            return fail(
                "class {s} method exposure: owner class index {d} is out of bounds",
                .{ class.name, exposure.owner_class_index },
            );
        }
        const ancestor_name = class.ancestors[exposure.ancestor_index];
        const owner_class = plan.classes[exposure.owner_class_index];
        if (!std.mem.eql(u8, owner_class.name, ancestor_name)) {
            return fail(
                "class {s} method exposure: owner class `{s}`, ancestor {d} is `{s}`",
                .{ class.name, owner_class.name, exposure.ancestor_index, ancestor_name },
            );
        }
        const ancestor_info = resolver.classInfo(ancestor_name) orelse return fail(
            "class {s} method exposure: ancestor `{s}` is not a resolver class",
            .{ class.name, ancestor_name },
        );
        const expected_owner = resolver.zigClassName(ancestor_info.class.name);
        const inherited = switch (exposure.origin) {
            .own => return fail("class {s} method exposure: materialized as an own wrapper", .{class.name}),
            .inherited => |value| value,
        };
        if (!std.mem.eql(u8, inherited.owner_zig, expected_owner)) {
            return fail(
                "class {s} method exposure: forwarder owner `{s}`, ancestor {d} is `{s}`",
                .{ class.name, inherited.owner_zig, exposure.ancestor_index, expected_owner },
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
        const expected_zig_name = if (owner_method.is_virtual)
            info.virtualName(owner_method.name)
        else
            owner_method.zig_name;
        if (!std.mem.eql(u8, exposure.zig_name, expected_zig_name)) {
            return fail(
                "class {s} method exposure {s}: wrapper spelling `{s}`, expected `{s}`",
                .{ class.name, owner_method.name, exposure.zig_name, expected_zig_name },
            );
        }
        const expected_wrapper: ?[]const u8 = if (owner_method.is_virtual)
            ancestor_info.virtualName(owner_method.name)
        else
            null;
        if (!optionalStringsEqual(inherited.wrapper_zig, expected_wrapper)) {
            if (policy.spell_missing_wrapper_as_api_name) {
                return fail(
                    "class {s} method exposure {s}: forward target `{s}`, expected `{s}`",
                    .{
                        class.name,
                        owner_method.name,
                        inherited.wrapper_zig orelse "(api name)",
                        expected_wrapper orelse "(api name)",
                    },
                );
            }
            return fail(
                "class {s} method exposure {s}: forward wrapper `{?s}`, ancestor spelling is `{?s}`",
                .{ class.name, owner_method.name, inherited.wrapper_zig, expected_wrapper },
            );
        }
        if (!std.mem.eql(u8, inherited.doc_owner, expected_owner)) {
            return fail(
                "class {s} method exposure {s}: doc owner `{s}`, expected `{s}`",
                .{ class.name, owner_method.name, inherited.doc_owner, expected_owner },
            );
        }
        const expected_doc_symbol = inherited.wrapper_zig orelse try names.methodName(resolver.arena, owner_method.name);
        if (!std.mem.eql(u8, inherited.doc_symbol, expected_doc_symbol)) {
            return fail(
                "class {s} method exposure {s}: doc symbol `{s}`, expected `{s}`",
                .{ class.name, owner_method.name, inherited.doc_symbol, expected_doc_symbol },
            );
        }
        if (exposure.owner_has_docs != hasText(owner_method.description)) {
            return fail(
                "class {s} method exposure {s}: owner_has_docs is {}, declaring entry says {}",
                .{ class.name, owner_method.name, exposure.owner_has_docs, hasText(owner_method.description) },
            );
        }
        if (seen_names.contains(owner_method.name)) {
            return fail(
                "class {s} method exposure {s}: shadowed name is still exposed",
                .{ class.name, owner_method.name },
            );
        }
        try seen_names.put(resolver.arena, owner_method.name, {});
    }
}

pub fn verifyClassDocumentationAndPaths(class: Class, info: *const type_resolver.Info) !void {
    const declared = info.class;
    if (!optionalStringsEqual(class.docs.brief, declared.brief_description)) {
        return fail("class {s}: planned brief description differs from the resolver entry", .{class.name});
    }
    if (!optionalStringsEqual(class.docs.description, declared.description)) {
        return fail("class {s}: planned description differs from the resolver entry", .{class.name});
    }

    var path_buffer: [512]u8 = undefined;
    var fixed: Io.Writer = .fixed(&path_buffer);
    class_path.writeFile(&fixed, declared, class_path.output_root) catch {
        return fail("class {s}: resolver class path exceeds the verifier buffer", .{class.name});
    };
    const expected_path = fixed.buffered();
    if (!std.mem.eql(u8, class.path, expected_path)) {
        return fail("class {s}: planned path `{s}`, resolver path `{s}`", .{ class.name, class.path, expected_path });
    }
    if (!std.mem.eql(u8, class.custom_path, expected_path)) {
        return fail(
            "class {s}: planned custom path `{s}`, resolver path `{s}`",
            .{ class.name, class.custom_path, expected_path },
        );
    }
}

pub fn verifyClassShellNames(resolver: *const TypeResolver, info: *const type_resolver.Info, class: Class) !void {
    const expected_alias = resolver.zigClassName(class.name);
    if (!std.mem.eql(u8, class.zig_class_name, expected_alias)) {
        return fail(
            "class {s}: planned Zig name `{s}`, resolver spells `{s}`",
            .{ class.name, class.zig_class_name, expected_alias },
        );
    }
    const expected_prefix = try resolver.rootPrefix(resolver.arena, info);
    if (!std.mem.eql(u8, class.root_prefix, expected_prefix)) {
        return fail(
            "class {s}: planned root prefix `{s}`, resolver prefix `{s}`",
            .{ class.name, class.root_prefix, expected_prefix },
        );
    }
}

const std = @import("std");
const Io = std.Io;

const class_path = @import("../class_path.zig");
const lowered = @import("../lowered.zig");
const model = @import("../Api.zig");
const names = @import("../names.zig");
const plan_model = @import("../plan.zig");
const type_resolver = @import("../types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const TypePool = @import("../types/pool.zig").TypePool;
const shared_verify = @import("plan.zig");

const Api = model.Api;
const Plan = plan_model.Plan;
const Class = plan_model.Class;
const containsName = plan_model.containsName;
const exposedConstant = plan_model.exposedConstant;
const exposedProperty = plan_model.exposedProperty;
const fail = shared_verify.fail;
const hasText = plan_model.hasText;
const optionalStringsEqual = shared_verify.optionalStringsEqual;
