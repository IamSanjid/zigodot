pub const GlobalEnumNamePolicy = enum { generated, absent };

pub fn verifyGlobals(globals: plan_model.Globals, schema: model.Schema, enum_name_policy: GlobalEnumNamePolicy) !void {
    for (globals.constants, schema.global_constants) |planned, declared| {
        if (!std.mem.eql(u8, planned.name, declared.name)) {
            return fail(
                "global constant `{s}` planned out of schema order (`{s}`)",
                .{ planned.name, declared.name },
            );
        }
        if (planned.value != declared.value) {
            return fail(
                "global constant {s}: planned value {d}, declaration has {d}",
                .{ declared.name, planned.value, declared.value },
            );
        }
    }
    for (globals.enums, schema.global_enums) |planned, declared| {
        if (!std.mem.eql(u8, planned.name, declared.name)) {
            return fail(
                "global enum `{s}` planned out of schema order (`{s}`)",
                .{ planned.name, declared.name },
            );
        }
        switch (enum_name_policy) {
            .generated => if (planned.zig_name.len == 0) {
                return fail("global enum {s}: planned generated name is empty", .{planned.name});
            },
            .absent => if (planned.zig_name.len != 0) {
                return fail(
                    "global enum {s}: planned generated name `{s}`, codegen plans carry none",
                    .{ planned.name, planned.zig_name },
                );
            },
        }
    }
}

pub fn verifyBuiltinShell(builtin: plan_model.Builtin, declared: *const model.BuiltinClass) !void {
    if (!optionalStringsEqual(builtin.docs.brief, declared.brief_description)) {
        return fail("builtin {s}: planned brief description differs from the declaration", .{builtin.name});
    }
    if (!optionalStringsEqual(builtin.docs.description, declared.description)) {
        return fail("builtin {s}: planned description differs from the declaration", .{builtin.name});
    }
    if (builtin.has_destructor != declared.has_destructor) {
        return fail("builtin {s}: planned has_destructor disagrees with the declaration", .{builtin.name});
    }
    try shared_verify.expectCount("builtin methods", builtin.methods.len, declared.methods.len);
    for (builtin.methods, declared.methods) |planned, decl| {
        if (!std.mem.eql(u8, planned.name, decl.name)) {
            return fail("builtin {s}: method `{s}` planned under `{s}`", .{ builtin.name, planned.name, decl.name });
        }
        if (!optionalStringsEqual(planned.description, decl.description)) {
            return fail("builtin {s} method {s}: planned description differs from the declaration", .{ builtin.name, decl.name });
        }
        if (planned.is_vararg != decl.is_vararg or planned.is_const != decl.is_const or
            planned.is_static != decl.is_static)
        {
            return fail("builtin {s} method {s}: planned flags disagree with the declaration", .{ builtin.name, decl.name });
        }
        if (planned.hash != decl.hash or !std.mem.eql(u32, planned.hash_compatibility, decl.hash_compatibility)) {
            return fail("builtin {s} method {s}: planned hashes disagree with the declaration", .{ builtin.name, decl.name });
        }
        try shared_verify.expectCount("builtin method arguments", planned.arguments.len, decl.arguments.len);
        for (planned.arguments, decl.arguments) |argument, declared_argument| {
            try verifyBuiltinArgument(argument, declared_argument, builtin.name, decl.name);
        }
    }
    try shared_verify.expectCount("builtin constructors", builtin.constructors.len, declared.constructors.len);
    for (builtin.constructors, declared.constructors) |planned, decl| {
        if (planned.index != decl.index) {
            return fail("builtin {s}: constructor {d} planned for index {d}", .{ builtin.name, decl.index, planned.index });
        }
        if (!optionalStringsEqual(planned.description, decl.description)) {
            return fail("builtin {s} constructor {d}: planned description differs from the declaration", .{ builtin.name, decl.index });
        }
        try shared_verify.expectCount("builtin constructor arguments", planned.arguments.len, decl.arguments.len);
        for (planned.arguments, decl.arguments) |argument, declared_argument| {
            try verifyBuiltinArgument(argument, declared_argument, builtin.name, "constructor");
        }
    }
    try shared_verify.expectCount("builtin operators", builtin.operators.len, declared.operators.len);
    for (builtin.operators, declared.operators) |planned, decl| {
        if (!std.mem.eql(u8, planned.name, decl.name)) {
            return fail("builtin {s}: operator `{s}` planned under `{s}`", .{ builtin.name, planned.name, decl.name });
        }
        if (!optionalStringsEqual(planned.description, decl.description)) {
            return fail("builtin {s} operator {s}: planned description differs from the declaration", .{ builtin.name, decl.name });
        }
        if (!optionalStringsEqual(planned.right_type, decl.right_type)) {
            return fail("builtin {s} operator {s}: planned right type differs from the declaration", .{ builtin.name, decl.name });
        }
    }
    try shared_verify.expectCount("builtin enums", builtin.enums.len, declared.enums.len);
    for (builtin.enums, declared.enums) |planned, decl| {
        if (!std.mem.eql(u8, planned.name, decl.name)) {
            return fail("builtin {s}: enum `{s}` planned under `{s}`", .{ builtin.name, planned.name, decl.name });
        }
    }
}

pub fn verifyBuiltinArgument(
    planned: plan_model.Argument,
    declared: model.Argument,
    owner: []const u8,
    member: []const u8,
) !void {
    if (!std.mem.eql(u8, planned.name, declared.name)) {
        return fail("{s} {s}: argument `{s}` planned under `{s}`", .{ owner, member, planned.name, declared.name });
    }
    if (!std.mem.eql(u8, planned.type, declared.type)) {
        return fail("{s} {s} argument {s}: planned type `{s}`, declaration has `{s}`", .{
            owner, member, declared.name, planned.type, declared.type,
        });
    }
    if ((planned.default == null) != (declared.default_value == null)) {
        return fail("{s} {s} argument {s}: planned default disagrees with the declaration", .{
            owner, member, declared.name,
        });
    }
    if (planned.default) |default| {
        if (!std.mem.eql(u8, default.value, declared.default_value.?)) {
            return fail("{s} {s} argument {s}: planned default `{s}`, declaration has `{s}`", .{
                owner, member, declared.name, default.value, declared.default_value.?,
            });
        }
    }
}

pub fn verifySingleton(
    resolver: *const type_resolver.TypeResolver,
    singleton: plan_model.Singleton,
    declared: model.Singleton,
) !void {
    if (!std.mem.eql(u8, singleton.name, declared.name)) {
        return fail(
            "singleton `{s}` planned out of schema order (`{s}`)",
            .{ singleton.name, declared.name },
        );
    }
    const info = resolver.classInfo(declared.type) orelse return fail(
        "planned singleton {s} names unknown class type {s}",
        .{ singleton.name, declared.type },
    );
    var buf: [256]u8 = undefined;
    var fixed: Io.Writer = .fixed(&buf);
    try class_path.writeQualifiedName(&fixed, info.class);
    if (!std.mem.eql(u8, singleton.class_path, fixed.buffered())) {
        return fail(
            "singleton {s}: planned class path `{s}`, expected `{s}`",
            .{ singleton.name, singleton.class_path, fixed.buffered() },
        );
    }
}

pub fn verifyUtilityFunction(
    types: *const TypePool,
    function: plan_model.UtilityFunction,
    declared: model.UtilityFunction,
) !void {
    if (!std.mem.eql(u8, function.name, declared.name)) {
        return fail(
            "utility function `{s}` planned out of schema order (`{s}`)",
            .{ function.name, declared.name },
        );
    }
    if (!std.mem.eql(u8, function.category, declared.category)) {
        return fail(
            "utility function `{s}`: planned category `{s}`, schema declares `{s}`",
            .{ function.name, function.category, declared.category },
        );
    }
    var file_buffer: [256]u8 = undefined;
    var fixed: Io.Writer = .fixed(&file_buffer);
    names.writeSnake(&fixed, declared.category) catch {
        return fail("utility function `{s}`: category file name exceeds the verifier buffer", .{function.name});
    };
    if (!std.mem.eql(u8, function.category_file, fixed.buffered())) {
        return fail(
            "utility function `{s}`: planned category file `{s}`, schema spells `{s}`",
            .{ function.name, function.category_file, fixed.buffered() },
        );
    }
    try shared_verify.expectCount("utility arguments", function.arguments.len, declared.arguments.len);
    for (function.arguments) |argument| {
        try shared_verify.verifyScalarTypeUse(types, argument.type_use);
    }
    try shared_verify.verifyScalarTypeUse(types, function.returns);
}

const std = @import("std");
const Io = std.Io;

const class_path = @import("../class_path.zig");
const model = @import("../Api.zig");
const names = @import("../names.zig");
const plan_model = @import("../plan.zig");
const type_resolver = @import("../types/resolver.zig");
const TypePool = @import("../types/pool.zig").TypePool;
const shared_verify = @import("plan.zig");

const fail = shared_verify.fail;
const optionalStringsEqual = shared_verify.optionalStringsEqual;
