pub fn verifyClass(
    types: *const TypePool,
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
    try verifyClassConstants(plan, resolver, info, class);
    try verifyClassEnums(info, class);
    try verifyClassProperties(plan, types, resolver, info, class);
    try verifyClassSignalExposures(plan, api, class);
    try verifyClassVirtualExposures(plan, api, class);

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
            try shared_verify.verifyScalarTypeUse(types, argument.type_use);
        }
    }

    for (class.virtuals) |virtual| {
        if (virtual.origin != .own) {
            return fail(
                "class {s} virtual {s}: inherited hook is materialized in the own virtuals slice",
                .{ class.name, virtual.name },
            );
        }
        try verifyClassVirtual(types, resolver, info, class, virtual);
    }

    for (class.methods) |method| {
        if (method.origin != .own) {
            return fail(
                "class {s} method {s}: inherited wrapper is materialized in the own methods slice",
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
            try shared_verify.verifyScalarTypeUse(types, argument.type_use);
            try verifyArgumentDefault(class.name, method.name, argument);
        }
        try shared_verify.verifyScalarTypeUse(types, method.returns.type_use);
        try verifyResultInit(types, class.name, method.name, method.returns.type_use);
        const expected_refcounted = resolver.isRefCountedClass(method.returns.raw);
        if (method.returns.is_refcounted_class != expected_refcounted) {
            return fail(
                "class {s} method {s}: is_refcounted_class is {}, resolver says {} for `{s}`",
                .{ class.name, method.name, method.returns.is_refcounted_class, expected_refcounted, method.returns.raw },
            );
        }
    }
    try verifyClassMethodExposures(plan, api, class);
    try verifyClassShellFacts(resolver, info, class);
    try verifyClassImports(types, resolver, plan.classes, class, io, options, templates);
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
            try shared_verify.verifyClassArgumentNames(
                shell.name,
                signal.name,
                argument.name,
                null,
                argument.member_name,
                null,
            );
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

fn verifyClassMethodExposures(
    plan: *const Plan,
    api: *const Api,
    class: Class,
) !void {
    const resolver = &api.resolver;
    const info = resolver.classInfo(class.name) orelse return fail(
        "class {s}: planned name is not a resolver class",
        .{class.name},
    );
    var previous_ancestor: usize = 0;
    var saw_inherited = false;
    var seen_names: std.StringHashMapUnmanaged(void) = .empty;
    for (class.methods) |method| {
        if (method.origin != .own) continue;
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
        if (!std.mem.eql(u8, inherited.class_name, expected_owner)) {
            return fail(
                "class {s} method exposure: forwarder owner `{s}`, ancestor {d} is `{s}`",
                .{ class.name, inherited.class_name, exposure.ancestor_index, expected_owner },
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
        const expected_wrapper_name: ?[]const u8 = if (owner_method.is_virtual)
            ancestor_info.virtualName(owner_method.name)
        else
            null;
        if (!optionalStringsEqual(inherited.wrapper_name, expected_wrapper_name)) {
            return fail(
                "class {s} method exposure {s}: forward target `{s}`, expected `{s}`",
                .{
                    class.name,
                    owner_method.name,
                    inherited.wrapper_name orelse "(api name)",
                    expected_wrapper_name orelse "(api name)",
                },
            );
        }
        if (!std.mem.eql(u8, inherited.doc_owner, expected_owner)) {
            return fail(
                "class {s} method exposure {s}: doc owner `{s}`, expected `{s}`",
                .{ class.name, owner_method.name, inherited.doc_owner, expected_owner },
            );
        }
        const expected_doc_symbol = inherited.wrapper_name orelse try names.methodName(resolver.arena, owner_method.name);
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

fn verifyClassMetadata(
    class: Class,
    info: *const type_resolver.Info,
    resolver: *const type_resolver.TypeResolver,
) !void {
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

fn verifyClassConstants(
    plan: *const Plan,
    resolver: *const type_resolver.TypeResolver,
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
                if (planned.value != decl.value) {
                    return fail(
                        "class {s} constant {s}: planned value {d}, declaration has {d}",
                        .{ class.name, decl.name, planned.value, decl.value },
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
            if (planned.value != decl.value) {
                return fail(
                    "class {s} constant {s}: planned value {d}, declaration has {d}",
                    .{ class.name, decl.name, planned.value, decl.value },
                );
            }
            exposure_index += 1;
        }
        current = resolver.baseInfo(class_info);
    }
    try shared_verify.expectCount("class own constants", class.constants.len, own_index);
    try shared_verify.expectCount("class constant exposures", class.constant_exposures.len, exposure_index);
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

fn verifyClassProperties(
    plan: *const Plan,
    types: *const TypePool,
    resolver: *const type_resolver.TypeResolver,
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
        if (lowered.isMultiTypeProperty(decl.type) != planned.multi_type) {
            return fail(
                "class {s} property {s}: multi-type special case disagrees with declared type `{s}`",
                .{ class.name, decl.name, decl.type },
            );
        }
        if (planned.multi_type != (planned.type_use == null)) {
            return fail("class {s} property {s}: multi-type flag disagrees with the resolved type use", .{ class.name, decl.name });
        }
        if (planned.type_use) |type_use| try shared_verify.verifyScalarTypeUse(types, type_use);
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
            if (lowered.isMultiTypeProperty(decl.type) != planned.multi_type) {
                return fail(
                    "class {s} property {s}: multi-type special case disagrees with declared type `{s}`",
                    .{ class.name, decl.name, decl.type },
                );
            }
            if (planned.multi_type != (planned.type_use == null)) {
                return fail("class {s} property {s}: multi-type flag disagrees with the resolved type use", .{ class.name, decl.name });
            }
            if (planned.type_use) |type_use| {
                try shared_verify.verifyScalarTypeUse(types, type_use);
            }
            exposure_index += 1;
        }
        current = resolver.baseInfo(class_info);
    }
    try shared_verify.expectCount("class property exposures", class.property_exposures.len, exposure_index);
}

fn verifyClassShellFacts(
    resolver: *const type_resolver.TypeResolver,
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
    types: *const TypePool,
    resolver: *const type_resolver.TypeResolver,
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
    var builder: ClassImportBuilder = .{ .arena = resolver.arena, .types = types };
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
const class_path = @import("../../../model/class_path.zig");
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
const ClassSignalExposure = plan_mod.ClassSignalExposure;
const ClassVirtual = plan_mod.ClassVirtual;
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
const custom_code = @import("../../custom.zig");
const template_mod = @import("../../templates.zig");
const ClassImportBuilder = shared_build.ClassImportBuilder;
const accountClassImports = shared_build.accountClassImports;
const accountImports = shared_build.accountImports;
const classifyResultInit = plan_mod.classifyResultInit;
const containsName = shared_build.containsName;

const name_cache_mod = @import("../../../emit/name_cache.zig");

const plan_exposure = @import("exposure.zig");
const verifyClassConstantExposures = plan_exposure.verifyClassConstantExposures;
const verifyClassPropertyExposures = plan_exposure.verifyClassPropertyExposures;
const verifyClassSignalExposures = plan_exposure.verifyClassSignalExposures;
const verifyClassVirtualExposures = plan_exposure.verifyClassVirtualExposures;
const verifyClassVirtual = plan_exposure.verifyClassVirtual;
