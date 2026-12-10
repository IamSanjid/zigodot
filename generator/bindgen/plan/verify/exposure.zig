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
        try shared_verify.verifyScalarTypeUse(pool, argument.type_use);
        try verifyArgumentDefault(class.name, decl.name, argument);
    }
    try shared_verify.verifyScalarTypeUse(pool, virtual.returns.*);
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
            if (virtual.owner_has_docs != plan_model.hasText(declared.description)) {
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

const model = @import("../../../model/Api.zig");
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
const verifyArgumentDefault = helpers.verifyArgumentDefault;
