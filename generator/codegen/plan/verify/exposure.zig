pub fn verifyClassVirtual(
    pool: *const TypePool,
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
    const expected_owner: ?[]const u8 = switch (virtual.origin) {
        .own => null,
        .inherited => blk: {
            const base_info = resolver.baseInfo(info) orelse return fail(
                "class {s} virtual {s}: no direct base to alias",
                .{ class.name, decl.name },
            );
            break :blk base_info.virtualName(decl.name);
        },
    };
    if (!optionalStringsEqual(virtual.owner_zig_name, expected_owner)) {
        return fail(
            "class {s} virtual {s}: owner name {?s}, base spells {?s}",
            .{ class.name, decl.name, virtual.owner_zig_name, expected_owner },
        );
    }
    if (!std.mem.eql(u8, virtual.return_raw, "void")) {
        return fail(
            "class {s} virtual {s}: planned return raw `{s}`, expected `void`",
            .{ class.name, decl.name, virtual.return_raw },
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
            if (virtual.owner_has_docs != plan_model.hasText(decl.description)) {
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
        try shared_verify.verifyScalarTypeUse(pool, argument.type_use);
    }
    try shared_verify.verifyScalarTypeUse(pool, virtual.returns.*);
}

const findDeclaredVirtual = shared_exposure.findDeclaredVirtual;

const std = @import("std");

const plan_model = @import("../../../model/plan.zig");
const shared_verify = @import("../../../model/verify/plan.zig");
const shared_exposure = @import("../../../model/verify/exposure.zig");
const type_resolver = @import("../../../model/types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const TypePool = @import("../../../model/types/pool.zig").TypePool;

const plan_mod = @import("../../plan.zig");
const Class = plan_mod.Class;
const ClassVirtual = plan_mod.ClassVirtual;

const helpers = @import("facts.zig");
const fail = helpers.fail;
const optionalStringsEqual = helpers.optionalStringsEqual;
