pub fn verifyClass(
    type_pool_value: *const TypePool,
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
    try verifyClassConstants(plan, resolver, info, class);
    try verifyClassEnums(resolver, info, class);
    try verifyClassProperties(plan, type_pool_value, resolver, info, class);
    try verifyClassSignalExposures(plan, api, class);
    try verifyClassVirtualExposures(plan, api, class);

    for (class.signals) |signal| {
        if (signal.origin != .own) {
            return fail(
                "class {s} signal {s}: inherited descriptor is materialized in the own signals slice",
                .{ class.name, signal.name },
            );
        }
        if (signal.name.len == 0) return fail("class {s}: signal with an empty generated name", .{class.name});
        for (signal.arguments) |argument| {
            try shared_verify.verifyScalarTypeUse(type_pool_value, argument.type_use);
            const expected_borrowed = type_pool_value.resolved(argument.type_use.type_id).ref.isClassPtr();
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
        try verifyClassVirtual(type_pool_value, resolver, info, class, virtual);
    }

    for (class.methods) |method| {
        if (method.origin != .own) {
            return fail(
                "class {s} method {s}: inherited wrapper is materialized in the own methods slice",
                .{ class.name, method.name },
            );
        }
        for (method.arguments) |argument| {
            try shared_verify.verifyScalarTypeUse(type_pool_value, argument.type_use);
        }
        try shared_verify.verifyScalarTypeUse(type_pool_value, method.returns.type_use);
        try verifyClassReturn(type_pool_value, resolver, class.name, method);
        try verifyClassOptions(resolver.arena, type_pool_value, class.name, method);
    }
    try verifyClassMethodExposures(plan, api, class);
    try verifyClassShellFacts(resolver, info, class);
    try verifyClassImports(type_pool_value, resolver, plan.classes, class, io, options, templates);
}

pub fn verifyClassStructure(classes: []const Class, shell: Class) shared_verify.StructureError!void {
    try shared_verify.verifyNonEmpty("class name", shell.name);
    try shared_verify.verifyNonEmpty("class zig name", shell.zig_class_name);
    try shared_verify.verifyNonEmpty("class root prefix", shell.root_prefix);
    try shared_verify.verifyNonEmpty("class path", shell.path);
    try shared_verify.verifyOptionalNonEmpty("class API type", shell.api_type);
    try shared_verify.verifyOptionalNonEmpty("class inherits", shell.inherits);
    try shared_verify.verifyOptionalNonEmpty("class inherits zig", shell.inherits_zig);

    try shared_verify.verifyAncestry(shell.name, shell.ancestors, shell.template_ancestry, shell.inherits);

    if (shell.ancestors.len == 0) {
        if (shell.inherits_zig != null) {
            shared_verify.report("class {s}: root class carries an inheritance fact", .{shell.name});
            return error.FactDisagreement;
        }
    } else if (shell.inherits_zig == null) {
        shared_verify.report("class {s}: derived class is missing its inheritance fact", .{shell.name});
        return error.EmptyFact;
    }
    for (shell.ancestors) |ancestor| {
        var found = false;
        for (classes) |candidate| {
            if (std.mem.eql(u8, candidate.name, ancestor)) {
                found = true;
                break;
            }
        }
        if (!found) {
            shared_verify.report("class {s}: ancestor `{s}` has no planned class shell", .{ shell.name, ancestor });
            return error.IndexOutOfBounds;
        }
    }

    for (shell.methods) |method| {
        try shared_verify.verifyNonEmpty("class method name", method.name);
        try shared_verify.verifyNonEmpty("class method zig name", method.zig_name);
        for (method.arguments) |argument| {
            try shared_verify.verifyNonEmpty("class argument name", argument.name);
            try shared_verify.verifyClassArgumentNames(
                shell.name,
                method.name,
                argument.name,
                argument.zig_name,
                argument.member_name,
                argument.actual_name,
            );
        }
        if (method.options) |options| {
            for (options.fields) |field| {
                try shared_verify.verifyClassArgumentNames(
                    shell.name,
                    method.name,
                    field.name,
                    null,
                    field.member_name,
                    null,
                );
            }
        }
        switch (method.origin) {
            .own => {},
            .inherited => {
                shared_verify.report("class {s} method {s}: inherited entries belong to method exposures", .{ shell.name, method.name });
                return error.FactDisagreement;
            },
        }
    }
}

pub fn verifyClassTypeUses(pool: *const TypePool, shell: Class, require_scalar: bool) shared_verify.StructureError!void {
    for (shell.properties) |property| {
        try shared_verify.verifyNonEmpty("class property name", property.name);
        if (property.multi_type) {
            if (property.type_use != null) {
                shared_verify.report("class {s} property {s}: multi-type property carries a type use", .{ shell.name, property.name });
                return error.FactDisagreement;
            }
            continue;
        }
        const type_use = property.type_use orelse {
            shared_verify.report("class {s} property {s}: single-type property is missing its type use", .{ shell.name, property.name });
            return error.EmptyFact;
        };
        try shared_verify.verifyProjectedTypeUse(pool, type_use, true, require_scalar);
    }
    for (shell.signals) |signal| {
        try shared_verify.verifyNonEmpty("class signal name", signal.name);
        try shared_verify.verifyNonEmpty("class signal zig name", signal.zig_name);
        for (signal.arguments) |argument| {
            try shared_verify.verifyNonEmpty("class signal argument name", argument.name);
            try shared_verify.verifyProjectedTypeUse(pool, argument.type_use, true, false);
        }
    }
    for (shell.virtuals) |virtual| {
        try shared_verify.verifyNonEmpty("class virtual name", virtual.name);
        try shared_verify.verifyNonEmpty("class virtual zig name", virtual.zig_name);
        for (virtual.arguments) |argument| {
            try shared_verify.verifyNonEmpty("class virtual argument name", argument.name);
            try shared_verify.verifyClassArgumentNames(
                shell.name,
                virtual.name,
                argument.name,
                argument.zig_name,
                argument.member_name,
                argument.actual_name,
            );
            try shared_verify.verifyProjectedTypeUse(pool, argument.type_use, true, require_scalar);
        }
        try shared_verify.verifyProjectedTypeUse(pool, virtual.returns.*, true, require_scalar);
    }
}

fn verifyClassMethodExposures(plan: *const Plan, api: *const Api, class: Class) !void {
    const resolver = &api.resolver;
    const info = resolver.classInfo(class.name) orelse return fail(
        "class {s}: planned name is not a resolver class",
        .{class.name},
    );
    var previous_ancestor: usize = 0;
    var saw_inherited = false;
    var seen_names: std.StringHashMapUnmanaged(void) = .empty;
    for (class.methods) |method| {
        try seen_names.put(resolver.arena, method.name, {});
    }
    for (class.method_exposures) |exposure| {
        if (exposure.ancestor_index >= class.ancestors.len) {
            shared_verify.report(
                "class {s} method exposure: ancestor_index {d} is out of bounds for {d} ancestors",
                .{ class.name, exposure.ancestor_index, class.ancestors.len },
            );
            return error.AncestorIndexOutOfBounds;
        }
        if (saw_inherited and exposure.ancestor_index < previous_ancestor) {
            return fail(
                "class {s} method exposure: forwarders are not grouped by ancestor (index {d} after {d})",
                .{ class.name, exposure.ancestor_index, previous_ancestor },
            );
        }
        previous_ancestor = exposure.ancestor_index;
        saw_inherited = true;
        if (exposure.owner_class_index >= plan.classes.len) {
            return fail(
                "class {s} method exposure: owner class index {d} is out of bounds",
                .{ class.name, exposure.owner_class_index },
            );
        }
        const ancestor_name = class.ancestors[exposure.ancestor_index];
        const owner_class = plan.classes[exposure.owner_class_index];
        if (!std.mem.eql(u8, owner_class.name, ancestor_name)) {
            return fail(
                "class {s} method exposure: owner class `{s}`, ancestor {d} is `{s}`",
                .{ class.name, owner_class.name, exposure.ancestor_index, ancestor_name },
            );
        }
        const ancestor_info = resolver.classInfo(ancestor_name) orelse return fail(
            "class {s} method exposure: ancestor `{s}` is not a resolver class",
            .{ class.name, ancestor_name },
        );
        const expected_owner = resolver.zigClassName(ancestor_info.class.name);
        const inherited = switch (exposure.origin) {
            .own => return fail("class {s} method exposure: materialized as an own wrapper", .{class.name}),
            .inherited => |value| value,
        };
        if (!std.mem.eql(u8, inherited.owner_zig, expected_owner)) {
            return fail(
                "class {s} method exposure: forwarder owner `{s}`, ancestor {d} is `{s}`",
                .{ class.name, inherited.owner_zig, exposure.ancestor_index, expected_owner },
            );
        }
        if (exposure.member_index >= owner_class.methods.len) {
            return fail(
                "class {s} method exposure: owner member index {d} is out of bounds for {d} own wrappers",
                .{ class.name, exposure.member_index, owner_class.methods.len },
            );
        }
        const owner_method = owner_class.methods[exposure.member_index];
        if (owner_method.origin != .own) {
            return fail(
                "class {s} method exposure: owner entry {s} is not an own wrapper",
                .{ class.name, owner_method.name },
            );
        }
        const expected_zig_name = if (owner_method.is_virtual)
            info.virtualName(owner_method.name)
        else
            owner_method.zig_name;
        if (!std.mem.eql(u8, exposure.zig_name, expected_zig_name)) {
            return fail(
                "class {s} method exposure {s}: wrapper spelling `{s}`, expected `{s}`",
                .{ class.name, owner_method.name, exposure.zig_name, expected_zig_name },
            );
        }
        const expected_wrapper: ?[]const u8 = if (owner_method.is_virtual)
            ancestor_info.virtualName(owner_method.name)
        else
            null;
        if (!optionalStringsEqual(inherited.wrapper_zig, expected_wrapper)) {
            return fail(
                "class {s} method exposure {s}: forward wrapper `{?s}`, ancestor spelling is `{?s}`",
                .{ class.name, owner_method.name, inherited.wrapper_zig, expected_wrapper },
            );
        }
        if (!std.mem.eql(u8, inherited.doc_owner, expected_owner)) {
            return fail(
                "class {s} method exposure {s}: doc owner `{s}`, expected `{s}`",
                .{ class.name, owner_method.name, inherited.doc_owner, expected_owner },
            );
        }
        const expected_doc_symbol = inherited.wrapper_zig orelse try names.methodName(resolver.arena, owner_method.name);
        if (!std.mem.eql(u8, inherited.doc_symbol, expected_doc_symbol)) {
            return fail(
                "class {s} method exposure {s}: doc symbol `{s}`, expected `{s}`",
                .{ class.name, owner_method.name, inherited.doc_symbol, expected_doc_symbol },
            );
        }
        if (exposure.owner_has_docs != docs.hasText(owner_method.description)) {
            return fail(
                "class {s} method exposure {s}: owner_has_docs is {}, declaring entry says {}",
                .{ class.name, owner_method.name, exposure.owner_has_docs, docs.hasText(owner_method.description) },
            );
        }
        if (seen_names.contains(owner_method.name)) {
            return fail(
                "class {s} method exposure {s}: shadowed name is still exposed",
                .{ class.name, owner_method.name },
            );
        }
        try seen_names.put(resolver.arena, owner_method.name, {});
    }
}

fn verifyClassMetadata(class: Class, info: *const type_resolver.Info) !void {
    const declared = info.class;
    if (!optionalStringsEqual(class.docs.brief, declared.brief_description)) {
        return fail("class {s}: planned brief description differs from the resolver entry", .{class.name});
    }
    if (!optionalStringsEqual(class.docs.description, declared.description)) {
        return fail("class {s}: planned description differs from the resolver entry", .{class.name});
    }

    var path_buffer: [512]u8 = undefined;
    var fixed: Io.Writer = .fixed(&path_buffer);
    class_path.writeFile(&fixed, declared, class_path.output_root) catch {
        return fail("class {s}: resolver class path exceeds the verifier buffer", .{class.name});
    };
    const expected_path = fixed.buffered();
    if (!std.mem.eql(u8, class.path, expected_path)) {
        return fail("class {s}: planned path `{s}`, resolver path `{s}`", .{ class.name, class.path, expected_path });
    }
    if (!std.mem.eql(u8, class.custom_path, expected_path)) {
        return fail(
            "class {s}: planned custom path `{s}`, resolver path `{s}`",
            .{ class.name, class.custom_path, expected_path },
        );
    }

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

fn verifyClassConstants(
    plan: *const Plan,
    resolver: *const TypeResolver,
    info: *const type_resolver.Info,
    class: Class,
) !void {
    for (class.constants) |constant| {
        if (constant.origin != .own) {
            return fail(
                "class {s} constant {s}: inherited constant is materialized in the own constants slice",
                .{ class.name, constant.name },
            );
        }
    }
    var seen: std.ArrayList([]const u8) = .empty;
    var own_index: usize = 0;
    var exposure_index: usize = 0;
    var current: ?*const type_resolver.Info = info;
    while (current) |class_info| {
        for (class_info.class.constants) |decl| {
            if (containsName(seen.items, decl.name)) continue;
            try seen.append(resolver.arena, decl.name);
            if (class_info == info) {
                if (own_index >= class.constants.len) {
                    return fail("class {s}: planned constants miss `{s}`", .{ class.name, decl.name });
                }
                const planned = class.constants[own_index];
                if (!std.mem.eql(u8, planned.name, decl.name)) {
                    return fail(
                        "class {s}: planned constant `{s}`, declaration has `{s}`",
                        .{ class.name, planned.name, decl.name },
                    );
                }
                own_index += 1;
                continue;
            }
            if (exposure_index >= class.constant_exposures.len) {
                return fail("class {s}: planned constant exposures miss `{s}`", .{ class.name, decl.name });
            }
            const exposure = class.constant_exposures[exposure_index];
            if (exposure.owner_class_index >= plan.classes.len) {
                return fail(
                    "class {s} constant exposure: owner class index {d} is out of bounds",
                    .{ class.name, exposure.owner_class_index },
                );
            }
            const owner_class = plan.classes[exposure.owner_class_index];
            if (!std.mem.eql(u8, owner_class.name, class_info.class.name)) {
                return fail(
                    "class {s} constant exposure {s}: owner class `{s}`, expected `{s}`",
                    .{ class.name, decl.name, owner_class.name, class_info.class.name },
                );
            }
            if (exposure.member_index >= owner_class.constants.len) {
                return fail(
                    "class {s} constant exposure {s}: member index {d} is out of bounds for {d} own constants",
                    .{ class.name, decl.name, exposure.member_index, owner_class.constants.len },
                );
            }
            const planned = exposedConstant(plan.classes, exposure);
            if (!std.mem.eql(u8, planned.name, decl.name)) {
                return fail(
                    "class {s}: planned constant `{s}`, inheritance order has `{s}`",
                    .{ class.name, planned.name, decl.name },
                );
            }
            exposure_index += 1;
        }
        current = resolver.baseInfo(class_info);
    }
    try shared_verify.expectCount("class own constants", class.constants.len, own_index);
    try shared_verify.expectCount("class constant exposures", class.constant_exposures.len, exposure_index);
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

fn verifyClassProperties(
    plan: *const Plan,
    type_pool_value: *const TypePool,
    resolver: *const TypeResolver,
    info: *const type_resolver.Info,
    class: Class,
) !void {
    for (class.properties) |property| {
        if (property.origin != .own) {
            return fail(
                "class {s} property {s}: inherited property is materialized in the own properties slice",
                .{ class.name, property.name },
            );
        }
    }
    try shared_verify.expectCount("class own properties", class.properties.len, info.class.properties.len);
    for (class.properties, info.class.properties) |planned, decl| {
        if (!std.mem.eql(u8, planned.name, decl.name)) {
            return fail(
                "class {s}: planned property `{s}`, declaration has `{s}`",
                .{ class.name, planned.name, decl.name },
            );
        }
        if (lowered.isMultiTypeProperty(decl.type) != (planned.type_use == null)) {
            return fail(
                "class {s} property {s}: multi-type special case disagrees with declared type `{s}`",
                .{ class.name, decl.name, decl.type },
            );
        }
        if (planned.type_use) |type_use| {
            try shared_verify.verifyScalarTypeUse(type_pool_value, type_use);
        }
    }

    var seen: std.ArrayList([]const u8) = .empty;
    for (class.properties) |property| try seen.append(resolver.arena, property.name);
    var exposure_index: usize = 0;
    var current: ?*const type_resolver.Info = resolver.baseInfo(info);
    while (current) |class_info| {
        for (class_info.class.properties) |decl| {
            if (containsName(seen.items, decl.name)) continue;
            try seen.append(resolver.arena, decl.name);
            if (exposure_index >= class.property_exposures.len) {
                return fail("class {s}: planned property exposures miss `{s}`", .{ class.name, decl.name });
            }
            const exposure = class.property_exposures[exposure_index];
            if (exposure.owner_class_index >= plan.classes.len) {
                return fail(
                    "class {s} property exposure: owner class index {d} is out of bounds",
                    .{ class.name, exposure.owner_class_index },
                );
            }
            const owner_class = plan.classes[exposure.owner_class_index];
            if (!std.mem.eql(u8, owner_class.name, class_info.class.name)) {
                return fail(
                    "class {s} property exposure {s}: owner class `{s}`, expected `{s}`",
                    .{ class.name, decl.name, owner_class.name, class_info.class.name },
                );
            }
            if (exposure.member_index >= owner_class.properties.len) {
                return fail(
                    "class {s} property exposure {s}: member index {d} is out of bounds for {d} own properties",
                    .{ class.name, decl.name, exposure.member_index, owner_class.properties.len },
                );
            }
            const planned = exposedProperty(plan.classes, exposure);
            if (!std.mem.eql(u8, planned.name, decl.name)) {
                return fail(
                    "class {s}: planned property `{s}`, inheritance order has `{s}`",
                    .{ class.name, planned.name, decl.name },
                );
            }
            if (lowered.isMultiTypeProperty(decl.type) != (planned.type_use == null)) {
                return fail(
                    "class {s} property {s}: multi-type special case disagrees with declared type `{s}`",
                    .{ class.name, decl.name, decl.type },
                );
            }
            if (planned.type_use) |type_use| {
                try shared_verify.verifyScalarTypeUse(type_pool_value, type_use);
            }
            exposure_index += 1;
        }
        current = resolver.baseInfo(class_info);
    }
    try shared_verify.expectCount("class property exposures", class.property_exposures.len, exposure_index);
}

fn verifyClassReturn(
    type_pool_value: *const TypePool,
    resolver: *const TypeResolver,
    class_name: []const u8,
    method: ClassMethod,
) !void {
    const resolved = type_pool_value.resolved(method.returns.type_use.type_id);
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

fn verifyClassShellFacts(
    resolver: *const TypeResolver,
    info: *const type_resolver.Info,
    class: Class,
) !void {
    const expected_alias = resolver.zigClassName(class.name);
    if (!std.mem.eql(u8, class.zig_class_name, expected_alias)) {
        return fail(
            "class {s}: planned Zig name `{s}`, resolver spells `{s}`",
            .{ class.name, class.zig_class_name, expected_alias },
        );
    }
    const expected_prefix = try resolver.rootPrefix(resolver.arena, info);
    if (!std.mem.eql(u8, class.root_prefix, expected_prefix)) {
        return fail(
            "class {s}: planned root prefix `{s}`, resolver prefix `{s}`",
            .{ class.name, class.root_prefix, expected_prefix },
        );
    }
}

fn verifyClassImports(
    type_pool_value: *const TypePool,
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

    const sections = (try custom_code.read(resolver.arena, io, class.custom_path, options.custom_cache)) orelse custom_code.Sections{};
    const active_templates = try templates.*.filtered(
        resolver.arena,
        .class,
        class.name,
        class.template_ancestry,
    );
    var builder: ClassImportBuilder = .{ .arena = resolver.arena, .types = type_pool_value };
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

fn verifyClassOptions(arena: Allocator, type_pool_value: *const TypePool, class_name: []const u8, method: ClassMethod) !void {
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
        try shared_verify.verifyScalarTypeUse(type_pool_value, field.type_use);
        if (!defaults.factsMatchDeclaration(argument.type, field.parsed, default_value)) {
            return fail(
                "class {s} method {s} field {s}: parsed default facts do not belong to declaration `{s}`",
                .{ class_name, method.name, argument.name, default_value },
            );
        }
        const expected_inline = defaults.inlineEligible(field.parsed);
        if (field.inline_default != expected_inline) {
            return fail(
                "class {s} method {s} field {s}: inline_default is {}, shared policy says {}",
                .{ class_name, method.name, argument.name, field.inline_default, expected_inline },
            );
        }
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
const Schema = model.Schema;
const builtin_catalog = @import("../../../model/builtin_catalog.zig");
const declaration = @import("../../../model/decl.zig");
const defaults = @import("../../../model/defaults.zig");
const docs = @import("../../../emit/docs.zig");
const lowered = @import("../../../model/lowered.zig");
const names = @import("../../../model/names.zig");
const shared_verify = @import("../../../model/verify/plan.zig");
const class_path = @import("../../../model/class_path.zig");
const type_resolver = @import("../../../model/types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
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
const custom_code = @import("../../custom.zig");
const template_mod = @import("../../templates.zig");
const ClassImportBuilder = shared_build.ClassImportBuilder;
const accountClassImports = shared_build.accountClassImports;
const accountImports = shared_build.accountImports;
const accountResolvedImports = shared_build.accountResolvedImports;
const containsName = shared_build.containsName;
const isHandwritten = shared_build.isHandwritten;

const plan_exposure = @import("exposure.zig");
const verifyClassConstantExposures = plan_exposure.verifyClassConstantExposures;
const verifyClassPropertyExposures = plan_exposure.verifyClassPropertyExposures;
const verifyClassSignalExposures = plan_exposure.verifyClassSignalExposures;
const verifyClassVirtualExposures = plan_exposure.verifyClassVirtualExposures;
const verifyClassVirtual = plan_exposure.verifyClassVirtual;
