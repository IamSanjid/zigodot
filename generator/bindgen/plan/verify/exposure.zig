pub fn verifyClassConstantExposures(plan: *const Plan, api: *const Api, class: Class) !void {
    return verifyExposures(plan, api, class, .{
        .own_field = "constants",
        .exposures_field = "constant_exposures",
        .kind = "constant",
        .grouped_noun = "exposures",
        .own_plural = "own constants",
        .own_singular = "an own constant",
    });
}

pub fn verifyClassPropertyExposures(plan: *const Plan, api: *const Api, class: Class) !void {
    return verifyExposures(plan, api, class, .{
        .own_field = "properties",
        .exposures_field = "property_exposures",
        .kind = "property",
        .grouped_noun = "exposures",
        .own_plural = "own properties",
        .own_singular = "an own property",
    });
}

pub fn verifyClassSignalExposures(plan: *const Plan, api: *const Api, class: Class) !void {
    return verifyExposures(plan, api, class, .{
        .own_field = "signals",
        .exposures_field = "signal_exposures",
        .kind = "signal",
        .grouped_noun = "descriptors",
        .own_plural = "own signals",
        .own_singular = "an own signal",
    });
}

fn verifySignalPayload(
    class: Class,
    exposure: ClassSignalExposure,
    owner_signal: ClassSignal,
) !void {
    const expected_is_object = std.mem.eql(u8, class.name, "Object");
    if (!std.mem.eql(u8, exposure.class_name, class.name)) {
        return fail(
            "class {s} signal exposure {s}: descriptor targets class {s}",
            .{ class.name, owner_signal.name, exposure.class_name },
        );
    }
    if (exposure.is_object != expected_is_object) {
        return fail(
            "class {s} signal exposure {s}: is_object is {}, expected {}",
            .{ class.name, owner_signal.name, exposure.is_object, expected_is_object },
        );
    }
}

pub fn verifyClassVirtualExposures(plan: *const Plan, api: *const Api, class: Class) !void {
    return verifyExposures(plan, api, class, .{
        .own_field = "virtuals",
        .exposures_field = "virtual_exposures",
        .kind = "virtual",
        .grouped_noun = "hooks",
        .own_plural = "own virtuals",
        .own_singular = "an own virtual",
        .need_info = true,
    });
}

fn verifyVirtualPayload(
    resolver: *const type_resolver.TypeResolver,
    info: *const type_resolver.Info,
    class: Class,
    exposure: ClassVirtualExposure,
    owner_virtual: ClassVirtual,
    ancestor_name: []const u8,
) !void {
    const expected_zig_name = info.virtualName(owner_virtual.name);
    if (!std.mem.eql(u8, exposure.zig_name, expected_zig_name)) {
        return fail(
            "class {s} virtual exposure {s}: hook spelling `{s}`, expected `{s}`",
            .{ class.name, owner_virtual.name, exposure.zig_name, expected_zig_name },
        );
    }
    const ancestor_info = resolver.classInfo(ancestor_name) orelse return fail(
        "class {s} virtual exposure: ancestor `{s}` is not a resolver class",
        .{ class.name, ancestor_name },
    );
    const expected_declaring = ancestor_info.virtualName(owner_virtual.name);
    if (!std.mem.eql(u8, exposure.declaring_zig_name, expected_declaring)) {
        return fail(
            "class {s} virtual exposure {s}: declaring spelling `{s}`, expected `{s}`",
            .{ class.name, owner_virtual.name, exposure.declaring_zig_name, expected_declaring },
        );
    }
}

fn verifyExposures(
    plan: *const Plan,
    api: *const Api,
    class: Class,
    comptime surface: Surface,
) !void {
    const resolver = &api.resolver;
    const info: ?*const type_resolver.Info = if (surface.need_info)
        resolver.classInfo(class.name) orelse return fail(
            "class {s}: planned name is not a resolver class",
            .{class.name},
        )
    else
        null;
    var previous_ancestor: usize = 0;
    var saw_inherited = false;
    var seen_names: std.StringHashMapUnmanaged(void) = .empty;
    for (@field(class, surface.own_field)) |member| try seen_names.put(resolver.arena, member.name, {});
    for (@field(class, surface.exposures_field)) |exposure| {
        if (exposure.ancestor_index >= class.ancestors.len) {
            shared_verify.report(
                "class {s} {s} exposure: ancestor_index {d} is out of bounds for {d} ancestors",
                .{ class.name, surface.kind, exposure.ancestor_index, class.ancestors.len },
            );
            return error.AncestorIndexOutOfBounds;
        }
        if (saw_inherited and exposure.ancestor_index < previous_ancestor) {
            return fail(
                "class {s} {s} exposure: {s} are not grouped by ancestor (index {d} after {d})",
                .{ class.name, surface.kind, surface.grouped_noun, exposure.ancestor_index, previous_ancestor },
            );
        }
        previous_ancestor = exposure.ancestor_index;
        saw_inherited = true;
        if (exposure.owner_class_index >= plan.classes.len) {
            return fail(
                "class {s} {s} exposure: owner class index {d} is out of bounds",
                .{ class.name, surface.kind, exposure.owner_class_index },
            );
        }
        const ancestor_name = class.ancestors[exposure.ancestor_index];
        const owner_class = plan.classes[exposure.owner_class_index];
        if (!std.mem.eql(u8, owner_class.name, ancestor_name)) {
            return fail(
                "class {s} {s} exposure: owner class `{s}`, ancestor {d} is `{s}`",
                .{ class.name, surface.kind, owner_class.name, exposure.ancestor_index, ancestor_name },
            );
        }
        const owner_members = @field(owner_class, surface.own_field);
        if (exposure.member_index >= owner_members.len) {
            return fail(
                "class {s} {s} exposure: owner member index {d} is out of bounds for {d} {s}",
                .{ class.name, surface.kind, exposure.member_index, owner_members.len, surface.own_plural },
            );
        }
        const owner_member = owner_members[exposure.member_index];
        if (owner_member.origin != .own) {
            return fail(
                "class {s} {s} exposure: owner entry {s} is not {s}",
                .{ class.name, surface.kind, owner_member.name, surface.own_singular },
            );
        }
        if (comptime std.mem.eql(u8, surface.kind, "signal")) {
            try verifySignalPayload(class, exposure, owner_member);
        } else if (comptime surface.need_info) {
            try verifyVirtualPayload(resolver, info.?, class, exposure, owner_member, ancestor_name);
        }
        const expected_has_docs = docs.hasText(owner_member.description);
        if (exposure.owner_has_docs != expected_has_docs) {
            return fail(
                "class {s} {s} exposure {s}: owner_has_docs is {}, declaring entry says {}",
                .{ class.name, surface.kind, owner_member.name, exposure.owner_has_docs, expected_has_docs },
            );
        }
        if (seen_names.contains(owner_member.name)) {
            return fail(
                "class {s} {s} exposure {s}: shadowed name is still exposed",
                .{ class.name, surface.kind, owner_member.name },
            );
        }
        try seen_names.put(resolver.arena, owner_member.name, {});
    }
}

pub fn verifyClassVirtual(
    types: *const TypePool,
    resolver: *const type_resolver.TypeResolver,
    info: *const type_resolver.Info,
    class: Class,
    virtual: ClassVirtual,
) !void {
    const decl = findDeclaredVirtual(resolver, info, virtual.name) orelse return fail(
        "class {s} virtual {s}: no schema method declares the hook",
        .{ class.name, virtual.name },
    );
    if (virtual.required != decl.is_required) {
        return fail(
            "class {s} virtual {s}: required is {}, the declaration says {}",
            .{ class.name, decl.name, virtual.required, decl.is_required },
        );
    }
    if (virtual.zig_name.len == 0) {
        return fail("class {s} virtual {s}: empty generated name", .{ class.name, decl.name });
    }
    const expected_name = info.virtualName(decl.name);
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
            const declaring_info = resolver.classInfo(class.ancestors[inherited.ancestor_index]) orelse {
                return fail(
                    "class {s} virtual {s}: declaring ancestor `{s}` is not a resolver class",
                    .{ class.name, decl.name, class.ancestors[inherited.ancestor_index] },
                );
            };
            break :blk declaring_info.virtualName(decl.name);
        },
    };
    if (!optionalStringsEqual(virtual.declaring_zig_name, expected_declaring)) {
        return fail(
            "class {s} virtual {s}: declaring name {?s}, resolver spells {?s}",
            .{ class.name, decl.name, virtual.declaring_zig_name, expected_declaring },
        );
    }
    if (virtual.owner_zig_name != null) {
        return fail(
            "class {s} virtual {s}: owner name {?s}, expected null",
            .{ class.name, decl.name, virtual.owner_zig_name },
        );
    }
    try verifyClassVirtualDeclaration(virtual, decl, class.name);
    try shared_verify.expectCount("class virtual arguments", virtual.arguments.len, decl.arguments.len);
    for (virtual.arguments) |argument| {
        try shared_verify.verifyScalarTypeUse(types, argument.type_use);
        try verifyArgumentDefault(class.name, decl.name, argument);
    }
    try shared_verify.verifyScalarTypeUse(types, virtual.returns.*);
}

pub const findDeclaredVirtual = shared_exposure.findDeclaredVirtual;

pub fn verifyClassVirtualDeclaration(
    virtual: ClassVirtual,
    declared: model.ClassMethod,
    class_name: []const u8,
) !void {
    switch (virtual.origin) {
        .own => {
            if (!optionalStringsEqual(virtual.description, declared.description)) {
                return fail("class {s} virtual {s}: planned description differs from the declaration", .{ class_name, declared.name });
            }
            if (virtual.owner_has_docs) {
                return fail("class {s} virtual {s}: own entry carries an inherited-docs flag", .{ class_name, declared.name });
            }
            if (virtual.hash != declared.hash) {
                return fail("class {s} virtual {s}: planned hash differs from the declaration", .{ class_name, declared.name });
            }
        },
        .inherited => {
            if (virtual.description != null) {
                return fail("class {s} virtual {s}: inherited entry keeps the owner's description", .{ class_name, declared.name });
            }
            if (virtual.owner_has_docs != docs.hasText(declared.description)) {
                return fail(
                    "class {s} virtual {s}: inherited docs flag disagrees with the declaration",
                    .{ class_name, declared.name },
                );
            }
            if (virtual.hash != 0) {
                return fail("class {s} virtual {s}: inherited entry carries a hash", .{ class_name, declared.name });
            }
        },
    }
    if (virtual.is_static != declared.is_static or virtual.is_const != declared.is_const) {
        return fail("class {s} virtual {s}: planned flags disagree with the declaration", .{ class_name, declared.name });
    }
    const declared_return = declared.return_value orelse model.ReturnSpec{ .type = "void" };
    if (!std.mem.eql(u8, virtual.return_raw, declared_return.type)) {
        return fail("class {s} virtual {s}: planned return type differs from the declaration", .{ class_name, declared.name });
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
const shared_exposure = @import("../../../model/verify/exposure.zig");
const Surface = shared_exposure.Surface;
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
const ClassSignal = plan_mod.ClassSignal;
const ClassSignalExposure = plan_mod.ClassSignalExposure;
const ClassVirtual = plan_mod.ClassVirtual;
const ClassVirtualExposure = plan_mod.ClassVirtualExposure;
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

const helpers = @import("facts.zig");
const fail = helpers.fail;
const importsEqual = helpers.importsEqual;
const optionalStringsEqual = helpers.optionalStringsEqual;
const verifyArgumentDefault = helpers.verifyArgumentDefault;
const verifyResultInit = helpers.verifyResultInit;

const shared_build = @import("../imports.zig");
const ClassImportBuilder = shared_build.ClassImportBuilder;
const accountClassImports = shared_build.accountClassImports;
const accountImports = shared_build.accountImports;
const classifyResultInit = plan_mod.classifyResultInit;
