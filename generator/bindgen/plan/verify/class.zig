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
    if (!optionalStringsEqual(class.inherits, declared.inherits)) {
        return fail("class {s}: planned inherits differs from the resolver entry", .{class.name});
    }
    const expected_inherits_zig: ?[]const u8 = if (class.inherits) |inherited| resolver.zigClassName(inherited) else null;
    if (!optionalStringsEqual(class.inherits_zig, expected_inherits_zig)) {
        return fail(
            "class {s}: planned inherits_zig {?s}, resolver spells {?s}",
            .{ class.name, class.inherits_zig, expected_inherits_zig },
        );
    }
    if (class.is_singleton != api.schema.hasSingleton(class.name)) {
        return fail("class {s}: planned is_singleton disagrees with the schema", .{class.name});
    }
    if (class.is_instantiable != declared.is_instantiable) {
        return fail("class {s}: planned is_instantiable disagrees with the schema", .{class.name});
    }
    if (class.binding_path.len != 0) {
        return fail(
            "class {s}: planned binding path `{s}`, bindgen plans carry none",
            .{ class.name, class.binding_path },
        );
    }
    try verifyClassMetadata(class, info, resolver);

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

    try verifyClassConstantExposures(plan, api, class);
    try verifyClassPropertyExposures(plan, api, class);
    try verifyClassConstants(plan, resolver, info, class, true);
    try verifyClassEnums(info, class);
    try verifyClassProperties(plan, pool, resolver, info, class, true);
    try verifyClassSignalExposures(plan, api, class, true);
    try verifyClassVirtualExposures(plan, api, class, false);

    for (class.signals) |signal| {
        if (signal.origin != .own) {
            return fail(
                "class {s} signal {s}: inherited descriptor is materialized in the own signals slice",
                .{ class.name, signal.name },
            );
        }
        if (!std.mem.eql(u8, signal.class_name, class.name)) {
            return fail(
                "class {s} signal {s}: descriptor targets class {s}",
                .{ class.name, signal.name, signal.class_name },
            );
        }
        if (signal.zig_name.len == 0) return fail("class {s}: signal with an empty generated name", .{class.name});
        const expected_is_object = std.mem.eql(u8, class.name, "Object");
        if (signal.is_object != expected_is_object) {
            return fail("class {s} signal {s}: is_object is wrong", .{ class.name, signal.name });
        }
        for (signal.arguments) |argument| {
            try shared_verify.verifyScalarTypeUse(pool, argument.type_use);
            if (argument.borrowed_object) {
                return fail(
                    "class {s} signal {s} argument {s}: borrowed_object is set, bindgen plans carry none",
                    .{ class.name, signal.name, argument.name },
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
        if (method.options != null) {
            return fail(
                "class {s} method {s}: planned options are present, bindgen plans carry none",
                .{ class.name, method.name },
            );
        }
        const expected_has_options = !method.is_virtual and !method.is_vararg and
            plan_mod.classArgumentsHaveDefault(method.arguments);
        if (method.has_options != expected_has_options) {
            return fail(
                "class {s} method {s}: has_options is {}, option fields require {}",
                .{ class.name, method.name, method.has_options, expected_has_options },
            );
        }
        const expected_options_name: ?[]const u8 = if (expected_has_options)
            try names.methodOptionsName(resolver.arena, method.name)
        else
            null;
        if (!optionalStringsEqual(method.options_name, expected_options_name)) {
            return fail(
                "class {s} method {s}: planned options_name {?s}, schema name spells {?s}",
                .{ class.name, method.name, method.options_name, expected_options_name },
            );
        }
        for (method.arguments) |argument| {
            try shared_verify.verifyScalarTypeUse(pool, argument.type_use);
            try verifyArgumentDefault(class.name, method.name, argument);
        }
        try shared_verify.verifyScalarTypeUse(pool, method.returns.type_use);
        try verifyResultInit(pool, class.name, method.name, method.returns.type_use);
        const expected_refcounted = resolver.isRefCountedClass(method.returns.raw);
        if (method.returns.is_refcounted_class != expected_refcounted) {
            return fail(
                "class {s} method {s}: is_refcounted_class is {}, resolver says {} for `{s}`",
                .{ class.name, method.name, method.returns.is_refcounted_class, expected_refcounted, method.returns.raw },
            );
        }
    }
    try verifyClassMethodExposures(plan, api, class, .{ .seed_own_only = true, .spell_missing_wrapper_as_api_name = true });
    try verifyClassShellFacts(resolver, info, class);
    try verifyClassImports(pool, resolver, plan.classes, class, io, options, templates);
}

fn verifyClassMetadata(
    class: Class,
    info: *const type_resolver.Info,
    resolver: *const TypeResolver,
) !void {
    try shared_class.verifyClassDocumentationAndPaths(class, info);

    var base = resolver.baseInfo(info);
    for (class.ancestor_custom_paths, 0..) |ancestor_custom_path, index| {
        const ancestor = base orelse return fail(
            "class {s}: ancestor custom path {d} has no resolver ancestor",
            .{ class.name, index },
        );
        var ancestor_buffer: [512]u8 = undefined;
        var ancestor_fixed: Io.Writer = .fixed(&ancestor_buffer);
        class_path.writeFile(&ancestor_fixed, ancestor.class, class_path.output_root) catch {
            return fail("class {s}: ancestor {d} path exceeds the verifier buffer", .{ class.name, index });
        };
        if (!std.mem.eql(u8, ancestor_custom_path, ancestor_fixed.buffered())) {
            return fail(
                "class {s}: ancestor custom path {d} is `{s}`, resolver path is `{s}`",
                .{ class.name, index, ancestor_custom_path, ancestor_fixed.buffered() },
            );
        }
        base = resolver.baseInfo(ancestor);
    }
    if (base != null) {
        return fail("class {s}: planned ancestor custom paths miss a resolver ancestor", .{class.name});
    }
}

fn verifyClassEnums(info: *const type_resolver.Info, class: Class) !void {
    const declared = info.class.enums;
    try shared_verify.expectCount("class enums", class.enums.len, declared.len);
    for (class.enums, declared) |planned, decl| {
        if (!std.mem.eql(u8, planned.name, decl.name)) {
            return fail(
                "class {s}: planned enum `{s}`, declaration has `{s}`",
                .{ class.name, planned.name, decl.name },
            );
        }
        if (planned.zig_name.len == 0) return fail("class {s}: enum with an empty generated name", .{class.name});
        if (planned.binding_path.len != 0) {
            return fail(
                "class {s} enum {s}: planned binding path `{s}`, bindgen plans carry none",
                .{ class.name, planned.name, planned.binding_path },
            );
        }
        try shared_verify.expectCount("class enum values", planned.values.len, decl.values.len);
        if (planned.is_bitfield != decl.is_bitfield) {
            return fail("class {s} enum {s}: planned bitfield flag differs from the declaration", .{ class.name, decl.name });
        }
        for (planned.values, decl.values) |value, declared_value| {
            if (!std.mem.eql(u8, value.name, declared_value.name) or value.value != declared_value.value) {
                return fail(
                    "class {s} enum {s}: planned variant `{s}` does not match the declaration",
                    .{ class.name, decl.name, value.name },
                );
            }
        }
    }
}

fn verifyClassShellFacts(
    resolver: *const TypeResolver,
    info: *const type_resolver.Info,
    class: Class,
) !void {
    try shared_class.verifyClassShellNames(resolver, info, class);

    if (class.api_method_names.len != info.class.methods.len) {
        return fail(
            "class {s}: {d} custom-scan method names, declaration has {d}",
            .{ class.name, class.api_method_names.len, info.class.methods.len },
        );
    }
    for (class.api_method_names, info.class.methods) |name, decl| {
        if (std.mem.eql(u8, name, decl.name)) continue;
        return fail(
            "class {s}: custom-scan method name `{s}`, declaration is `{s}`",
            .{ class.name, name, decl.name },
        );
    }

    var expected_names: std.ArrayList([]const u8) = .empty;
    var expected_seen: std.StringHashMapUnmanaged(void) = .empty;
    var name_cache: name_cache_mod.NameCache = .init(resolver.arena);
    var current: ?*const type_resolver.Info = info;
    while (current) |class_info| {
        for (class_info.class.methods) |method| {
            const expected_name = if (method.is_virtual)
                info.virtualName(method.name)
            else
                try name_cache.to(.camel, method.name);
            const entry = try expected_seen.getOrPut(resolver.arena, expected_name);
            if (entry.found_existing) continue;
            try expected_names.append(resolver.arena, expected_name);
        }
        current = resolver.baseInfo(class_info);
    }
    if (class.reserved_method_names.len != expected_names.items.len) {
        return fail(
            "class {s}: {d} reserved method names, resolved ancestry has {d}",
            .{ class.name, class.reserved_method_names.len, expected_names.items.len },
        );
    }
    for (class.reserved_method_names, expected_names.items) |planned_name, expected_name| {
        if (std.mem.eql(u8, planned_name, expected_name)) continue;
        return fail(
            "class {s}: reserved method name `{s}`, resolver declares `{s}`",
            .{ class.name, planned_name, expected_name },
        );
    }
    var reserved: std.StringHashMapUnmanaged(void) = .empty;
    for (class.reserved_method_names) |name| try reserved.put(resolver.arena, name, {});
    for (class.virtuals) |virtual| {
        if (reserved.contains(virtual.zig_name)) continue;
        return fail("class {s}: virtual `{s}` missing from the reserved names", .{ class.name, virtual.zig_name });
    }
    for (class.methods) |method| {
        if (reserved.contains(method.zig_name)) continue;
        return fail("class {s}: wrapper `{s}` missing from the reserved names", .{ class.name, method.zig_name });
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

    const sections = try custom_code.loadClassSections(
        resolver.arena,
        io,
        options.custom_root,
        options.custom_cache,
        &class,
        false,
    );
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
    });
    const expected = try builder.finish(resolver, class.api_type, class.name);
    if (class.imports.native != expected.native) {
        return fail(
            "class {s}: planned native import is {}, planned members require {}",
            .{ class.name, class.imports.native, expected.native },
        );
    }
    if (class.imports.interface != expected.interface) {
        return fail(
            "class {s}: planned interface import is {}, planned members require {}",
            .{ class.name, class.imports.interface, expected.interface },
        );
    }
    if (class.imports.lazy != expected.lazy) {
        return fail(
            "class {s}: planned lazy import is {}, planned members require {}",
            .{ class.name, class.imports.lazy, expected.lazy },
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

const std = @import("std");
const Io = std.Io;

const model = @import("../../../model/Api.zig");
const names = @import("../../../model/names.zig");
const shared_verify = @import("../../../model/verify/plan.zig");
const shared_class = @import("../../../model/verify/class.zig");
const verifyClassConstants = shared_class.verifyClassConstants;
const verifyClassProperties = shared_class.verifyClassProperties;
const verifyClassMethodExposures = shared_class.verifyClassMethodExposures;
const class_path = @import("../../../model/class_path.zig");
const type_resolver = @import("../../../model/types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;

const Api = model.Api;
const TypePool = @import("../../../model/types/pool.zig").TypePool;
const Options = @import("../../Options.zig");

const plan_mod = @import("../../plan.zig");
const Plan = plan_mod.Plan;
const Class = plan_mod.Class;

const helpers = @import("facts.zig");
const fail = helpers.fail;
const optionalStringsEqual = helpers.optionalStringsEqual;
const verifyArgumentDefault = helpers.verifyArgumentDefault;
const verifyResultInit = helpers.verifyResultInit;

const shared_build = @import("../imports.zig");
const custom_code = @import("../../custom.zig");
const template_mod = @import("../../templates.zig");
const ClassImportBuilder = shared_build.ClassImportBuilder;
const accountClassImports = shared_build.accountClassImports;
const containsName = shared_build.containsName;

const name_cache_mod = @import("../../../emit/name_cache.zig");

const shared_exposure = @import("../../../model/verify/exposure.zig");
const verifyClassConstantExposures = shared_exposure.verifyClassConstantExposures;
const verifyClassPropertyExposures = shared_exposure.verifyClassPropertyExposures;
const verifyClassSignalExposures = shared_exposure.verifyClassSignalExposures;
const verifyClassVirtualExposures = shared_exposure.verifyClassVirtualExposures;

const plan_exposure = @import("exposure.zig");
const verifyClassVirtual = plan_exposure.verifyClassVirtual;
