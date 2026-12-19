pub const Surface = struct {
    own_field: []const u8,

    exposures_field: []const u8,

    kind: []const u8,

    grouped_noun: []const u8,

    own_plural: []const u8,

    own_singular: []const u8,

    need_signal_payload: bool = false,
};

pub const SharedSpan = struct {
    ptr: usize,
    len: usize,

    pub fn fromSlice(comptime Elem: type, slice: []const Elem) SharedSpan {
        return .{ .ptr = @intFromPtr(slice.ptr), .len = slice.len };
    }
};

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

pub fn verifySharedClassArguments(planned: *const plan.Plan) !void {
    for (planned.classes) |class| {
        for (class.method_exposures) |exposure| {
            if (exposure.owner_class_index >= planned.classes.len or
                exposure.member_index >= planned.classes[exposure.owner_class_index].methods.len)
            {
                return fail(
                    "class {s} method exposure: owner entry is out of bounds",
                    .{class.name},
                );
            }
            const owned = planned.classes[exposure.owner_class_index].methods[exposure.member_index];
            const view = model_plan_build.exposedMethod(planned.classes, exposure);
            try expectSharedArguments(
                "method",
                class.name,
                owned.name,
                SharedSpan.fromSlice(plan.ClassArgument, view.arguments),
                SharedSpan.fromSlice(plan.ClassArgument, owned.arguments),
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
            if (exposure.owner_class_index >= planned.classes.len or
                exposure.member_index >= planned.classes[exposure.owner_class_index].virtuals.len)
            {
                return fail("class {s} virtual exposure: owner entry is out of bounds", .{class.name});
            }
            const owned = planned.classes[exposure.owner_class_index].virtuals[exposure.member_index];
            const view = model_plan_build.exposedVirtual(planned.classes, exposure);
            try expectSharedArguments(
                "virtual",
                class.name,
                owned.name,
                SharedSpan.fromSlice(plan.ClassArgument, view.arguments),
                SharedSpan.fromSlice(plan.ClassArgument, owned.arguments),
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
            if (exposure.owner_class_index >= planned.classes.len or
                exposure.member_index >= planned.classes[exposure.owner_class_index].signals.len)
            {
                return fail("class {s} signal exposure: owner entry is out of bounds", .{class.name});
            }
            const owned = planned.classes[exposure.owner_class_index].signals[exposure.member_index];
            const view = model_plan_build.exposedSignal(planned.classes, exposure);
            try expectSharedArguments(
                "signal",
                class.name,
                owned.name,
                SharedSpan.fromSlice(plan.ClassSignalArgument, view.arguments),
                SharedSpan.fromSlice(plan.ClassSignalArgument, owned.arguments),
            );
        }
    }
}

pub fn verifyClassConstantExposures(planned: *const plan.Plan, class: plan.Class) !void {
    return verifyExposures(planned, class, .{
        .own_field = "constants",
        .exposures_field = "constant_exposures",
        .kind = "constant",
        .grouped_noun = "exposures",
        .own_plural = "own constants",
        .own_singular = "an own constant",
    });
}

pub fn verifyClassPropertyExposures(planned: *const plan.Plan, class: plan.Class) !void {
    return verifyExposures(planned, class, .{
        .own_field = "properties",
        .exposures_field = "property_exposures",
        .kind = "property",
        .grouped_noun = "exposures",
        .own_plural = "own properties",
        .own_singular = "an own property",
    });
}

pub fn verifyClassSignalExposures(
    planned: *const plan.Plan,
    class: plan.Class,
    comptime need_signal_payload: bool,
) !void {
    return verifyExposures(planned, class, .{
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
    class: plan.Class,
    exposure: plan.ClassSignalExposure,
    owner_signal: plan.ClassSignal,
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

pub fn verifyClassVirtualExposures(planned: *const plan.Plan, class: plan.Class) !void {
    return verifyExposures(planned, class, .{
        .own_field = "virtuals",
        .exposures_field = "virtual_exposures",
        .kind = "virtual",
        .grouped_noun = "hooks",
        .own_plural = "own virtuals",
        .own_singular = "an own virtual",
    });
}

pub fn verifyExposures(
    planned: *const plan.Plan,
    class: plan.Class,
    comptime surface: Surface,
) !void {
    var previous_ancestor: usize = 0;
    var saw_inherited = false;
    for (@field(class, surface.exposures_field), 0..) |exposure, exposure_position| {
        if (exposure.ancestor_index >= class.ancestors.len) {
            common_verify.report(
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
        if (exposure.owner_class_index >= planned.classes.len) {
            return fail(
                "class {s} {s} exposure: owner class index {d} is out of bounds",
                .{ class.name, surface.kind, exposure.owner_class_index },
            );
        }
        const ancestor_name = class.ancestors[exposure.ancestor_index];
        const owner_class = planned.classes[exposure.owner_class_index];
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
        }
        const expected_has_docs = plan.hasText(owner_member.description);
        if (exposure.owner_has_docs != expected_has_docs) {
            return fail(
                "class {s} {s} exposure {s}: owner_has_docs is {}, declaring entry says {}",
                .{ class.name, surface.kind, owner_member.name, exposure.owner_has_docs, expected_has_docs },
            );
        }
        for (@field(class, surface.own_field)) |member| {
            if (std.mem.eql(u8, member.name, owner_member.name)) {
                return fail(
                    "class {s} {s} exposure {s}: shadowed name is still exposed",
                    .{ class.name, surface.kind, owner_member.name },
                );
            }
        }
        for (@field(class, surface.exposures_field)[0..exposure_position]) |previous| {
            const previous_owner = planned.classes[previous.owner_class_index];
            const previous_member = @field(previous_owner, surface.own_field)[previous.member_index];
            if (std.mem.eql(u8, previous_member.name, owner_member.name)) {
                return fail(
                    "class {s} {s} exposure {s}: shadowed name is still exposed",
                    .{ class.name, surface.kind, owner_member.name },
                );
            }
        }
    }
}

const std = @import("std");

const plan = @import("../plan.zig");
const model_plan_build = @import("../plan_build.zig");
const common_verify = @import("common.zig");

const fail = common_verify.fail;
