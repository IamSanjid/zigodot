pub fn verifyClassConstantExposures(plan: *const Plan, api: *const Api, class: Class) !void {
    const resolver = &api.resolver;
    var previous_ancestor: usize = 0;
    var saw_inherited = false;
    var seen_names: std.ArrayList([]const u8) = .empty;
    errdefer seen_names.deinit(resolver.arena);
    for (class.constants) |constant| try seen_names.append(resolver.arena, constant.name);
    for (class.constant_exposures) |exposure| {
        if (exposure.ancestor_index >= class.ancestors.len) {
            shared_verify.report(
                "class {s} constant exposure: ancestor_index {d} is out of bounds for {d} ancestors",
                .{ class.name, exposure.ancestor_index, class.ancestors.len },
            );
            return error.AncestorIndexOutOfBounds;
        }
        if (saw_inherited and exposure.ancestor_index < previous_ancestor) {
            return fail(
                "class {s} constant exposure: exposures are not grouped by ancestor (index {d} after {d})",
                .{ class.name, exposure.ancestor_index, previous_ancestor },
            );
        }
        previous_ancestor = exposure.ancestor_index;
        saw_inherited = true;
        if (exposure.owner_class_index >= plan.classes.len) {
            return fail(
                "class {s} constant exposure: owner class index {d} is out of bounds",
                .{ class.name, exposure.owner_class_index },
            );
        }
        const ancestor_name = class.ancestors[exposure.ancestor_index];
        const owner_class = plan.classes[exposure.owner_class_index];
        if (!std.mem.eql(u8, owner_class.name, ancestor_name)) {
            return fail(
                "class {s} constant exposure: owner class `{s}`, ancestor {d} is `{s}`",
                .{ class.name, owner_class.name, exposure.ancestor_index, ancestor_name },
            );
        }
        if (exposure.member_index >= owner_class.constants.len) {
            return fail(
                "class {s} constant exposure: owner member index {d} is out of bounds for {d} own constants",
                .{ class.name, exposure.member_index, owner_class.constants.len },
            );
        }
        const owner_constant = owner_class.constants[exposure.member_index];
        if (owner_constant.origin != .own) {
            return fail(
                "class {s} constant exposure: owner entry {s} is not an own constant",
                .{ class.name, owner_constant.name },
            );
        }
        if (exposure.owner_has_docs != docs.hasText(owner_constant.description)) {
            return fail(
                "class {s} constant exposure {s}: owner_has_docs is {}, declaring entry says {}",
                .{ class.name, owner_constant.name, exposure.owner_has_docs, docs.hasText(owner_constant.description) },
            );
        }
        for (seen_names.items) |seen| {
            if (std.mem.eql(u8, seen, owner_constant.name)) {
                return fail(
                    "class {s} constant exposure {s}: shadowed name is still exposed",
                    .{ class.name, owner_constant.name },
                );
            }
        }
        try seen_names.append(resolver.arena, owner_constant.name);
    }
}

pub fn verifyClassPropertyExposures(plan: *const Plan, api: *const Api, class: Class) !void {
    const resolver = &api.resolver;
    var previous_ancestor: usize = 0;
    var saw_inherited = false;
    var seen_names: std.ArrayList([]const u8) = .empty;
    errdefer seen_names.deinit(resolver.arena);
    for (class.properties) |property| try seen_names.append(resolver.arena, property.name);
    for (class.property_exposures) |exposure| {
        if (exposure.ancestor_index >= class.ancestors.len) {
            shared_verify.report(
                "class {s} property exposure: ancestor_index {d} is out of bounds for {d} ancestors",
                .{ class.name, exposure.ancestor_index, class.ancestors.len },
            );
            return error.AncestorIndexOutOfBounds;
        }
        if (saw_inherited and exposure.ancestor_index < previous_ancestor) {
            return fail(
                "class {s} property exposure: exposures are not grouped by ancestor (index {d} after {d})",
                .{ class.name, exposure.ancestor_index, previous_ancestor },
            );
        }
        previous_ancestor = exposure.ancestor_index;
        saw_inherited = true;
        if (exposure.owner_class_index >= plan.classes.len) {
            return fail(
                "class {s} property exposure: owner class index {d} is out of bounds",
                .{ class.name, exposure.owner_class_index },
            );
        }
        const ancestor_name = class.ancestors[exposure.ancestor_index];
        const owner_class = plan.classes[exposure.owner_class_index];
        if (!std.mem.eql(u8, owner_class.name, ancestor_name)) {
            return fail(
                "class {s} property exposure: owner class `{s}`, ancestor {d} is `{s}`",
                .{ class.name, owner_class.name, exposure.ancestor_index, ancestor_name },
            );
        }
        if (exposure.member_index >= owner_class.properties.len) {
            return fail(
                "class {s} property exposure: owner member index {d} is out of bounds for {d} own properties",
                .{ class.name, exposure.member_index, owner_class.properties.len },
            );
        }
        const owner_property = owner_class.properties[exposure.member_index];
        if (owner_property.origin != .own) {
            return fail(
                "class {s} property exposure: owner entry {s} is not an own property",
                .{ class.name, owner_property.name },
            );
        }
        if (exposure.owner_has_docs != docs.hasText(owner_property.description)) {
            return fail(
                "class {s} property exposure {s}: owner_has_docs is {}, declaring entry says {}",
                .{ class.name, owner_property.name, exposure.owner_has_docs, docs.hasText(owner_property.description) },
            );
        }
        for (seen_names.items) |seen| {
            if (std.mem.eql(u8, seen, owner_property.name)) {
                return fail(
                    "class {s} property exposure {s}: shadowed name is still exposed",
                    .{ class.name, owner_property.name },
                );
            }
        }
        try seen_names.append(resolver.arena, owner_property.name);
    }
}

pub fn verifyClassSignalExposures(plan: *const Plan, api: *const Api, class: Class) !void {
    const resolver = &api.resolver;
    var previous_ancestor: usize = 0;
    var saw_inherited = false;
    var seen_names: std.ArrayList([]const u8) = .empty;
    errdefer seen_names.deinit(resolver.arena);
    for (class.signals) |signal| try seen_names.append(resolver.arena, signal.name);
    for (class.signal_exposures) |exposure| {
        if (exposure.ancestor_index >= class.ancestors.len) {
            shared_verify.report(
                "class {s} signal exposure: ancestor_index {d} is out of bounds for {d} ancestors",
                .{ class.name, exposure.ancestor_index, class.ancestors.len },
            );
            return error.AncestorIndexOutOfBounds;
        }
        if (saw_inherited and exposure.ancestor_index < previous_ancestor) {
            return fail(
                "class {s} signal exposure: descriptors are not grouped by ancestor (index {d} after {d})",
                .{ class.name, exposure.ancestor_index, previous_ancestor },
            );
        }
        previous_ancestor = exposure.ancestor_index;
        saw_inherited = true;
        if (exposure.owner_class_index >= plan.classes.len) {
            return fail(
                "class {s} signal exposure: owner class index {d} is out of bounds",
                .{ class.name, exposure.owner_class_index },
            );
        }
        const ancestor_name = class.ancestors[exposure.ancestor_index];
        const owner_class = plan.classes[exposure.owner_class_index];
        if (!std.mem.eql(u8, owner_class.name, ancestor_name)) {
            return fail(
                "class {s} signal exposure: owner class `{s}`, ancestor {d} is `{s}`",
                .{ class.name, owner_class.name, exposure.ancestor_index, ancestor_name },
            );
        }
        if (exposure.member_index >= owner_class.signals.len) {
            return fail(
                "class {s} signal exposure: owner member index {d} is out of bounds for {d} own signals",
                .{ class.name, exposure.member_index, owner_class.signals.len },
            );
        }
        const owner_signal = owner_class.signals[exposure.member_index];
        if (owner_signal.origin != .own) {
            return fail(
                "class {s} signal exposure: owner entry {s} is not an own signal",
                .{ class.name, owner_signal.name },
            );
        }
        if (exposure.owner_has_docs != docs.hasText(owner_signal.description)) {
            return fail(
                "class {s} signal exposure {s}: owner_has_docs is {}, declaring entry says {}",
                .{ class.name, owner_signal.name, exposure.owner_has_docs, docs.hasText(owner_signal.description) },
            );
        }
        for (seen_names.items) |seen| {
            if (std.mem.eql(u8, seen, owner_signal.name)) {
                return fail(
                    "class {s} signal exposure {s}: shadowed name is still exposed",
                    .{ class.name, owner_signal.name },
                );
            }
        }
        try seen_names.append(resolver.arena, owner_signal.name);
    }
}

pub fn verifyClassVirtualExposures(plan: *const Plan, api: *const Api, class: Class) !void {
    const resolver = &api.resolver;
    const info = resolver.get(class.name) orelse return fail(
        "class {s}: planned name is not a resolver class",
        .{class.name},
    );
    var previous_ancestor: usize = 0;
    var saw_inherited = false;
    var seen_names: std.ArrayList([]const u8) = .empty;
    errdefer seen_names.deinit(resolver.arena);
    for (class.virtuals) |virtual| try seen_names.append(resolver.arena, virtual.name);
    for (class.virtual_exposures) |exposure| {
        if (exposure.ancestor_index >= class.ancestors.len) {
            shared_verify.report(
                "class {s} virtual exposure: ancestor_index {d} is out of bounds for {d} ancestors",
                .{ class.name, exposure.ancestor_index, class.ancestors.len },
            );
            return error.AncestorIndexOutOfBounds;
        }
        if (saw_inherited and exposure.ancestor_index < previous_ancestor) {
            return fail(
                "class {s} virtual exposure: hooks are not grouped by ancestor (index {d} after {d})",
                .{ class.name, exposure.ancestor_index, previous_ancestor },
            );
        }
        previous_ancestor = exposure.ancestor_index;
        saw_inherited = true;
        if (exposure.owner_class_index >= plan.classes.len) {
            return fail(
                "class {s} virtual exposure: owner class index {d} is out of bounds",
                .{ class.name, exposure.owner_class_index },
            );
        }
        const ancestor_name = class.ancestors[exposure.ancestor_index];
        const owner_class = plan.classes[exposure.owner_class_index];
        if (!std.mem.eql(u8, owner_class.name, ancestor_name)) {
            return fail(
                "class {s} virtual exposure: owner class `{s}`, ancestor {d} is `{s}`",
                .{ class.name, owner_class.name, exposure.ancestor_index, ancestor_name },
            );
        }
        if (exposure.member_index >= owner_class.virtuals.len) {
            return fail(
                "class {s} virtual exposure: owner member index {d} is out of bounds for {d} own virtuals",
                .{ class.name, exposure.member_index, owner_class.virtuals.len },
            );
        }
        const owner_virtual = owner_class.virtuals[exposure.member_index];
        if (owner_virtual.origin != .own) {
            return fail(
                "class {s} virtual exposure: owner entry {s} is not an own virtual",
                .{ class.name, owner_virtual.name },
            );
        }
        const expected_zig_name = resolver.virtualName(info, owner_virtual.name);
        if (!std.mem.eql(u8, exposure.zig_name, expected_zig_name)) {
            return fail(
                "class {s} virtual exposure {s}: hook spelling `{s}`, expected `{s}`",
                .{ class.name, owner_virtual.name, exposure.zig_name, expected_zig_name },
            );
        }
        const expected_owner_zig = blk: {
            const base_info = resolver.baseInfo(info) orelse {
                return fail(
                    "class {s} virtual exposure {s}: no direct base to alias",
                    .{ class.name, owner_virtual.name },
                );
            };
            break :blk resolver.virtualName(base_info, owner_virtual.name);
        };
        if (!std.mem.eql(u8, exposure.owner_zig_name, expected_owner_zig)) {
            return fail(
                "class {s} virtual exposure {s}: Meta spelling `{s}`, expected `{s}`",
                .{ class.name, owner_virtual.name, exposure.owner_zig_name, expected_owner_zig },
            );
        }
        const ancestor_info = resolver.get(ancestor_name) orelse return fail(
            "class {s} virtual exposure: ancestor `{s}` is not a resolver class",
            .{ class.name, ancestor_name },
        );
        const expected_declaring = resolver.virtualName(ancestor_info, owner_virtual.name);
        if (!std.mem.eql(u8, exposure.declaring_zig_name, expected_declaring)) {
            return fail(
                "class {s} virtual exposure {s}: declaring spelling `{s}`, expected `{s}`",
                .{ class.name, owner_virtual.name, exposure.declaring_zig_name, expected_declaring },
            );
        }
        if (exposure.owner_has_docs != docs.hasText(owner_virtual.description)) {
            return fail(
                "class {s} virtual exposure {s}: owner_has_docs is {}, declaring entry says {}",
                .{ class.name, owner_virtual.name, exposure.owner_has_docs, docs.hasText(owner_virtual.description) },
            );
        }
        for (seen_names.items) |seen| {
            if (std.mem.eql(u8, seen, owner_virtual.name)) {
                return fail(
                    "class {s} virtual exposure {s}: shadowed name is still exposed",
                    .{ class.name, owner_virtual.name },
                );
            }
        }
        try seen_names.append(resolver.arena, owner_virtual.name);
    }
}

pub fn verifyClassVirtual(
    type_pool_value: *const TypePool,
    resolver: *const TypeResolver,
    info: *const type_resolver.Info,
    class: Class,
    virtual: ClassVirtual,
) !void {
    const decl = findDeclaredVirtual(resolver, info, virtual.name) orelse return fail(
        "class {s} virtual {s}: no schema method declares the hook",
        .{ class.name, virtual.name },
    );
    if (!decl.is_virtual) {
        return fail("class {s} virtual {s}: planned method is not virtual", .{ class.name, decl.name });
    }
    if (virtual.required != decl.is_required) {
        return fail(
            "class {s} virtual {s}: required is {}, the declaration says {}",
            .{ class.name, decl.name, virtual.required, decl.is_required },
        );
    }
    if (virtual.zig_name.len == 0) {
        return fail("class {s} virtual {s}: empty generated name", .{ class.name, decl.name });
    }
    const expected_name = resolver.virtualName(info, decl.name);
    if (!std.mem.eql(u8, virtual.zig_name, expected_name)) {
        return fail(
            "class {s} virtual {s}: planned name `{s}`, resolver spells `{s}`",
            .{ class.name, decl.name, virtual.zig_name, expected_name },
        );
    }
    const expected_declaring = switch (virtual.origin) {
        .own => null,
        .inherited => |inherited| blk: {
            if (inherited.ancestor_index >= class.ancestors.len) {
                return fail(
                    "class {s} virtual {s}: declaring ancestor index {d} is out of bounds",
                    .{ class.name, decl.name, inherited.ancestor_index },
                );
            }
            const declaring_info = resolver.get(class.ancestors[inherited.ancestor_index]) orelse {
                return fail(
                    "class {s} virtual {s}: declaring ancestor `{s}` is not a resolver class",
                    .{ class.name, decl.name, class.ancestors[inherited.ancestor_index] },
                );
            };
            break :blk resolver.virtualName(declaring_info, decl.name);
        },
    };
    if (!optionalStringsEqual(virtual.declaring_zig_name, expected_declaring)) {
        return fail(
            "class {s} virtual {s}: declaring name {?s}, resolver spells {?s}",
            .{ class.name, decl.name, virtual.declaring_zig_name, expected_declaring },
        );
    }
    try shared_verify.expectCount("class virtual arguments", virtual.arguments.len, decl.arguments.len);
    switch (virtual.origin) {
        .own => {
            if (virtual.hash != decl.hash or virtual.is_static != decl.is_static or virtual.is_const != decl.is_const) {
                return fail("class {s} virtual {s}: planned flags or hash disagree with the declaration", .{ class.name, decl.name });
            }
            if (virtual.owner_has_docs) {
                return fail("class {s} virtual {s}: own entry carries an inherited-docs flag", .{ class.name, decl.name });
            }
            if (!optionalStringsEqual(virtual.description, decl.description)) {
                return fail("class {s} virtual {s}: planned description differs from the declaration", .{ class.name, decl.name });
            }
        },
        .inherited => {
            if (virtual.description != null) {
                return fail("class {s} virtual {s}: inherited entry keeps the owner's description", .{ class.name, decl.name });
            }
            if (virtual.owner_has_docs != docs.hasText(decl.description)) {
                return fail(
                    "class {s} virtual {s}: inherited docs flag disagrees with the declaration",
                    .{ class.name, decl.name },
                );
            }
            if (virtual.hash != 0 or virtual.is_static != decl.is_static or virtual.is_const != decl.is_const) {
                return fail("class {s} virtual {s}: inherited flags or hash disagree with the declaration", .{ class.name, decl.name });
            }
        },
    }
    for (virtual.arguments) |argument| {
        try shared_verify.verifyScalarTypeUse(type_pool_value, argument.type_use);
    }
    try shared_verify.verifyScalarTypeUse(type_pool_value, virtual.returns.*);
}

fn findDeclaredVirtual(
    resolver: *const TypeResolver,
    info: *const type_resolver.Info,
    raw_name: []const u8,
) ?model.ClassMethod {
    var current: ?*const type_resolver.Info = info;
    while (current) |class_info| {
        for (class_info.class.methods) |method| {
            if (!method.is_virtual) continue;
            if (std.mem.eql(u8, method.name, raw_name)) return method;
        }
        current = resolver.baseInfo(class_info);
    }
    return null;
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
const option_fields = @import("../../../model/options.zig");
const shared_verify = @import("../../../model/plan_verify.zig");
const type_resolver = @import("../../../model/type_resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const TypePool = @import("../../../model/type_pool.zig").TypePool;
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

const helpers = @import("facts.zig");
const fail = helpers.fail;
const importsEqual = helpers.importsEqual;
const optionalStringsEqual = helpers.optionalStringsEqual;
const verifyArgumentDefault = helpers.verifyArgumentDefault;

const shared_build = @import("../imports.zig");
const ClassImportBuilder = shared_build.ClassImportBuilder;
const accountClassImports = shared_build.accountClassImports;
const accountImports = shared_build.accountImports;
const accountResolvedImports = shared_build.accountResolvedImports;
const containsName = shared_build.containsName;
const isHandwritten = shared_build.isHandwritten;
const writeSingletonClassPath = shared_build.writeSingletonClassPath;
