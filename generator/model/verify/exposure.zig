pub const Surface = struct {
    own_field: []const u8,

    exposures_field: []const u8,

    kind: []const u8,

    grouped_noun: []const u8,

    own_plural: []const u8,

    own_singular: []const u8,

    need_info: bool = false,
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
    borrowed_len: usize,
    borrowed_ptr: usize,
    owned_len: usize,
    owned_ptr: usize,
) !void {
    if (borrowed_len != owned_len) {
        return fail(
            "class {s} {s} {s}: inherited argument count {d}, declaring entry has {d}",
            .{ class_name, kind, member_name, borrowed_len, owned_len },
        );
    }
    if (borrowed_len != 0 and borrowed_ptr != owned_ptr) {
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

const std = @import("std");

const model = @import("../Api.zig");
const type_resolver = @import("../types/resolver.zig");
const shared_verify = @import("plan.zig");

const fail = shared_verify.fail;
