const VerifyTestPlan = struct {
    api: Api,
    planned: Plan,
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

    try verify(&fixture.planned, &fixture.api, fixture.io, fixture.options, &fixture.templates);
}

test "verify rejects drifted class documentation and paths" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);
    try verify(&fixture.planned, &fixture.api, fixture.io, fixture.options, &fixture.templates);

    const classes = try arena.dupe(Class, fixture.planned.classes);
    var object_index: ?usize = null;
    for (classes, 0..) |class, index| {
        if (std.mem.eql(u8, class.name, "Object")) object_index = index;
    }
    const index = object_index orelse return error.MissingClass;
    try std.testing.expect(classes[index].docs.brief != null);
    try std.testing.expectEqualStrings("classes/core/object.zig", classes[index].path);

    const drifted_docs = try arena.dupe(Class, classes);
    drifted_docs[index].docs.brief = "Drifted brief.";
    var broken_docs = fixture.planned;
    broken_docs.classes = drifted_docs;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_docs, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const drifted_description = try arena.dupe(Class, classes);
    drifted_description[index].docs.description = null;
    var broken_description = fixture.planned;
    broken_description.classes = drifted_description;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_description, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const drifted_path = try arena.dupe(Class, classes);
    drifted_path[index].path = "classes/core/drifted.zig";
    var broken_path = fixture.planned;
    broken_path.classes = drifted_path;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_path, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const drifted_custom_path = try arena.dupe(Class, classes);
    drifted_custom_path[index].custom_path = "custom/core/object.zig";
    var broken_custom_path = fixture.planned;
    broken_custom_path.classes = drifted_custom_path;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_custom_path, &fixture.api, fixture.io, fixture.options, &fixture.templates));
}

test "verify rejects drifted class shell facts and imports" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);
    try verify(&fixture.planned, &fixture.api, fixture.io, fixture.options, &fixture.templates);

    const classes = try arena.dupe(Class, fixture.planned.classes);
    var node_index: ?usize = null;
    for (classes, 0..) |class, index| {
        if (std.mem.eql(u8, class.name, "Node")) node_index = index;
    }
    const index = node_index orelse return error.MissingClass;
    try std.testing.expectEqual(@as(usize, 1), classes[index].ancestors.len);

    const drifted_alias = try arena.dupe(Class, classes);
    drifted_alias[index].zig_class_name = "Drifted";
    var broken_alias = fixture.planned;
    broken_alias.classes = drifted_alias;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_alias, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const drifted_prefix = try arena.dupe(Class, classes);
    drifted_prefix[index].root_prefix = "./";
    var broken_prefix = fixture.planned;
    broken_prefix.classes = drifted_prefix;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_prefix, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const drifted_ancestry = try arena.dupe(Class, classes);
    drifted_ancestry[index].template_ancestry = &.{};
    var broken_ancestry = fixture.planned;
    broken_ancestry.classes = drifted_ancestry;
    broken_ancestry.declarations = try declaration.buildList(arena, Declaration, .{
        .builtin = broken_ancestry.builtins,
        .class = broken_ancestry.classes,
        .global_constant = broken_ancestry.globals.constants,
        .global_enum = broken_ancestry.globals.enums,
        .native_structure = broken_ancestry.native_structures,
        .singleton = broken_ancestry.singletons,
        .utility_function = broken_ancestry.utility_functions,
    });
    try std.testing.expectError(error.FactDisagreement, verify(&broken_ancestry, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const drifted_ancestor_paths = try arena.dupe(Class, classes);
    drifted_ancestor_paths[index].ancestor_custom_paths = &.{};
    var broken_ancestor_paths = fixture.planned;
    broken_ancestor_paths.classes = drifted_ancestor_paths;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_ancestor_paths, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const drifted_api_methods = try arena.dupe(Class, classes);
    drifted_api_methods[index].api_method_names = &.{};
    var broken_api_methods = fixture.planned;
    broken_api_methods.classes = drifted_api_methods;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_api_methods, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const drifted_reserved = try arena.dupe(Class, classes);
    drifted_reserved[index].reserved_method_names = &.{};
    var broken_reserved = fixture.planned;
    broken_reserved.classes = drifted_reserved;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_reserved, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const drifted_imports = try arena.dupe(Class, classes);
    drifted_imports[index].imports.entries = &.{.{ .name = "Ghost", .zig_name = "Ghost", .path = "ghost.zig" }};
    var broken_imports = fixture.planned;
    broken_imports.classes = drifted_imports;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_imports, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const drifted_native = try arena.dupe(Class, classes);
    drifted_native[index].imports.native = true;
    var broken_native = fixture.planned;
    broken_native.classes = drifted_native;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_native, &fixture.api, fixture.io, fixture.options, &fixture.templates));
}

test "declarations tag every planned surface in emission order" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const fixture = try buildVerifyTestPlan(arena_state.allocator());
    const planned = &fixture.planned;
    try verify(planned, &fixture.api, fixture.io, fixture.options, &fixture.templates);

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
    try verify(&fixture.planned, &fixture.api, fixture.io, fixture.options, &fixture.templates);
    try std.testing.expect(fixture.planned.builtins.len >= 2);

    var missing = fixture.planned;
    missing.declarations = fixture.planned.declarations[0 .. fixture.planned.declarations.len - 1];
    try std.testing.expectError(error.PlanCoverageMismatch, verify(&missing, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const repeated = try arena.dupe(Declaration, fixture.planned.declarations);
    repeated[1] = repeated[0];
    var duplicated = fixture.planned;
    duplicated.declarations = repeated;
    try std.testing.expectError(error.DeclarationMismatch, verify(&duplicated, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const reordered = try arena.dupe(Declaration, fixture.planned.declarations);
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
    try std.testing.expectError(error.DeclarationMismatch, verify(&drifted, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const enums = try arena.dupe(GlobalEnum, fixture.planned.globals.enums);
    std.mem.swap(GlobalEnum, &enums[0], &enums[1]);
    var drifted_globals = fixture.planned;
    drifted_globals.globals.enums = enums;
    try std.testing.expectError(error.PlanInvariant, verify(&drifted_globals, &fixture.api, fixture.io, fixture.options, &fixture.templates));
}

test "verify rejects out-of-bounds type ids and coverage gaps" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);
    try verify(&fixture.planned, &fixture.api, fixture.io, fixture.options, &fixture.templates);

    const classes = try arena.dupe(Class, fixture.planned.classes);
    var corrupted = false;
    for (classes) |*class| {
        for (class.methods, 0..) |method, method_index| {
            if (method.arguments.len == 0) continue;
            var methods = try arena.dupe(ClassMethod, class.methods);
            var arguments = try arena.dupe(ClassArgument, method.arguments);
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
    try std.testing.expectError(error.TypeIdOutOfBounds, verify(&broken, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const property_classes = try arena.dupe(Class, fixture.planned.classes);
    corrupted = false;
    for (property_classes) |*class| {
        for (class.properties, 0..) |property, property_index| {
            if (property.type_use == null) continue;
            var properties = try arena.dupe(ClassProperty, class.properties);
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
    try std.testing.expectError(error.TypeIdOutOfBounds, verify(&broken_property, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    var missing_builtins = fixture.planned;
    missing_builtins.builtins = fixture.planned.builtins[0..0];
    try std.testing.expectError(error.PlanCoverageMismatch, verify(&missing_builtins, &fixture.api, fixture.io, fixture.options, &fixture.templates));
}

test "verify rejects mismatched enum facts and inherited ancestor indexes" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);

    const classes = try arena.dupe(Class, fixture.planned.classes);
    var corrupted = false;
    for (classes) |*class| {
        for (class.methods, 0..) |method, method_index| {
            for (method.arguments, 0..) |argument, argument_index| {
                if (!argument.type_use.is_enum) continue;
                var methods = try arena.dupe(ClassMethod, class.methods);
                var arguments = try arena.dupe(ClassArgument, method.arguments);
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
    try std.testing.expectError(error.TypeUseFactMismatch, verify(&broken_enum, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const inherited_classes = try arena.dupe(Class, fixture.planned.classes);
    corrupted = false;
    for (inherited_classes) |*class| {
        for (class.method_exposures, 0..) |exposure, exposure_index| {
            if (exposure.origin != .inherited) continue;
            var exposures = try arena.dupe(ClassMethodExposure, class.method_exposures);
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
    try std.testing.expectError(error.AncestorIndexOutOfBounds, verify(&broken_ancestor, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const return_classes = try arena.dupe(Class, fixture.planned.classes);
    corrupted = false;
    for (return_classes) |*class| {
        if (class.method_exposures.len == 0) continue;
        const methods = try arena.alloc(ClassMethod, class.methods.len + 1);
        @memcpy(methods[0..class.methods.len], class.methods);
        methods[class.methods.len] = exposedMethod(fixture.planned.classes, class.method_exposures[0]);
        class.methods = methods;
        corrupted = true;
        break;
    }
    try std.testing.expect(corrupted);
    var broken_returns = fixture.planned;
    broken_returns.classes = return_classes;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_returns, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const materialized_virtuals = try arena.dupe(Class, fixture.planned.classes);
    corrupted = false;
    for (materialized_virtuals) |*class| {
        if (class.virtual_exposures.len == 0) continue;
        const virtuals = try arena.alloc(ClassVirtual, class.virtuals.len + 1);
        @memcpy(virtuals[0..class.virtuals.len], class.virtuals);
        virtuals[class.virtuals.len] = exposedVirtual(fixture.planned.classes, class.virtual_exposures[0]);
        class.virtuals = virtuals;
        corrupted = true;
        break;
    }
    try std.testing.expect(corrupted);
    var broken_materialized_virtuals = fixture.planned;
    broken_materialized_virtuals.classes = materialized_virtuals;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_materialized_virtuals, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const signal_classes = try arena.dupe(Class, fixture.planned.classes);
    corrupted = false;
    for (signal_classes) |*class| {
        if (class.signal_exposures.len == 0) continue;
        var exposures = try arena.dupe(ClassSignalExposure, class.signal_exposures);
        exposures[0].is_object = !exposures[0].is_object;
        class.signal_exposures = exposures;
        corrupted = true;
        break;
    }
    try std.testing.expect(corrupted);
    var broken_signal = fixture.planned;
    broken_signal.classes = signal_classes;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_signal, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const virtual_classes = try arena.dupe(Class, fixture.planned.classes);
    corrupted = false;
    for (virtual_classes) |*class| {
        if (class.virtuals.len == 0) continue;
        var planned_virtuals = try arena.dupe(ClassVirtual, class.virtuals);
        planned_virtuals[0].required = !planned_virtuals[0].required;
        class.virtuals = planned_virtuals;
        corrupted = true;
        break;
    }
    try std.testing.expect(corrupted);
    var broken_virtual = fixture.planned;
    broken_virtual.classes = virtual_classes;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_virtual, &fixture.api, fixture.io, fixture.options, &fixture.templates));
}

test "verify rejects drifted default decisions and result initializers" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);
    try verify(&fixture.planned, &fixture.api, fixture.io, fixture.options, &fixture.templates);

    const builtins = try arena.dupe(Builtin, fixture.planned.builtins);
    var corrupted = false;
    for (builtins) |*builtin| {
        for (builtin.methods, 0..) |method, method_index| {
            for (method.arguments, 0..) |argument, argument_index| {
                const default = argument.default orelse continue;
                var methods = try arena.dupe(Method, builtin.methods);
                var arguments = try arena.dupe(Argument, method.arguments);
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
    try std.testing.expectError(error.PlanInvariant, verify(&broken_inline, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const stripped_builtins = try arena.dupe(Builtin, fixture.planned.builtins);
    corrupted = false;
    for (stripped_builtins) |*builtin| {
        for (builtin.methods, 0..) |method, method_index| {
            for (method.arguments, 0..) |argument, argument_index| {
                const default = argument.default orelse continue;
                if (!default.inline_default) continue;
                var methods = try arena.dupe(Method, builtin.methods);
                var arguments = try arena.dupe(Argument, method.arguments);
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
    try std.testing.expectError(error.PlanInvariant, verify(&broken_facts, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const deinit_classes = try arena.dupe(Class, fixture.planned.classes);
    corrupted = false;
    for (deinit_classes) |*class| {
        for (class.methods, 0..) |method, method_index| {
            for (method.arguments, 0..) |argument, argument_index| {
                const default = argument.default orelse continue;
                if (default.needs_deinit) continue;
                var methods = try arena.dupe(ClassMethod, class.methods);
                var arguments = try arena.dupe(ClassArgument, method.arguments);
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
    try std.testing.expectError(error.PlanInvariant, verify(&broken_deinit, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const empty_classes = try arena.dupe(Class, fixture.planned.classes);
    corrupted = false;
    for (empty_classes) |*class| {
        for (class.methods, 0..) |method, method_index| {
            for (method.arguments, 0..) |argument, argument_index| {
                const default = argument.default orelse continue;
                if (!default.empty_constructor) continue;
                var methods = try arena.dupe(ClassMethod, class.methods);
                var arguments = try arena.dupe(ClassArgument, method.arguments);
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
    try std.testing.expectError(error.PlanInvariant, verify(&broken_empty, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const required_classes = try arena.dupe(Class, fixture.planned.classes);
    corrupted = false;
    for (required_classes) |*class| {
        for (class.methods, 0..) |method, method_index| {
            for (method.arguments, 0..) |argument, argument_index| {
                if (argument.default != null) continue;
                var methods = try arena.dupe(ClassMethod, class.methods);
                var arguments = try arena.dupe(ClassArgument, method.arguments);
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
    try std.testing.expectError(error.PlanInvariant, verify(&broken_required, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const result_classes = try arena.dupe(Class, fixture.planned.classes);
    corrupted = false;
    for (result_classes) |*class| {
        for (class.methods, 0..) |method, method_index| {
            if (method.returns.type_use.result_init != .init) continue;
            var methods = try arena.dupe(ClassMethod, class.methods);

            const returns = try arena.create(ClassReturn);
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
    try std.testing.expectError(error.PlanInvariant, verify(&broken_result, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const option_classes = try arena.dupe(Class, fixture.planned.classes);
    corrupted = false;
    for (option_classes) |*class| {
        for (class.methods, 0..) |method, method_index| {
            if (!method.has_options) continue;
            var methods = try arena.dupe(ClassMethod, class.methods);
            methods[method_index].has_options = false;
            class.methods = methods;
            corrupted = true;
            break;
        }
        if (corrupted) break;
    }
    try std.testing.expect(corrupted);
    var broken_options = fixture.planned;
    broken_options.classes = option_classes;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_options, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const scalar_builtins = try arena.dupe(Builtin, fixture.planned.builtins);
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
                var methods = try arena.dupe(Method, builtin.methods);
                var arguments = try arena.dupe(Argument, method.arguments);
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
    try std.testing.expectError(error.PlanInvariant, verify(&broken_scalar, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const kind_builtins = try arena.dupe(Builtin, fixture.planned.builtins);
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
                var methods = try arena.dupe(Method, builtin.methods);
                var arguments = try arena.dupe(Argument, method.arguments);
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
    try std.testing.expectError(error.PlanInvariant, verify(&broken_kind, &fixture.api, fixture.io, fixture.options, &fixture.templates));
}

test "verify rejects drifted planned inline default literals" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);
    try verify(&fixture.planned, &fixture.api, fixture.io, fixture.options, &fixture.templates);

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
    try std.testing.expectError(error.EmptyFact, verify(&fixture.planned, &fixture.api, fixture.io, fixture.options, &fixture.templates));

    const class_fixture = try buildVerifyTestPlan(arena);
    try verify(&class_fixture.planned, &class_fixture.api, class_fixture.io, class_fixture.options, &class_fixture.templates);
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
    try std.testing.expectError(error.FactDisagreement, verify(&class_fixture.planned, &class_fixture.api, class_fixture.io, class_fixture.options, &class_fixture.templates));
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
const shared_verify = @import("../model/verify/plan.zig");
const type_resolver = @import("../model/types/resolver.zig");

const Api = model.Api;
const Schema = model.Schema;
const TypePool = @import("../model/types/pool.zig").TypePool;
const Options = @import("../bindgen/Options.zig");

const plan_mod = @import("../bindgen/plan.zig");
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

const plan_build = @import("../bindgen/plan/build.zig");
const build = plan_build.build;
const template_mod = @import("../bindgen/templates.zig");
const verify = @import("../bindgen/plan/verify.zig").verify;
