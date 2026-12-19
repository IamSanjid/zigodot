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
    \\      { "name": "String", "size": 8 },
    \\      { "name": "Vector2", "size": 8 }
    \\    ] }
    \\  ],
    \\  "builtin_class_member_offsets": [
    \\    { "build_configuration": "float_64", "classes": [] }
    \\  ],
    \\  "builtin_classes": [
    \\    { "name": "String" },
    \\    { "name": "Vector2", "members": [{ "name": "x", "type": "float" }] }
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
    \\        { "name": "_init", "is_virtual": true, "hash": 2 }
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
    \\            { "name": "p_mask", "type": "bitfield::MouseButtonMask" }
    \\          ]
    \\        },
    \\        { "name": "get_parent", "is_const": true, "hash": 3, "return_value": { "type": "Node" } },
    \\        { "name": "create_resource", "hash": 4, "return_value": { "type": "Resource" } },
    \\        {
    \\          "name": "load",
    \\          "hash": 5,
    \\          "return_value": { "type": "void" },
    \\          "arguments": [
    \\            { "name": "p_priority", "type": "int", "default_value": "0" },
    \\            { "name": "p_path", "type": "String", "default_value": "&\"\"" }
    \\          ]
    \\        },
    \\        { "name": "_process", "is_virtual": true, "hash": 7, "arguments": [{ "name": "p_delta", "type": "float" }] }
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
    \\  "native_structures": [
    \\    { "name": "AudioFrame", "format": "float left;float right" },
    \\    { "name": "CaretInfo", "format": "int32_t value" }
    \\  ],
    \\  "singletons": [{ "name": "Engine", "type": "Engine" }],
    \\  "utility_functions": [
    \\    {
    \\      "name": "sin",
    \\      "return_type": "float",
    \\      "category": "math",
    \\      "hash": 6,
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
    const parsed = try Schema.parse(arena, verifyTestSource());
    const catalog = try builtin_catalog.collect(arena, parsed.value, .float_64);
    const api = try Api.init(arena, parsed.value, .float_64, catalog);
    const options: Options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = .float_64 },
        .output_dir = "out",
    };
    const io = std.testing.io;
    const templates = try template_mod.load(arena, io, Options.default_custom_root);
    return .{
        .api = api,
        .planned = try build(arena, io, api, options, &templates),
        .io = io,
        .options = options,
        .templates = templates,
    };
}

fn findClassIndex(classes: []const plan.Class, name: []const u8) ?usize {
    for (classes, 0..) |class, index| {
        if (std.mem.eql(u8, class.name, name)) return index;
    }
    return null;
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
    const index = findClassIndex(classes, "Object") orelse return error.MissingClass;
    try std.testing.expectEqualStrings("Base object.", classes[index].docs.brief.?);
    try std.testing.expectEqualStrings("Every engine object derives from it.", classes[index].docs.description.?);
    try std.testing.expectEqualStrings("classes/core/object.zig", classes[index].path);
    try std.testing.expectEqualStrings("classes/core/object.zig", classes[index].custom_path);
    try std.testing.expectEqualStrings("classes.core.Object", classes[index].binding_path);
}

test "built class shell facts and imports match the source" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);
    try verify(&fixture.planned);

    const classes = try arena.dupe(plan.Class, fixture.planned.classes);
    const index = findClassIndex(classes, "Node") orelse return error.MissingClass;
    try std.testing.expectEqualStrings("../../", classes[index].root_prefix);
    try std.testing.expectEqualStrings("Node", classes[index].zig_class_name);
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

test "verify rejects drifted native structures" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);
    try verify(&fixture.planned);
    try std.testing.expect(fixture.planned.native_structures.len >= 2);

    const keep = fixture.planned.native_structures.len - 1;
    var missing = fixture.planned;
    missing.native_structures = fixture.planned.native_structures[0..keep];
    try std.testing.expectError(error.DeclarationMismatch, verify(&missing));

    try std.testing.expectEqual(@as(usize, 2), fixture.planned.native_structures.len);
    try std.testing.expectEqualStrings("AudioFrame", fixture.planned.native_structures[0].name);
    try std.testing.expectEqual(@as(usize, 2), fixture.planned.native_structures[0].members.len);
    try std.testing.expectEqualStrings("left", fixture.planned.native_structures[0].members[0].name);
    try std.testing.expectEqualStrings("f32", fixture.planned.native_structures[0].members[0].zig);
    try std.testing.expectEqualStrings("f32", switch (fixture.planned.native_structures[0].members[0].type) {
        .primitive => |spelling| spelling,
        else => return error.MissingPrimitive,
    });
    try std.testing.expectEqualStrings("right", fixture.planned.native_structures[0].members[1].name);
    try std.testing.expectEqualStrings("CaretInfo", fixture.planned.native_structures[1].name);
    try std.testing.expectEqualStrings("value", fixture.planned.native_structures[1].members[0].name);
    try std.testing.expectEqualStrings("i32", fixture.planned.native_structures[1].members[0].zig);
    try std.testing.expectEqualStrings("i32", switch (fixture.planned.native_structures[1].members[0].type) {
        .primitive => |spelling| spelling,
        else => return error.MissingPrimitive,
    });

    var declaration_index: ?usize = null;
    for (fixture.planned.declarations, 0..) |entry, entry_index| {
        if (std.meta.activeTag(entry) == .native_structure) {
            declaration_index = entry_index;
            break;
        }
    }
    const native_declaration = declaration_index orelse return error.MissingNativeDeclaration;
    const declarations = try arena.dupe(plan.Declaration, fixture.planned.declarations);
    declarations[native_declaration] = .{
        .native_structure = &fixture.planned.native_structures[1],
    };
    var stale = fixture.planned;
    stale.declarations = declarations;
    try std.testing.expectError(error.DeclarationMismatch, verify(&stale));
}

test "verify rejects out-of-bounds type ids and coverage gaps" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);
    try verify(&fixture.planned);

    const node_index = findClassIndex(fixture.planned.classes, "Node") orelse return error.MissingNode;
    var classes = try arena.dupe(plan.Class, fixture.planned.classes);
    var methods = try arena.dupe(plan.ClassMethod, classes[node_index].methods);
    var arguments = try arena.dupe(plan.ClassArgument, methods[0].arguments);
    arguments[0].type_use.type_id = @fromBackingInt(999);
    methods[0].arguments = arguments;
    classes[node_index].methods = methods;

    var broken = fixture.planned;
    broken.classes = classes;
    try std.testing.expectError(error.TypeIdOutOfBounds, verify(&broken));

    var property_classes = try arena.dupe(plan.Class, fixture.planned.classes);
    const property_node_index = findClassIndex(property_classes, "Node") orelse return error.MissingNode;
    const properties = try arena.dupe(plan.ClassProperty, property_classes[property_node_index].properties);
    var property_corrupted = false;
    for (properties) |*property| {
        if (property.type_use == null) continue;
        property.type_use.?.type_id = @fromBackingInt(999);
        property_corrupted = true;
        break;
    }
    try std.testing.expect(property_corrupted);
    property_classes[property_node_index].properties = properties;
    var broken_property = fixture.planned;
    broken_property.classes = property_classes;
    try std.testing.expectError(error.TypeIdOutOfBounds, verify(&broken_property));

    var missing_utilities = fixture.planned;
    missing_utilities.utility_functions = fixture.planned.utility_functions[0..0];
    try std.testing.expectError(error.DeclarationMismatch, verify(&missing_utilities));
}

test "verify rejects mismatched enum facts and inherited ancestor indexes" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);

    const node_index = findClassIndex(fixture.planned.classes, "Node") orelse return error.MissingNode;
    var classes = try arena.dupe(plan.Class, fixture.planned.classes);
    var methods = try arena.dupe(plan.ClassMethod, classes[node_index].methods);
    var arguments = try arena.dupe(plan.ClassArgument, methods[0].arguments);
    arguments[0].type_use.bitfield_bits +%= 1;
    methods[0].arguments = arguments;
    classes[node_index].methods = methods;
    var broken_enum = fixture.planned;
    broken_enum.classes = classes;
    try std.testing.expectError(error.TypeUseFactMismatch, verify(&broken_enum));

    var inherited_classes = try arena.dupe(plan.Class, fixture.planned.classes);
    const inherited_exposures = try arena.dupe(
        plan.ClassMethodExposure,
        inherited_classes[node_index].method_exposures,
    );
    var corrupted = false;
    for (inherited_exposures) |*exposure| {
        if (exposure.origin != .inherited) continue;
        exposure.ancestor_index = 99;
        corrupted = true;
        break;
    }
    try std.testing.expect(corrupted);
    inherited_classes[node_index].method_exposures = inherited_exposures;
    var broken_ancestor = fixture.planned;
    broken_ancestor.classes = inherited_classes;
    try std.testing.expectError(error.AncestorIndexOutOfBounds, verify(&broken_ancestor));

    var return_classes = try arena.dupe(plan.Class, fixture.planned.classes);
    const return_methods = try arena.alloc(plan.ClassMethod, return_classes[node_index].methods.len + 1);
    @memcpy(return_methods[0..return_classes[node_index].methods.len], return_classes[node_index].methods);
    const return_corrupted = return_classes[node_index].method_exposures.len != 0;
    try std.testing.expect(return_corrupted);
    return_methods[return_classes[node_index].methods.len] = model_plan_build.exposedMethod(
        fixture.planned.classes,
        return_classes[node_index].method_exposures[0],
    );
    return_classes[node_index].methods = return_methods;
    var broken_returns = fixture.planned;
    broken_returns.classes = return_classes;
    try std.testing.expectError(error.FactDisagreement, verify(&broken_returns));

    var materialized_classes = try arena.dupe(plan.Class, fixture.planned.classes);
    const materialized = try arena.alloc(
        plan.ClassVirtual,
        materialized_classes[node_index].virtuals.len + 1,
    );
    @memcpy(
        materialized[0..materialized_classes[node_index].virtuals.len],
        materialized_classes[node_index].virtuals,
    );
    const virtual_materialized = materialized_classes[node_index].virtual_exposures.len != 0;
    try std.testing.expect(virtual_materialized);
    materialized[materialized_classes[node_index].virtuals.len] = model_plan_build.exposedVirtual(
        fixture.planned.classes,
        materialized_classes[node_index].virtual_exposures[0],
    );
    materialized_classes[node_index].virtuals = materialized;
    var broken_materialized = fixture.planned;
    broken_materialized.classes = materialized_classes;
    try std.testing.expectError(error.FactDisagreement, verify(&broken_materialized));
}

test "built ref_class facts match the source and inline_zig is verified" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);

    const node_index = findClassIndex(fixture.planned.classes, "Node") orelse return error.MissingNode;
    var saw_refcounted = false;
    var saw_plain = false;
    for (fixture.planned.classes[node_index].methods) |method| {
        if (std.mem.eql(u8, method.name, "create_resource")) {
            try std.testing.expectEqualStrings("Resource", method.returns.ref_class orelse return error.MissingRefClass);
            try std.testing.expect(method.returns.is_refcounted_class);
            saw_refcounted = true;
        }
        if (std.mem.eql(u8, method.name, "get_parent")) {
            try std.testing.expect(method.returns.ref_class == null);
            try std.testing.expect(!method.returns.is_refcounted_class);
            saw_plain = true;
        }
    }
    try std.testing.expect(saw_refcounted and saw_plain);

    var option_classes = try arena.dupe(plan.Class, fixture.planned.classes);
    const option_methods = try arena.dupe(plan.ClassMethod, option_classes[node_index].methods);
    var inline_zig_corrupted = false;
    for (option_methods) |*method| {
        const options = method.options orelse continue;
        var fields = try arena.dupe(plan.OptionField, options.fields);
        if (fields[0].inline_zig == null) continue;
        fields[0].inline_zig = null;
        method.options.?.fields = fields;
        inline_zig_corrupted = true;
        break;
    }
    try std.testing.expect(inline_zig_corrupted);
    option_classes[node_index].methods = option_methods;
    var broken_default = fixture.planned;
    broken_default.classes = option_classes;
    try std.testing.expectError(error.EmptyFact, verify(&broken_default));
}

test "verify rejects options_name without an options struct" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);
    try verify(&fixture.planned);

    const node_index = findClassIndex(fixture.planned.classes, "Node") orelse return error.MissingNode;
    var classes = try arena.dupe(plan.Class, fixture.planned.classes);
    const methods = try arena.dupe(plan.ClassMethod, classes[node_index].methods);
    var corrupted = false;
    for (methods) |*method| {
        if (method.options != null or method.options_name != null) continue;
        if (method.is_virtual or method.is_vararg) continue;
        if (plan.classArgumentsHaveDefault(method.arguments)) continue;
        method.options_name = try names.methodOptionsName(arena, method.name);
        corrupted = true;
        break;
    }
    try std.testing.expect(corrupted);
    classes[node_index].methods = methods;
    var broken_options_name = fixture.planned;
    broken_options_name.classes = classes;
    try std.testing.expectError(error.FactDisagreement, verify(&broken_options_name));
}

test "verify rejects corrupted default facts" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);
    try verify(&fixture.planned);

    const node_index = findClassIndex(fixture.planned.classes, "Node") orelse return error.MissingNode;

    var spelling_classes = try arena.dupe(plan.Class, fixture.planned.classes);
    const spelling_methods = try arena.dupe(plan.ClassMethod, spelling_classes[node_index].methods);
    var scalar_corrupted = false;
    for (spelling_methods) |*method| {
        const options = method.options orelse continue;
        var fields = try arena.dupe(plan.OptionField, options.fields);
        for (fields, 0..) |*field, field_index| {
            const facts = field.parsed orelse continue;
            const scalar = switch (facts) {
                .scalar => |value| value,
                else => continue,
            };
            fields[field_index].parsed = .{ .scalar = .{
                .kind = scalar.kind,
                .spelling = "wrong",
            } };
            scalar_corrupted = true;
            break;
        }
        if (!scalar_corrupted) continue;
        method.options.?.fields = fields;
        break;
    }
    try std.testing.expect(scalar_corrupted);
    spelling_classes[node_index].methods = spelling_methods;
    var broken_spelling = fixture.planned;
    broken_spelling.classes = spelling_classes;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_spelling));

    var kind_classes = try arena.dupe(plan.Class, fixture.planned.classes);
    const kind_methods = try arena.dupe(plan.ClassMethod, kind_classes[node_index].methods);
    var string_corrupted = false;
    for (kind_methods) |*method| {
        const options = method.options orelse continue;
        var fields = try arena.dupe(plan.OptionField, options.fields);
        for (fields, 0..) |*field, field_index| {
            const facts = field.parsed orelse continue;
            const string = switch (facts) {
                .string => |value| value,
                else => continue,
            };
            if (string.contents == null) continue;
            fields[field_index].parsed = .{ .string = .{
                .kind = if (string.kind == .string) .string_name else .string,
                .contents = string.contents,
            } };
            string_corrupted = true;
            break;
        }
        if (!string_corrupted) continue;
        method.options.?.fields = fields;
        break;
    }
    try std.testing.expect(string_corrupted);
    kind_classes[node_index].methods = kind_methods;
    var broken_kind = fixture.planned;
    broken_kind.classes = kind_classes;
    try std.testing.expectError(error.PlanInvariant, verify(&broken_kind));
}

test "built virtual tables match the source" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);
    try verify(&fixture.planned);

    const node_index = findClassIndex(fixture.planned.classes, "Node") orelse return error.MissingNode;
    const virtuals = fixture.planned.classes[node_index].virtuals;
    try std.testing.expectEqual(@as(usize, 1), virtuals.len);
    try std.testing.expectEqualStrings("_process", virtuals[0].name);
    try std.testing.expect(!virtuals[0].required);
    try std.testing.expectEqualStrings("_process", virtuals[0].zig_name);
    try std.testing.expectEqualStrings("void", virtuals[0].return_raw);
    try std.testing.expectEqual(@as(u32, 7), virtuals[0].hash);
}

test "verify rejects signal argument without its scalar fact" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const fixture = try buildVerifyTestPlan(arena);
    try verify(&fixture.planned);

    const node_index = findClassIndex(fixture.planned.classes, "Node") orelse return error.MissingNode;
    var classes = try arena.dupe(plan.Class, fixture.planned.classes);
    const signals = try arena.dupe(plan.ClassSignal, classes[node_index].signals);
    var corrupted = false;
    for (signals) |*signal| {
        if (!std.mem.eql(u8, signal.name, "ready")) continue;
        const arguments = try arena.dupe(plan.ClassSignalArgument, signal.arguments);
        for (arguments) |*argument| {
            if (!std.mem.eql(u8, argument.name, "p_id")) continue;
            try std.testing.expect(argument.type_use.scalar != null);
            argument.type_use.scalar = null;
            corrupted = true;
        }
        signal.arguments = arguments;
    }
    try std.testing.expect(corrupted);
    classes[node_index].signals = signals;
    var broken_signal = fixture.planned;
    broken_signal.classes = classes;
    try std.testing.expectError(error.PrimitiveTypeUseMismatch, verify(&broken_signal));
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const model = @import("../model/Api.zig");
const Api = model.Api;
const Schema = model.Schema;
const builtin_catalog = @import("../model/builtin_catalog.zig");
const declaration = @import("../model/decl.zig");
const defaults = @import("../model/defaults.zig");
const docs = @import("../emit/docs.zig");
const lowered = @import("../model/lowered.zig");
const names = @import("../model/names.zig");
const model_plan_build = @import("../model/plan_build.zig");
const type_resolver = @import("../model/types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const TypePool = @import("../model/types/pool.zig").TypePool;
const Options = @import("../codegen/Options.zig");

const plan = @import("../model/plan.zig");

const plan_build = @import("../codegen/plan/build.zig");
const build = plan_build.build;
const template_mod = @import("../codegen/templates.zig");
const plan_verify_mod = @import("../codegen/plan/verify.zig");
const verify = plan_verify_mod.verify;
