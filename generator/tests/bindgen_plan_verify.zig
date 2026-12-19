const VerifyTestPlan = struct {
    api: Api,
    planned: plan.Plan,
    io: Io,
    options: Options,
    templates: template_mod.Set,
};

fn verifyTestSource() []const u8 {
    return
    \\{
    \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
    \\  "builtin_class_sizes": [
    \\    { "build_configuration": "float_64", "sizes": [
    \\      { "name": "Vector2", "size": 8 },
    \\      { "name": "String", "size": 8 },
    \\      { "name": "StringName", "size": 8 },
    \\      { "name": "NodePath", "size": 8 }
    \\    ] }
    \\  ],
    \\  "builtin_class_member_offsets": [
    \\    { "build_configuration": "float_64", "classes": [] }
    \\  ],
    \\  "builtin_classes": [
    \\    { "name": "Vector2", "members": [{ "name": "x", "type": "float" }] },
    \\    {
    \\      "name": "String",
    \\      "methods": [
    \\        {
    \\          "name": "format_values",
    \\          "return_type": "String",
    \\          "hash": 6,
    \\          "arguments": [
    \\            { "name": "p_count", "type": "int", "default_value": "0" },
    \\            { "name": "p_sep", "type": "String", "default_value": "&\" \"" }
    \\          ]
    \\        }
    \\      ]
    \\    },
    \\    { "name": "StringName" },
    \\    { "name": "NodePath" }
    \\  ],
    \\  "classes": [
    \\    {
    \\      "name": "Object",
    \\      "api_type": "core",
    \\      "brief_description": "Base object.",
    \\      "description": "Every engine object derives from it.",
    \\      "is_instantiable": true,
    \\      "methods": [
    \\        { "name": "get_instance_id", "is_const": true, "hash": 1, "return_value": { "type": "int", "meta": "int64" } },
    \\        { "name": "_init", "is_virtual": true, "hash": 2 },
    \\        { "name": "get_name", "is_const": true, "hash": 3, "return_value": { "type": "StringName" } },
    \\        { "name": "get_meta", "is_const": true, "hash": 4, "return_value": { "type": "Variant" } }
    \\      ],
    \\      "signals": [{ "name": "script_changed" }],
    \\      "constants": [{ "name": "MAX_ID", "value": 42 }],
    \\      "enums": [{ "name": "Mode" }],
    \\      "properties": [
    \\        { "name": "name", "type": "String", "getter": "get_name" },
    \\        { "name": "mode", "type": "enum::Object.Mode" }
    \\      ]
    \\    },
    \\    {
    \\      "name": "Node",
    \\      "api_type": "core",
    \\      "inherits": "Object",
    \\      "methods": [
    \\        {
    \\          "name": "set_mode",
    \\          "hash": 2,
    \\          "return_value": { "type": "void" },
    \\          "arguments": [
    \\            { "name": "p_mode", "type": "enum::Error" },
    \\            { "name": "p_mask", "type": "bitfield::MouseButtonMask" },
    \\            { "name": "p_force", "type": "float", "default_value": "0.0" },
    \\            { "name": "p_label", "type": "String", "default_value": "&\"node\"" },
    \\            { "name": "p_path", "type": "NodePath", "default_value": "NodePath()" }
    \\          ]
    \\        },
    \\        { "name": "get_parent", "is_const": true, "hash": 3, "return_value": { "type": "Node" } },
    \\        { "name": "create_resource", "hash": 4, "return_value": { "type": "Resource" } },
    \\        { "name": "_process", "is_virtual": true, "hash": 5, "arguments": [{ "name": "p_delta", "type": "float" }] }
    \\      ],
    \\      "signals": [{ "name": "ready", "arguments": [{ "name": "p_id", "type": "int" }] }],
    \\      "constants": [{ "name": "NODE_FLAG", "value": 7 }],
    \\      "enums": [{ "name": "ProcessMode" }],
    \\      "properties": [
    \\        { "name": "multi_type", "type": "Node,-Resource" },
    \\        { "name": "node_index", "type": "int", "index": 3 }
    \\      ]
    \\    },
    \\    { "name": "Engine", "api_type": "core" },
    \\    { "name": "Resource", "api_type": "core", "is_refcounted": true, "is_instantiable": true }
    \\  ],
    \\  "singletons": [
    \\    { "name": "Engine", "type": "Engine" }
    \\  ],
    \\  "native_structures": [
    \\    { "name": "AudioFrame", "format": "float left;float right" }
    \\  ],
    \\  "utility_functions": [
    \\    {
    \\      "name": "sin",
    \\      "return_type": "float",
    \\      "category": "math",
    \\      "hash": 5,
    \\      "arguments": [{ "name": "p_angle", "type": "float" }]
    \\    }
    \\  ],
    \\  "global_constants": [
    \\    { "name": "uint8_max", "value": 255 }
    \\  ],
    \\  "global_enums": [
    \\    { "name": "Error" },
    \\    {
    \\      "name": "MouseButtonMask",
    \\      "is_bitfield": true,
    \\      "values": [{ "name": "LEFT", "value": 1 }, { "name": "RIGHT", "value": 8589934592 }]
    \\    }
    \\  ]
    \\}
    ;
}

fn buildVerifyTestPlan(arena: Allocator) !VerifyTestPlan {
    const parsed = try model.Schema.parse(arena, verifyTestSource());
    const catalog = try builtin_catalog.collect(arena, parsed.value, .float_64);
    const api = try Api.init(arena, parsed.value, .float_64, catalog);
    const options: Options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = .float_64 },
        .interface_json = "interface.json",
        .output_dir = "out",
    };
    const io = std.testing.io;
    const templates = try template_mod.load(arena, io, options.custom_root);
    return .{
        .api = api,
        .planned = try build(arena, io, api, options, &templates),
        .io = io,
        .options = options,
        .templates = templates,
    };
}

test "verify accepts the assembled plan" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const fixture = try buildVerifyTestPlan(arena_state.allocator());

    try verify(&fixture.planned);
}

test "built class documentation and paths match the source" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);
    try verify(&fixture.planned);

    const classes = try arena.dupe(plan.Class, fixture.planned.classes);
    var object_index: ?usize = null;
    for (classes, 0..) |class, index| {
        if (std.mem.eql(u8, class.name, "Object")) object_index = index;
    }
    const index = object_index orelse return error.MissingClass;
    try std.testing.expectEqualStrings("Base object.", classes[index].docs.brief.?);
    try std.testing.expectEqualStrings("Every engine object derives from it.", classes[index].docs.description.?);
    try std.testing.expectEqualStrings("classes/core/object.zig", classes[index].path);
    try std.testing.expectEqualStrings("classes/core/object.zig", classes[index].custom_path);
}

test "built class shell facts and imports match the source" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);
    try verify(&fixture.planned);

    const classes = try arena.dupe(plan.Class, fixture.planned.classes);
    var node_index: ?usize = null;
    for (classes, 0..) |class, index| {
        if (std.mem.eql(u8, class.name, "Node")) node_index = index;
    }
    const index = node_index orelse return error.MissingClass;
    try std.testing.expectEqual(@as(usize, 1), classes[index].ancestors.len);
    try std.testing.expectEqualStrings("Node", classes[index].zig_class_name);
    try std.testing.expectEqualStrings("../../", classes[index].root_prefix);
    try std.testing.expectEqual(@as(usize, 1), classes[index].ancestor_custom_paths.len);
    try std.testing.expectEqualStrings("classes/core/object.zig", classes[index].ancestor_custom_paths[0]);
    try std.testing.expectEqual(@as(usize, 4), classes[index].api_method_names.len);
    try std.testing.expectEqualStrings("set_mode", classes[index].api_method_names[0]);
    try std.testing.expectEqualStrings("get_parent", classes[index].api_method_names[1]);
    try std.testing.expectEqualStrings("create_resource", classes[index].api_method_names[2]);
    try std.testing.expectEqualStrings("_process", classes[index].api_method_names[3]);
    try std.testing.expectEqual(@as(usize, 3), classes[index].imports.entries.len);
    try std.testing.expectEqualStrings("Object", classes[index].imports.entries[0].name);
    try std.testing.expectEqualStrings("object.zig", classes[index].imports.entries[0].path);
    try std.testing.expectEqualStrings("Node", classes[index].imports.entries[1].name);
    try std.testing.expectEqualStrings("node.zig", classes[index].imports.entries[1].path);
    try std.testing.expectEqualStrings("Resource", classes[index].imports.entries[2].name);
    try std.testing.expectEqualStrings("resource.zig", classes[index].imports.entries[2].path);
    try std.testing.expect(!classes[index].imports.native);

    const drifted_ancestry = try arena.dupe(plan.Class, classes);
    drifted_ancestry[index].template_ancestry = &.{};
    var broken_ancestry = fixture.planned;
    broken_ancestry.classes = drifted_ancestry;
    broken_ancestry.declarations = try declaration.buildList(arena, plan.Declaration, plan.Sources, .{
        .builtin = broken_ancestry.builtins,
        .class = broken_ancestry.classes,
        .global_constant = broken_ancestry.globals.constants,
        .global_enum = broken_ancestry.globals.enums,
        .native_structure = broken_ancestry.native_structures,
        .singleton = broken_ancestry.singletons,
        .utility_function = broken_ancestry.utility_functions,
    });
    try std.testing.expectError(error.FactDisagreement, verify(&broken_ancestry));
}

test "declarations tag every planned surface in emission order" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const fixture = try buildVerifyTestPlan(arena_state.allocator());
    const planned = &fixture.planned;
    try verify(planned);

    const expected_total = planned.builtins.len +
        planned.classes.len +
        planned.globals.constants.len +
        planned.globals.enums.len +
        planned.native_structures.len +
        planned.singletons.len +
        planned.utility_functions.len;
    try std.testing.expectEqual(expected_total, planned.declarations.len);
    try std.testing.expect(expected_total != 0);

    const kind_count = @typeInfo(declaration.Kind).@"enum".field_names.len;
    var counts: [kind_count]usize = @splat(0);
    for (planned.declarations) |entry| {
        const kind: declaration.Kind = switch (entry) {
            .builtin => .builtin,
            .class => .class,
            .global_constant => .global_constant,
            .global_enum => .global_enum,
            .native_structure => .native_structure,
            .singleton => .singleton,
            .utility_function => .utility_function,
        };
        counts[@backingInt(kind)] += 1;
    }
    try std.testing.expectEqual(planned.builtins.len, counts[@backingInt(declaration.Kind.builtin)]);
    try std.testing.expectEqual(planned.classes.len, counts[@backingInt(declaration.Kind.class)]);
    try std.testing.expectEqual(planned.globals.constants.len, counts[@backingInt(declaration.Kind.global_constant)]);
    try std.testing.expectEqual(planned.globals.enums.len, counts[@backingInt(declaration.Kind.global_enum)]);
    try std.testing.expectEqual(planned.native_structures.len, counts[@backingInt(declaration.Kind.native_structure)]);
    try std.testing.expectEqual(planned.singletons.len, counts[@backingInt(declaration.Kind.singleton)]);
    try std.testing.expectEqual(planned.utility_functions.len, counts[@backingInt(declaration.Kind.utility_function)]);

    const runs = [_]struct { kind: declaration.Kind, len: usize }{
        .{ .kind = .builtin, .len = planned.builtins.len },
        .{ .kind = .class, .len = planned.classes.len },
        .{ .kind = .global_constant, .len = planned.globals.constants.len },
        .{ .kind = .global_enum, .len = planned.globals.enums.len },
        .{ .kind = .native_structure, .len = planned.native_structures.len },
        .{ .kind = .singleton, .len = planned.singletons.len },
        .{ .kind = .utility_function, .len = planned.utility_functions.len },
    };
    var index: usize = 0;
    for (runs) |run| {
        try std.testing.expect(run.len != 0);
        for (0..run.len) |_| {
            try std.testing.expectEqual(run.kind, std.meta.activeTag(planned.declarations[index]));
            index += 1;
        }
    }
    try std.testing.expectEqual(expected_total, index);
}

test "verify rejects drifted declaration lists" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);
    try verify(&fixture.planned);
    try std.testing.expect(fixture.planned.builtins.len >= 2);

    var missing = fixture.planned;
    missing.declarations = fixture.planned.declarations[0 .. fixture.planned.declarations.len - 1];
    try std.testing.expectError(error.PlanCoverageMismatch, verify(&missing));

    const repeated = try arena.dupe(plan.Declaration, fixture.planned.declarations);
    repeated[1] = repeated[0];
    var duplicated = fixture.planned;
    duplicated.declarations = repeated;
    try std.testing.expectError(error.DeclarationMismatch, verify(&duplicated));

    const reordered = try arena.dupe(plan.Declaration, fixture.planned.declarations);
    var first_class: ?usize = null;
    for (reordered, 0..) |entry, entry_index| {
        if (std.meta.activeTag(entry) == .class) {
            first_class = entry_index;
            break;
        }
    }
    const class_index = first_class orelse return error.MissingClass;
    reordered[class_index] = reordered[0];
    reordered[0] = fixture.planned.declarations[class_index];
    var drifted = fixture.planned;
    drifted.declarations = reordered;
    try std.testing.expectError(error.DeclarationMismatch, verify(&drifted));

    try std.testing.expectEqual(@as(usize, 2), fixture.planned.globals.enums.len);
    try std.testing.expectEqualStrings("Error", fixture.planned.globals.enums[0].name);
    try std.testing.expectEqualStrings("MouseButtonMask", fixture.planned.globals.enums[1].name);
    try std.testing.expect(fixture.planned.globals.enums[1].is_bitfield);
    try std.testing.expectEqual(@as(usize, 2), fixture.planned.globals.enums[1].values.len);
    try std.testing.expectEqualStrings("LEFT", fixture.planned.globals.enums[1].values[0].name);
    try std.testing.expectEqual(@as(i64, 8589934592), fixture.planned.globals.enums[1].values[1].value);
}

test "verify rejects out-of-bounds type ids and coverage gaps" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);
    try verify(&fixture.planned);

    const classes = try arena.dupe(plan.Class, fixture.planned.classes);
    var corrupted = false;
    for (classes) |*class| {
        for (class.methods, 0..) |method, method_index| {
            if (method.arguments.len == 0) continue;
            var methods = try arena.dupe(plan.ClassMethod, class.methods);
            var arguments = try arena.dupe(plan.ClassArgument, method.arguments);
            arguments[0].type_use.type_id = @fromBackingInt(999);
            methods[method_index].arguments = arguments;
            class.methods = methods;
            corrupted = true;
            break;
        }
        if (corrupted) break;
    }
    try std.testing.expect(corrupted);

    var broken = fixture.planned;
    broken.classes = classes;
    try std.testing.expectError(error.TypeIdOutOfBounds, verify(&broken));

    const property_classes = try arena.dupe(plan.Class, fixture.planned.classes);
    corrupted = false;
    for (property_classes) |*class| {
        for (class.properties, 0..) |property, property_index| {
            if (property.type_use == null) continue;
            var properties = try arena.dupe(plan.ClassProperty, class.properties);
            properties[property_index].type_use = .{ .type_id = @fromBackingInt(999) };
            class.properties = properties;
            corrupted = true;
            break;
        }
        if (corrupted) break;
    }
    try std.testing.expect(corrupted);
    var broken_property = fixture.planned;
    broken_property.classes = property_classes;
    try std.testing.expectError(error.TypeIdOutOfBounds, verify(&broken_property));

    var missing_builtins = fixture.planned;
    missing_builtins.builtins = fixture.planned.builtins[0..0];
    try std.testing.expectError(error.DeclarationMismatch, verify(&missing_builtins));
}

test "verify rejects mismatched enum facts and inherited ancestor indexes" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);

    const classes = try arena.dupe(plan.Class, fixture.planned.classes);
    var corrupted = false;
    for (classes) |*class| {
        for (class.methods, 0..) |method, method_index| {
            for (method.arguments, 0..) |argument, argument_index| {
                if (!argument.type_use.is_enum) continue;
                var methods = try arena.dupe(plan.ClassMethod, class.methods);
                var arguments = try arena.dupe(plan.ClassArgument, method.arguments);
                arguments[argument_index].type_use.bitfield_bits +%= 1;
                methods[method_index].arguments = arguments;
                class.methods = methods;
                corrupted = true;
                break;
            }
            if (corrupted) break;
        }
        if (corrupted) break;
    }
    try std.testing.expect(corrupted);
    var broken_enum = fixture.planned;
    broken_enum.classes = classes;
    try std.testing.expectError(error.TypeUseFactMismatch, verify(&broken_enum));

    const inherited_classes = try arena.dupe(plan.Class, fixture.planned.classes);
    corrupted = false;
    for (inherited_classes) |*class| {
        for (class.method_exposures, 0..) |exposure, exposure_index| {
            if (exposure.origin != .inherited) continue;
            var exposures = try arena.dupe(plan.ClassMethodExposure, class.method_exposures);
            exposures[exposure_index].ancestor_index = 99;
            class.method_exposures = exposures;
            corrupted = true;
            break;
        }
        if (corrupted) break;
    }
    try std.testing.expect(corrupted);
    var broken_ancestor = fixture.planned;
    broken_ancestor.classes = inherited_classes;
    try std.testing.expectError(error.AncestorIndexOutOfBounds, verify(&broken_ancestor));

    const return_classes = try arena.dupe(plan.Class, fixture.planned.classes);
    corrupted = false;
    for (return_classes) |*class| {
        if (class.method_exposures.len == 0) continue;
        const methods = try arena.alloc(plan.ClassMethod, class.methods.len + 1);
        @memcpy(methods[0..class.methods.len], class.methods);
        methods[class.methods.len] = model_plan_build.exposedMethod(fixture.planned.classes, class.method_exposures[0]);
        class.methods = methods;
        corrupted = true;
        break;
    }
    try std.testing.expect(corrupted);
    var broken_returns = fixture.planned;
    broken_returns.classes = return_classes;
    try std.testing.expectError(error.FactDisagreement, verify(&broken_returns));

    const materialized_virtuals = try arena.dupe(plan.Class, fixture.planned.classes);
    corrupted = false;
    for (materialized_virtuals) |*class| {
        if (class.virtual_exposures.len == 0) continue;
        const virtuals = try arena.alloc(plan.ClassVirtual, class.virtuals.len + 1);
        @memcpy(virtuals[0..class.virtuals.len], class.virtuals);
        virtuals[class.virtuals.len] = model_plan_build.exposedVirtual(fixture.planned.classes, class.virtual_exposures[0]);
        class.virtuals = virtuals;
        corrupted = true;
        break;
    }
    try std.testing.expect(corrupted);
    var broken_materialized_virtuals = fixture.planned;
    broken_materialized_virtuals.classes = materialized_virtuals;
    try std.testing.expectError(error.FactDisagreement, verify(&broken_materialized_virtuals));

    const signal_classes = try arena.dupe(plan.Class, fixture.planned.classes);
    corrupted = false;
    for (signal_classes) |*class| {
        if (class.signal_exposures.len == 0) continue;
        var exposures = try arena.dupe(plan.ClassSignalExposure, class.signal_exposures);
        exposures[0].is_object = !exposures[0].is_object;
        class.signal_exposures = exposures;
        corrupted = true;
        break;
    }
    try std.testing.expect(corrupted);
    var broken_signal = fixture.planned;
    broken_signal.classes = signal_classes;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_signal));

    corrupted = false;
    for (fixture.planned.classes) |class| {
        for (class.virtuals) |virtual| {
            try std.testing.expect(!virtual.required);
            corrupted = true;
        }
    }
    try std.testing.expect(corrupted);
}

test "verify rejects drifted default decisions and result initializers" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);
    try verify(&fixture.planned);

    const builtins = try arena.dupe(plan.Builtin, fixture.planned.builtins);
    var corrupted = false;
    for (builtins) |*builtin| {
        for (builtin.methods, 0..) |method, method_index| {
            for (method.arguments, 0..) |argument, argument_index| {
                const default = argument.default orelse continue;
                var methods = try arena.dupe(plan.Method, builtin.methods);
                var arguments = try arena.dupe(plan.Argument, method.arguments);
                arguments[argument_index].default = .{
                    .value = default.value,
                    .parsed = default.parsed,
                    .inline_default = !default.inline_default,
                    .needs_deinit = default.needs_deinit,
                    .empty_constructor = default.empty_constructor,
                };
                methods[method_index].arguments = arguments;
                builtin.methods = methods;
                corrupted = true;
                break;
            }
            if (corrupted) break;
        }
        if (corrupted) break;
    }
    try std.testing.expect(corrupted);
    var broken_inline = fixture.planned;
    broken_inline.builtins = builtins;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_inline));

    const stripped_builtins = try arena.dupe(plan.Builtin, fixture.planned.builtins);
    corrupted = false;
    for (stripped_builtins) |*builtin| {
        for (builtin.methods, 0..) |method, method_index| {
            for (method.arguments, 0..) |argument, argument_index| {
                const default = argument.default orelse continue;
                if (!default.inline_default) continue;
                var methods = try arena.dupe(plan.Method, builtin.methods);
                var arguments = try arena.dupe(plan.Argument, method.arguments);
                var stripped = default;
                stripped.parsed = null;
                arguments[argument_index].default = stripped;
                methods[method_index].arguments = arguments;
                builtin.methods = methods;
                corrupted = true;
                break;
            }
            if (corrupted) break;
        }
        if (corrupted) break;
    }
    try std.testing.expect(corrupted);
    var broken_facts = fixture.planned;
    broken_facts.builtins = stripped_builtins;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_facts));

    const deinit_classes = try arena.dupe(plan.Class, fixture.planned.classes);
    corrupted = false;
    for (deinit_classes) |*class| {
        for (class.methods, 0..) |method, method_index| {
            for (method.arguments, 0..) |argument, argument_index| {
                const default = argument.default orelse continue;
                if (default.needs_deinit) continue;
                var methods = try arena.dupe(plan.ClassMethod, class.methods);
                var arguments = try arena.dupe(plan.ClassArgument, method.arguments);
                arguments[argument_index].default.?.needs_deinit = true;
                methods[method_index].arguments = arguments;
                class.methods = methods;
                corrupted = true;
                break;
            }
            if (corrupted) break;
        }
        if (corrupted) break;
    }
    try std.testing.expect(corrupted);
    var broken_deinit = fixture.planned;
    broken_deinit.classes = deinit_classes;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_deinit));

    const empty_classes = try arena.dupe(plan.Class, fixture.planned.classes);
    corrupted = false;
    for (empty_classes) |*class| {
        for (class.methods, 0..) |method, method_index| {
            for (method.arguments, 0..) |argument, argument_index| {
                const default = argument.default orelse continue;
                if (!default.empty_constructor) continue;
                var methods = try arena.dupe(plan.ClassMethod, class.methods);
                var arguments = try arena.dupe(plan.ClassArgument, method.arguments);
                arguments[argument_index].default.?.empty_constructor = false;
                methods[method_index].arguments = arguments;
                class.methods = methods;
                corrupted = true;
                break;
            }
            if (corrupted) break;
        }
        if (corrupted) break;
    }
    try std.testing.expect(corrupted);
    var broken_empty = fixture.planned;
    broken_empty.classes = empty_classes;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_empty));

    const required_classes = try arena.dupe(plan.Class, fixture.planned.classes);
    corrupted = false;
    for (required_classes) |*class| {
        for (class.methods, 0..) |method, method_index| {
            for (method.arguments, 0..) |argument, argument_index| {
                if (argument.default != null) continue;
                var methods = try arena.dupe(plan.ClassMethod, class.methods);
                var arguments = try arena.dupe(plan.ClassArgument, method.arguments);
                arguments[argument_index].default = .{
                    .value = "",
                    .parsed = null,
                    .inline_default = false,
                    .needs_deinit = false,
                    .empty_constructor = false,
                };
                methods[method_index].arguments = arguments;
                class.methods = methods;
                corrupted = true;
                break;
            }
            if (corrupted) break;
        }
        if (corrupted) break;
    }
    try std.testing.expect(corrupted);
    var broken_required = fixture.planned;
    broken_required.classes = required_classes;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_required));

    const result_classes = try arena.dupe(plan.Class, fixture.planned.classes);
    corrupted = false;
    for (result_classes) |*class| {
        for (class.methods, 0..) |method, method_index| {
            if (method.returns.type_use.result_init != .init) continue;
            var methods = try arena.dupe(plan.ClassMethod, class.methods);

            const returns = try arena.create(plan.ClassReturn);
            returns.* = methods[method_index].returns.*;
            returns.type_use.result_init = .undefined;
            methods[method_index].returns = returns;
            class.methods = methods;
            corrupted = true;
            break;
        }
        if (corrupted) break;
    }
    try std.testing.expect(corrupted);
    var broken_result = fixture.planned;
    broken_result.classes = result_classes;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_result));

    const option_classes = try arena.dupe(plan.Class, fixture.planned.classes);
    corrupted = false;
    for (option_classes) |*class| {
        for (class.methods, 0..) |method, method_index| {
            if (method.options_name == null) continue;
            var methods = try arena.dupe(plan.ClassMethod, class.methods);
            methods[method_index].options_name = null;
            class.methods = methods;
            corrupted = true;
            break;
        }
        if (corrupted) break;
    }
    try std.testing.expect(corrupted);
    var broken_options = fixture.planned;
    broken_options.classes = option_classes;
    try std.testing.expectError(error.FactDisagreement, verify(&broken_options));

    const scalar_builtins = try arena.dupe(plan.Builtin, fixture.planned.builtins);
    corrupted = false;
    for (scalar_builtins) |*builtin| {
        for (builtin.methods, 0..) |method, method_index| {
            for (method.arguments, 0..) |argument, argument_index| {
                const default = argument.default orelse continue;
                const facts = default.parsed orelse continue;
                const scalar = switch (facts) {
                    .scalar => |value| value,
                    else => continue,
                };
                var methods = try arena.dupe(plan.Method, builtin.methods);
                var arguments = try arena.dupe(plan.Argument, method.arguments);
                var broken = default;
                broken.parsed = .{ .scalar = .{ .kind = scalar.kind, .spelling = "wrong" } };
                arguments[argument_index].default = broken;
                methods[method_index].arguments = arguments;
                builtin.methods = methods;
                corrupted = true;
                break;
            }
            if (corrupted) break;
        }
        if (corrupted) break;
    }
    try std.testing.expect(corrupted);
    var broken_scalar = fixture.planned;
    broken_scalar.builtins = scalar_builtins;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_scalar));

    const kind_builtins = try arena.dupe(plan.Builtin, fixture.planned.builtins);
    corrupted = false;
    for (kind_builtins) |*builtin| {
        for (builtin.methods, 0..) |method, method_index| {
            for (method.arguments, 0..) |argument, argument_index| {
                const default = argument.default orelse continue;
                const facts = default.parsed orelse continue;
                const string = switch (facts) {
                    .string => |value| value,
                    else => continue,
                };
                if (string.contents == null) continue;
                var methods = try arena.dupe(plan.Method, builtin.methods);
                var arguments = try arena.dupe(plan.Argument, method.arguments);
                var broken = default;
                broken.parsed = .{ .string = .{
                    .kind = if (string.kind == .string) .string_name else .string,
                    .contents = string.contents,
                } };
                arguments[argument_index].default = broken;
                methods[method_index].arguments = arguments;
                builtin.methods = methods;
                corrupted = true;
                break;
            }
            if (corrupted) break;
        }
        if (corrupted) break;
    }
    try std.testing.expect(corrupted);
    var broken_kind = fixture.planned;
    broken_kind.builtins = kind_builtins;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_kind));
}

test "verify rejects drifted planned inline default literals" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);
    try verify(&fixture.planned);

    const builtins = @constCast(fixture.planned.builtins);
    var corrupted = false;
    for (builtins) |*builtin| {
        for (@constCast(builtin.methods)) |*method| {
            for (@constCast(method.arguments)) |*argument| {
                const default = argument.default orelse continue;
                if (default.inline_zig == null) continue;
                if (argument.default) |*planned| planned.inline_zig = null;
                corrupted = true;
                break;
            }
            if (corrupted) break;
        }
        if (corrupted) break;
    }
    try std.testing.expect(corrupted);
    try std.testing.expectError(error.EmptyFact, verify(&fixture.planned));

    const class_fixture = try buildVerifyTestPlan(arena);
    try verify(&class_fixture.planned);
    const classes = @constCast(class_fixture.planned.classes);
    corrupted = false;
    for (classes) |*class| {
        for (@constCast(class.methods)) |*method| {
            for (@constCast(method.arguments)) |*argument| {
                const default = argument.default orelse continue;
                if (default.inline_default) continue;
                if (argument.default) |*planned| planned.inline_zig = "0";
                corrupted = true;
                break;
            }
            if (corrupted) break;
        }
        if (corrupted) break;
    }
    try std.testing.expect(corrupted);
    try std.testing.expectError(error.FactDisagreement, verify(&class_fixture.planned));
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const abi = @import("../model/abi.zig");
const builtin_catalog = @import("../model/builtin_catalog.zig");
const declaration = @import("../model/decl.zig");
const defaults = @import("../model/defaults.zig");
const docs = @import("../emit/docs.zig");
const lowered = @import("../model/lowered.zig");
const model = @import("../model/Api.zig");
const names = @import("../model/names.zig");
const model_plan_build = @import("../model/plan_build.zig");
const type_resolver = @import("../model/types/resolver.zig");

const Api = model.Api;
const Schema = model.Schema;
const TypePool = @import("../model/types/pool.zig").TypePool;
const Options = @import("../bindgen/Options.zig");

const plan = @import("../model/plan.zig");

const plan_build = @import("../bindgen/plan/build.zig");
const build = plan_build.build;
const template_mod = @import("../bindgen/templates.zig");
const verify = @import("../bindgen/plan/verify.zig").verify;
