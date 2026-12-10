pub const Surface = struct {
    own_field: []const u8,

    exposures_field: []const u8,

    kind: []const u8,

    grouped_noun: []const u8,

    own_plural: []const u8,

    own_singular: []const u8,

    need_info: bool = false,

    need_signal_payload: bool = false,

    need_virtual_owner_name: bool = false,
};

pub const SharedSpan = struct {
    ptr: usize,
    len: usize,

    pub fn fromSlice(comptime Elem: type, slice: []const Elem) SharedSpan {
        return .{ .ptr = @intFromPtr(slice.ptr), .len = slice.len };
    }
};

pub fn findDeclaredVirtual(
    resolver: *const type_resolver.TypeResolver,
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

pub fn expectSharedArguments(
    comptime kind: []const u8,
    class_name: []const u8,
    member_name: []const u8,
    borrowed: SharedSpan,
    owned: SharedSpan,
) !void {
    if (borrowed.len != owned.len) {
        return fail(
            "class {s} {s} {s}: inherited argument count {d}, declaring entry has {d}",
            .{ class_name, kind, member_name, borrowed.len, owned.len },
        );
    }
    if (borrowed.len != 0 and borrowed.ptr != owned.ptr) {
        return fail(
            "class {s} {s} {s}: inherited arguments are a copy, not the declaring entry's slice",
            .{ class_name, kind, member_name },
        );
    }
}

pub fn expectSharedReturns(
    comptime kind: []const u8,
    class_name: []const u8,
    member_name: []const u8,
    borrowed: usize,
    owned: usize,
) !void {
    if (borrowed != owned) {
        return fail(
            "class {s} {s} {s}: inherited return spec is a copy, not the declaring entry's",
            .{ class_name, kind, member_name },
        );
    }
}

pub fn verifySharedClassArguments(plan: *const plan_model.Plan) !void {
    for (plan.classes) |class| {
        for (class.method_exposures) |exposure| {
            if (exposure.owner_class_index >= plan.classes.len or
                exposure.member_index >= plan.classes[exposure.owner_class_index].methods.len)
            {
                return fail(
                    "class {s} method exposure: owner entry is out of bounds",
                    .{class.name},
                );
            }
            const owned = plan.classes[exposure.owner_class_index].methods[exposure.member_index];
            const view = plan_model.exposedMethod(plan.classes, exposure);
            try expectSharedArguments(
                "method",
                class.name,
                owned.name,
                SharedSpan.fromSlice(plan_model.ClassArgument, view.arguments),
                SharedSpan.fromSlice(plan_model.ClassArgument, owned.arguments),
            );
            try expectSharedReturns(
                "method",
                class.name,
                owned.name,
                @intFromPtr(view.returns),
                @intFromPtr(owned.returns),
            );
        }
        for (class.virtual_exposures) |exposure| {
            if (exposure.owner_class_index >= plan.classes.len or
                exposure.member_index >= plan.classes[exposure.owner_class_index].virtuals.len)
            {
                return fail("class {s} virtual exposure: owner entry is out of bounds", .{class.name});
            }
            const owned = plan.classes[exposure.owner_class_index].virtuals[exposure.member_index];
            const view = plan_model.exposedVirtual(plan.classes, exposure);
            try expectSharedArguments(
                "virtual",
                class.name,
                owned.name,
                SharedSpan.fromSlice(plan_model.ClassArgument, view.arguments),
                SharedSpan.fromSlice(plan_model.ClassArgument, owned.arguments),
            );
            try expectSharedReturns(
                "virtual",
                class.name,
                owned.name,
                @intFromPtr(view.returns),
                @intFromPtr(owned.returns),
            );
        }
        for (class.signal_exposures) |exposure| {
            if (exposure.owner_class_index >= plan.classes.len or
                exposure.member_index >= plan.classes[exposure.owner_class_index].signals.len)
            {
                return fail("class {s} signal exposure: owner entry is out of bounds", .{class.name});
            }
            const owned = plan.classes[exposure.owner_class_index].signals[exposure.member_index];
            const view = plan_model.exposedSignal(plan.classes, exposure);
            try expectSharedArguments(
                "signal",
                class.name,
                owned.name,
                SharedSpan.fromSlice(plan_model.ClassSignalArgument, view.arguments),
                SharedSpan.fromSlice(plan_model.ClassSignalArgument, owned.arguments),
            );
        }
    }
}

pub fn verifyClassConstantExposures(plan: *const plan_model.Plan, api: *const model.Api, class: plan_model.Class) !void {
    return verifyExposures(plan, api, class, .{
        .own_field = "constants",
        .exposures_field = "constant_exposures",
        .kind = "constant",
        .grouped_noun = "exposures",
        .own_plural = "own constants",
        .own_singular = "an own constant",
    });
}

pub fn verifyClassPropertyExposures(plan: *const plan_model.Plan, api: *const model.Api, class: plan_model.Class) !void {
    return verifyExposures(plan, api, class, .{
        .own_field = "properties",
        .exposures_field = "property_exposures",
        .kind = "property",
        .grouped_noun = "exposures",
        .own_plural = "own properties",
        .own_singular = "an own property",
    });
}

pub fn verifyClassSignalExposures(
    plan: *const plan_model.Plan,
    api: *const model.Api,
    class: plan_model.Class,
    comptime need_signal_payload: bool,
) !void {
    return verifyExposures(plan, api, class, .{
        .own_field = "signals",
        .exposures_field = "signal_exposures",
        .kind = "signal",
        .grouped_noun = "descriptors",
        .own_plural = "own signals",
        .own_singular = "an own signal",
        .need_signal_payload = need_signal_payload,
    });
}

fn verifySignalPayload(
    class: plan_model.Class,
    exposure: plan_model.ClassSignalExposure,
    owner_signal: plan_model.ClassSignal,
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

pub fn verifyClassVirtualExposures(
    plan: *const plan_model.Plan,
    api: *const model.Api,
    class: plan_model.Class,
    comptime need_virtual_owner_name: bool,
) !void {
    return verifyExposures(plan, api, class, .{
        .own_field = "virtuals",
        .exposures_field = "virtual_exposures",
        .kind = "virtual",
        .grouped_noun = "hooks",
        .own_plural = "own virtuals",
        .own_singular = "an own virtual",
        .need_info = true,
        .need_virtual_owner_name = need_virtual_owner_name,
    });
}

fn verifyVirtualPayload(
    resolver: *const type_resolver.TypeResolver,
    info: *const type_resolver.Info,
    class: plan_model.Class,
    exposure: plan_model.ClassVirtualExposure,
    owner_virtual: plan_model.ClassVirtual,
    ancestor_name: []const u8,
    comptime need_virtual_owner_name: bool,
) !void {
    const expected_zig_name = info.virtualName(owner_virtual.name);
    if (!std.mem.eql(u8, exposure.zig_name, expected_zig_name)) {
        return fail(
            "class {s} virtual exposure {s}: hook spelling `{s}`, expected `{s}`",
            .{ class.name, owner_virtual.name, exposure.zig_name, expected_zig_name },
        );
    }
    if (comptime need_virtual_owner_name) {
        const expected_owner_zig = blk: {
            const base_info = resolver.baseInfo(info) orelse {
                return fail(
                    "class {s} virtual exposure {s}: no direct base to alias",
                    .{ class.name, owner_virtual.name },
                );
            };
            break :blk base_info.virtualName(owner_virtual.name);
        };
        if (!std.mem.eql(u8, exposure.owner_zig_name, expected_owner_zig)) {
            return fail(
                "class {s} virtual exposure {s}: Meta spelling `{s}`, expected `{s}`",
                .{ class.name, owner_virtual.name, exposure.owner_zig_name, expected_owner_zig },
            );
        }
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

pub fn verifyExposures(
    plan: *const plan_model.Plan,
    api: *const model.Api,
    class: plan_model.Class,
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
        if (comptime surface.need_signal_payload) {
            try verifySignalPayload(class, exposure, owner_member);
        } else if (comptime surface.need_info) {
            try verifyVirtualPayload(resolver, info.?, class, exposure, owner_member, ancestor_name, surface.need_virtual_owner_name);
        }
        const expected_has_docs = shared_verify.hasText(owner_member.description);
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

const std = @import("std");

const model = @import("../Api.zig");
const plan_model = @import("../plan.zig");
const type_resolver = @import("../types/resolver.zig");
const shared_verify = @import("plan.zig");

const fail = shared_verify.fail;
