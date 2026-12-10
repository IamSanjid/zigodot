pub fn verifyClass(
    pool: *const TypePool,
    api: *const Api,
    plan: *const Plan,
    class: Class,
    io: Io,
    options: Options,
    templates: *const template_mod.Set,
) !void {
    const resolver = &api.resolver;
    const info = resolver.classInfo(class.name) orelse return fail(
        "class {s}: planned name is not a resolver class",
        .{class.name},
    );
    const declared = info.class;

    if (!std.mem.eql(u8, class.name, declared.name)) {
        return fail("class `{s}` planned under resolver entry `{s}`", .{ class.name, declared.name });
    }
    if (!optionalStringsEqual(class.api_type, declared.api_type)) {
        return fail("class {s}: planned api_type differs from the resolver entry", .{class.name});
    }
    if (class.is_singleton != api.schema.hasSingleton(class.name)) {
        return fail("class {s}: planned is_singleton disagrees with the schema", .{class.name});
    }
    if (class.is_instantiable != declared.is_instantiable) {
        return fail("class {s}: planned is_instantiable disagrees with the schema", .{class.name});
    }
    if (class.is_refcounted != declared.is_refcounted) {
        return fail("class {s}: planned is_refcounted disagrees with the resolver entry", .{class.name});
    }
    if (class.ancestor_custom_paths.len != 0) {
        return fail(
            "class {s}: planned ancestor custom paths are present, codegen plans carry none",
            .{class.name},
        );
    }
    if (class.api_method_names.len != 0) {
        return fail(
            "class {s}: planned API method names are present, codegen plans carry none",
            .{class.name},
        );
    }
    if (class.reserved_method_names.len != 0) {
        return fail(
            "class {s}: planned reserved method names are present, codegen plans carry none",
            .{class.name},
        );
    }
    try verifyClassMetadata(class, info);

    var expected_ancestors: usize = 0;
    var base = resolver.baseInfo(info);
    while (base) |ancestor| {
        if (expected_ancestors >= class.ancestors.len) {
            return fail("class {s}: inheritance chain is longer than the planned ancestors", .{class.name});
        }
        const ancestor_name = class.ancestors[expected_ancestors];
        if (!std.mem.eql(u8, ancestor_name, ancestor.class.name)) {
            return fail(
                "class {s}: ancestor {d} is `{s}`, resolver chain has `{s}`",
                .{ class.name, expected_ancestors, ancestor_name, ancestor.class.name },
            );
        }
        if (resolver.classInfo(ancestor_name) == null) {
            return fail("class {s}: planned ancestor `{s}` is not a resolver class", .{ class.name, ancestor_name });
        }
        expected_ancestors += 1;
        base = resolver.baseInfo(ancestor);
    }
    try shared_verify.expectCount("class ancestors", class.ancestors.len, expected_ancestors);
    const expected_inherits: ?[]const u8 = if (class.ancestors.len == 0) null else class.ancestors[0];
    if (!optionalStringsEqual(class.inherits, expected_inherits)) {
        return fail("class {s}: planned inherits disagrees with the ancestor chain", .{class.name});
    }
    const expected_inherits_zig: ?[]const u8 = if (class.inherits) |inherited| resolver.zigClassName(inherited) else null;
    if (!optionalStringsEqual(class.inherits_zig, expected_inherits_zig)) {
        return fail(
            "class {s}: planned inherits_zig {?s}, resolver spells {?s}",
            .{ class.name, class.inherits_zig, expected_inherits_zig },
        );
    }

    try verifyClassConstantExposures(plan, api, class);
    try verifyClassPropertyExposures(plan, api, class);
    try verifyClassConstants(plan, resolver, info, class, false);
    try verifyClassEnums(resolver, info, class);
    try verifyClassProperties(plan, pool, resolver, info, class, false);
    try verifyClassSignalExposures(plan, api, class, false);
    try verifyClassVirtualExposures(plan, api, class, true);

    for (class.signals) |signal| {
        if (signal.origin != .own) {
            return fail(
                "class {s} signal {s}: inherited descriptor is materialized in the own signals slice",
                .{ class.name, signal.name },
            );
        }
        if (signal.name.len == 0) return fail("class {s}: signal with an empty generated name", .{class.name});
        if (signal.class_name.len != 0) {
            return fail(
                "class {s} signal {s}: planned class name `{s}`, codegen plans carry none",
                .{ class.name, signal.name, signal.class_name },
            );
        }
        if (signal.is_object) {
            return fail(
                "class {s} signal {s}: is_object is set, codegen plans carry none",
                .{ class.name, signal.name },
            );
        }
        for (signal.arguments) |argument| {
            try shared_verify.verifyScalarTypeUse(pool, argument.type_use);
            if (argument.member_name.len != 0) {
                return fail(
                    "class {s} signal {s} argument {s}: planned member name `{s}`, codegen plans carry none",
                    .{ class.name, signal.name, argument.name, argument.member_name },
                );
            }
            const expected_borrowed = pool.resolved(argument.type_use.type_id).ref.isClassPtr();
            if (argument.borrowed_object != expected_borrowed) {
                return fail(
                    "class {s} signal {s} argument {s}: borrowed_object is {}, resolved reference says {}",
                    .{ class.name, signal.name, argument.name, argument.borrowed_object, expected_borrowed },
                );
            }
        }
    }

    for (class.virtuals) |virtual| {
        if (virtual.origin != .own) {
            return fail(
                "class {s} virtual {s}: inherited hook is materialized in the own virtuals slice",
                .{ class.name, virtual.name },
            );
        }
        try verifyClassVirtual(pool, resolver, info, class, virtual);
    }

    for (class.methods) |method| {
        if (method.origin != .own) {
            return fail(
                "class {s} method {s}: inherited wrapper is materialized in the own methods slice",
                .{ class.name, method.name },
            );
        }
        if (method.has_options) {
            return fail(
                "class {s} method {s}: has_options is set, codegen plans carry none",
                .{ class.name, method.name },
            );
        }
        if (method.hash_compatibility.len != 0) {
            return fail(
                "class {s} method {s}: planned hash compatibility entries are present, codegen plans carry none",
                .{ class.name, method.name },
            );
        }
        for (method.arguments) |argument| {
            try shared_verify.verifyScalarTypeUse(pool, argument.type_use);
        }
        try shared_verify.verifyScalarTypeUse(pool, method.returns.type_use);
        try verifyClassReturn(pool, resolver, class.name, method);
        try verifyClassOptions(resolver.arena, pool, class.name, method);
    }
    try verifyClassMethodExposures(plan, api, class, .{});
    try shared_class.verifyClassShellNames(resolver, info, class);
    try verifyClassImports(pool, resolver, plan.classes, class, io, options, templates);
}

fn verifyClassMetadata(class: Class, info: *const type_resolver.Info) !void {
    try shared_class.verifyClassDocumentationAndPaths(class, info);

    const declared = info.class;
    var binding_buffer: [256]u8 = undefined;
    var binding_fixed: Io.Writer = .fixed(&binding_buffer);
    class_path.writeBindingName(&binding_fixed, declared) catch {
        return fail("class {s}: resolver binding path exceeds the verifier buffer", .{class.name});
    };
    const expected_binding_path = binding_fixed.buffered();
    if (!std.mem.eql(u8, class.binding_path, expected_binding_path)) {
        return fail(
            "class {s}: planned binding path `{s}`, resolver path `{s}`",
            .{ class.name, class.binding_path, expected_binding_path },
        );
    }
}

fn verifyClassEnums(
    resolver: *const TypeResolver,
    info: *const type_resolver.Info,
    class: Class,
) !void {
    var seen: std.ArrayList([]const u8) = .empty;
    var planned_index: usize = 0;
    var current: ?*const type_resolver.Info = info;
    while (current) |class_info| {
        for (class_info.class.enums) |decl| {
            if (containsName(seen.items, decl.name)) continue;
            try seen.append(resolver.arena, decl.name);
            if (planned_index >= class.enums.len) {
                return fail("class {s}: planned enums miss `{s}`", .{ class.name, decl.name });
            }
            const planned = class.enums[planned_index];
            if (!std.mem.eql(u8, planned.name, decl.name)) {
                return fail(
                    "class {s}: planned enum `{s}`, inheritance order has `{s}`",
                    .{ class.name, planned.name, decl.name },
                );
            }
            if (planned.zig_name.len != 0) {
                return fail(
                    "class {s} enum {s}: planned generated name `{s}`, codegen plans carry none",
                    .{ class.name, planned.name, planned.zig_name },
                );
            }
            if (planned.is_bitfield) {
                return fail(
                    "class {s} enum {s}: planned bitfield flag is set, codegen plans carry none",
                    .{ class.name, planned.name },
                );
            }
            if (planned.values.len != 0) {
                return fail(
                    "class {s} enum {s}: planned values are present, codegen plans carry none",
                    .{ class.name, planned.name },
                );
            }
            var path_buffer: [256]u8 = undefined;
            var path_fixed: Io.Writer = .fixed(&path_buffer);
            class_path.writeBindingName(&path_fixed, class_info.class) catch {
                return fail("class {s}: enum {s}: class binding path is too long", .{ class.name, decl.name });
            };
            const expected_path = path_fixed.buffered();
            if (!std.mem.eql(u8, planned.binding_path, expected_path)) {
                return fail(
                    "class {s} enum {s}: planned binding path `{s}`, declaring class spells `{s}`",
                    .{ class.name, decl.name, planned.binding_path, expected_path },
                );
            }
            planned_index += 1;
        }
        current = resolver.baseInfo(class_info);
    }
    try shared_verify.expectCount("class enums", class.enums.len, planned_index);
}

fn verifyClassReturn(
    pool: *const TypePool,
    resolver: *const TypeResolver,
    class_name: []const u8,
    method: ClassMethod,
) !void {
    const resolved = pool.resolved(method.returns.type_use.type_id);
    var expected_refcounted = false;
    var expected_ref_class: ?[]const u8 = null;
    switch (resolved.ref) {
        .class_ptr => |class_ref| if (resolver.isRefCountedClass(class_ref.name)) {
            expected_refcounted = true;
            expected_ref_class = resolver.zigClassName(class_ref.name);
        },
        else => {},
    }
    if (method.returns.is_refcounted_class != expected_refcounted) {
        return fail(
            "class {s} method {s}: is_refcounted_class is {}, resolved return requires {}",
            .{ class_name, method.name, method.returns.is_refcounted_class, expected_refcounted },
        );
    }
    if (!optionalStringsEqual(method.returns.ref_class, expected_ref_class)) {
        return fail(
            "class {s} method {s}: ref_class {any}, resolved return requires {any}",
            .{ class_name, method.name, method.returns.ref_class, expected_ref_class },
        );
    }
}

fn verifyClassImports(
    pool: *const TypePool,
    resolver: *const TypeResolver,
    classes: []const Class,
    class: Class,
    io: Io,
    options: Options,
    templates: *const template_mod.Set,
) !void {
    var seen: std.ArrayList([]const u8) = .empty;
    for (class.imports.entries) |entry| {
        if (entry.name.len == 0) return fail("class {s}: planned import with an empty class name", .{class.name});
        if (containsName(seen.items, entry.name)) {
            return fail("class {s}: duplicate planned import `{s}`", .{ class.name, entry.name });
        }
        try seen.append(resolver.arena, entry.name);
    }

    const sections = (try custom_code.read(resolver.arena, io, options.custom_root, class.custom_path, options.custom_cache)) orelse custom_code.Sections{};
    const active_templates = try templates.*.filtered(
        resolver.arena,
        .class,
        class.name,
        class.template_ancestry,
    );
    var builder: ClassImportBuilder = .{ .arena = resolver.arena, .pool = pool };
    try accountClassImports(&builder, classes, class, .{
        .sections = sections,
        .templates = &active_templates,
        .strip_deprecation = options.api.strip_deprecation,
    });
    const expected = try builder.finish(resolver, class.api_type, class.name);
    if (class.imports.native != expected.native) {
        return fail(
            "class {s}: planned native import is {}, planned members require {}",
            .{ class.name, class.imports.native, expected.native },
        );
    }
    if (class.imports.enums != expected.enums) {
        return fail(
            "class {s}: planned enums import is {}, planned members require {}",
            .{ class.name, class.imports.enums, expected.enums },
        );
    }
    if (class.imports.signal != expected.signal) {
        return fail(
            "class {s}: planned signal import is {}, planned members require {}",
            .{ class.name, class.imports.signal, expected.signal },
        );
    }
    if (class.imports.construct != expected.construct) {
        return fail(
            "class {s}: planned construct import is {}, planned members require {}",
            .{ class.name, class.imports.construct, expected.construct },
        );
    }
    if (class.imports.ownership != expected.ownership) {
        return fail(
            "class {s}: planned ownership import is {}, planned members require {}",
            .{ class.name, class.imports.ownership, expected.ownership },
        );
    }
    if (class.imports.variant_args != expected.variant_args) {
        return fail(
            "class {s}: planned variant_args import is {}, planned members require {}",
            .{ class.name, class.imports.variant_args, expected.variant_args },
        );
    }
    if (class.imports.entries.len != expected.entries.len) {
        return fail(
            "class {s}: {d} planned imports, planned members require {d}",
            .{ class.name, class.imports.entries.len, expected.entries.len },
        );
    }
    for (expected.entries, class.imports.entries) |expected_entry, entry| {
        if (!std.mem.eql(u8, expected_entry.name, entry.name) or
            !std.mem.eql(u8, expected_entry.path, entry.path) or
            !std.mem.eql(u8, expected_entry.zig_name, entry.zig_name))
        {
            return fail(
                "class {s}: planned import `{s}` does not match the accounted import `{s}`",
                .{ class.name, entry.name, expected_entry.name },
            );
        }
    }
}

fn verifyClassOptions(arena: Allocator, pool: *const TypePool, class_name: []const u8, method: ClassMethod) !void {
    const expected_has_options = !method.is_virtual and !method.is_vararg and
        plan_mod.classArgumentsHaveDefault(method.arguments);
    if ((method.options != null) != expected_has_options) {
        return fail(
            "class {s} method {s}: planned options {} but the shared policy says {}",
            .{ class_name, method.name, method.options != null, expected_has_options },
        );
    }
    const expected_options_name: ?[]const u8 = if (expected_has_options)
        try names.methodOptionsName(arena, method.name)
    else
        null;
    if (!optionalStringsEqual(method.options_name, expected_options_name)) {
        return fail(
            "class {s} method {s}: planned options_name {?s}, schema name spells {?s}",
            .{ class_name, method.name, method.options_name, expected_options_name },
        );
    }
    const options = method.options orelse return;

    if (method.origin == .inherited) {
        try shared_verify.expectCount("class inherited options fields", options.fields.len, 0);
        return;
    }

    var expected_fields: usize = 0;
    for (method.arguments) |argument| {
        if (argument.default_value != null) expected_fields += 1;
    }
    try shared_verify.expectCount("class options fields", options.fields.len, expected_fields);

    var field_index: usize = 0;
    for (method.arguments) |argument| {
        const default_value = argument.default_value orelse continue;
        const field = options.fields[field_index];
        field_index += 1;
        if (!std.mem.eql(u8, field.name, argument.name)) {
            return fail(
                "class {s} method {s}: options field `{s}` does not match argument `{s}`",
                .{ class_name, method.name, field.name, argument.name },
            );
        }
        try shared_verify.verifyScalarTypeUse(pool, field.type_use);
        try shared_verify.verifyDefaultFacts(
            argument.type,
            field.parsed,
            default_value,
            field.inline_default,
            "class {s} method {s} field {s}",
            .{ class_name, method.name, argument.name },
            "declaration",
        );
        if ((field.inline_zig != null) != field.inline_default) {
            return fail(
                "class {s} method {s} field {s}: inline_zig presence disagrees with inline_default",
                .{ class_name, method.name, argument.name },
            );
        }
        if (field.inline_zig) |literal| {
            if (literal.len == 0) {
                return fail(
                    "class {s} method {s} field {s}: empty inline default literal",
                    .{ class_name, method.name, argument.name },
                );
            }
        }
    }
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const model = @import("../../../model/Api.zig");
const Api = model.Api;
const names = @import("../../../model/names.zig");
const shared_verify = @import("../../../model/verify/plan.zig");
const shared_class = @import("../../../model/verify/class.zig");
const verifyClassConstants = shared_class.verifyClassConstants;
const verifyClassProperties = shared_class.verifyClassProperties;
const verifyClassMethodExposures = shared_class.verifyClassMethodExposures;
const class_path = @import("../../../model/class_path.zig");
const type_resolver = @import("../../../model/types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const TypePool = @import("../../../model/types/pool.zig").TypePool;
const Options = @import("../../Options.zig");

const plan_mod = @import("../../plan.zig");
const Plan = plan_mod.Plan;
const Class = plan_mod.Class;
const ClassMethod = plan_mod.ClassMethod;

const helpers = @import("facts.zig");
const fail = helpers.fail;
const optionalStringsEqual = helpers.optionalStringsEqual;

const shared_build = @import("../imports.zig");
const custom_code = @import("../../custom.zig");
const template_mod = @import("../../templates.zig");
const ClassImportBuilder = shared_build.ClassImportBuilder;
const accountClassImports = shared_build.accountClassImports;
const containsName = shared_build.containsName;

const shared_exposure = @import("../../../model/verify/exposure.zig");
const verifyClassConstantExposures = shared_exposure.verifyClassConstantExposures;
const verifyClassPropertyExposures = shared_exposure.verifyClassPropertyExposures;
const verifyClassSignalExposures = shared_exposure.verifyClassSignalExposures;
const verifyClassVirtualExposures = shared_exposure.verifyClassVirtualExposures;

const plan_exposure = @import("exposure.zig");
const verifyClassVirtual = plan_exposure.verifyClassVirtual;
