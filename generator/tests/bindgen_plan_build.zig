test "inherited wrapper exposure is a compact ref, not a method entry" {
    try std.testing.expect(@sizeOf(ClassMethodExposure) < @sizeOf(ClassMethod));
    std.debug.print(
        "bindgen class method entry = {d} bytes, inherited exposure = {d} bytes\n",
        .{ @sizeOf(ClassMethod), @sizeOf(ClassMethodExposure) },
    );
}

test "inherited constant and property exposures are compact refs" {
    try std.testing.expect(@sizeOf(ClassConstantExposure) < @sizeOf(ClassConstant));
    try std.testing.expect(@sizeOf(ClassPropertyExposure) < @sizeOf(ClassProperty));
    std.debug.print(
        "bindgen constant entry = {d} bytes, exposure = {d}; property entry = {d} bytes, exposure = {d}\n",
        .{
            @sizeOf(ClassConstant),
            @sizeOf(ClassConstantExposure),
            @sizeOf(ClassProperty),
            @sizeOf(ClassPropertyExposure),
        },
    );
}

test "inherited signal and virtual exposures are compact refs" {
    try std.testing.expect(@sizeOf(ClassSignalExposure) < @sizeOf(ClassSignal));
    try std.testing.expect(@sizeOf(ClassVirtualExposure) < @sizeOf(ClassVirtual));
    std.debug.print(
        "bindgen signal entry = {d} bytes, exposure = {d}; virtual entry = {d} bytes, exposure = {d}\n",
        .{
            @sizeOf(ClassSignal),
            @sizeOf(ClassSignalExposure),
            @sizeOf(ClassVirtual),
            @sizeOf(ClassVirtualExposure),
        },
    );
}

test "build plans globals in schema order with generated enum names" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const constants = [_]model.GlobalConstant{
        .{ .name = "uint8_max", .value = 255 },
        .{ .name = "int8_min", .value = -128 },
    };
    const enums = [_]model.GlobalEnum{
        .{ .name = "Error" },
        .{ .name = "Variant.Type" },
    };

    const shared_constants = try arena.alloc(lowered.GlobalConstant, constants.len);
    for (constants, 0..) |decl, index| {
        shared_constants[index] = .{
            .name = decl.name,
            .value = decl.value,
            .description = decl.description,
        };
    }
    const shared_enums = try arena.alloc(lowered.GlobalEnum, enums.len);
    for (enums, 0..) |decl, index| shared_enums[index] = .{ .name = decl.name };

    const globals = try projectGlobals(arena, .{
        .constants = shared_constants,
        .enums = shared_enums,
    });
    try std.testing.expectEqual(@as(usize, 2), globals.constants.len);
    try std.testing.expectEqualStrings("uint8_max", globals.constants[0].name);
    try std.testing.expectEqual(@as(i128, 255), globals.constants[0].value);
    try std.testing.expectEqualStrings("int8_min", globals.constants[1].name);
    try std.testing.expectEqual(@as(i128, -128), globals.constants[1].value);
    try std.testing.expectEqual(@as(usize, 2), globals.enums.len);
    try std.testing.expectEqualStrings("Error", globals.enums[0].name);
    try std.testing.expectEqualStrings("Error", globals.enums[0].zig_name);
    try std.testing.expectEqualStrings("Variant.Type", globals.enums[1].name);
    try std.testing.expectEqualStrings("VariantType", globals.enums[1].zig_name);
}

test "shared builtin layout members project to their sibling spelling" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var types: TypePool = .init(arena);

    var resolver = try type_resolver.TypeResolver.init(
        arena,
        .{},
        "f64",
        &.{"Vector3"},
    );

    const vector3_semantic = try types.semantic.intern(.{ .builtin = "Vector3" });
    const semantic_len_before = types.semantic.len();
    const shared_members = [_]lowered.BuiltinMember{
        .{
            .name = "position",
            .offset = 0,
            .meta = "Vector3",
            .type = .{ .builtin = "Vector3" },
            .semantic_id = vector3_semantic,
            .doc = "Origin.",
        },
        .{
            .name = "weight",
            .offset = 12,
            .meta = "float",
            .type = .f32,
        },
    };

    const members = try projectBuiltinMembers(arena, &types, &resolver, &shared_members);
    try std.testing.expectEqual(@as(usize, 2), members.len);
    try std.testing.expect(members[0].type_id != null);
    try std.testing.expectEqualStrings("Vector3", members[0].zigType(&types));
    try std.testing.expectEqualStrings("Origin.", members[0].doc.?);
    try std.testing.expect(members[1].type_id == null);
    try std.testing.expectEqualStrings("f32", members[1].zigType(&types));

    try std.testing.expectEqual(vector3_semantic, members[0].semantic_id.?);
    try std.testing.expectEqual(
        vector3_semantic,
        types.semantic.lookup(types.resolved(members[0].type_id.?).ref).?,
    );
    try std.testing.expect(members[1].semantic_id == null);
    try std.testing.expectEqual(semantic_len_before, types.semantic.len());
}

test "vararg results classify by resolved type" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var types: TypePool = .init(arena_state.allocator());

    const void_type_use: TypeUse = .{
        .type_id = try types.intern(.{ .ref = .void, .zig = "void" }),
    };
    try std.testing.expectEqual(VarargReturn.void, varargReturn(&types, void_type_use).?);

    const variant_type_use: TypeUse = .{
        .type_id = try types.intern(.{ .ref = .variant, .zig = "Variant" }),
    };
    try std.testing.expectEqual(VarargReturn.variant, varargReturn(&types, variant_type_use).?);

    const callable_type_use: TypeUse = .{
        .type_id = try types.intern(.{ .ref = .{ .builtin = "Callable" }, .zig = "Callable" }),
    };
    try std.testing.expectEqual(VarargReturn.callable, varargReturn(&types, callable_type_use).?);

    const array_type_use: TypeUse = .{
        .type_id = try types.intern(.{ .ref = .{ .builtin = "Array" }, .zig = "Array" }),
    };
    try std.testing.expect(varargReturn(&types, array_type_use) == null);
}

test "default decisions follow the shared inlining and ownership policy" {
    const inlined = buildDefault("int", "0").?;
    try std.testing.expect(inlined.inline_default);
    try std.testing.expect(!inlined.needs_deinit);
    try std.testing.expect(!inlined.empty_constructor);

    const owned = buildDefault("String", "String(\"temp\")").?;
    try std.testing.expect(!owned.inline_default);
    try std.testing.expect(owned.needs_deinit);
    try std.testing.expect(!owned.empty_constructor);

    const empty = buildDefault("NodePath", "NodePath()").?;
    try std.testing.expect(!empty.inline_default);
    try std.testing.expect(!empty.needs_deinit);
    try std.testing.expect(empty.empty_constructor);

    try std.testing.expect(buildDefault("int", null) == null);
}

test "result initializers classify from the resolved type" {
    const cases = [_]struct {
        ref: type_ref.TypeRef,
        zig: []const u8,
        expected: ResultInit,
    }{
        .{ .ref = .void, .zig = "void", .expected = .undefined },
        .{ .ref = .variant, .zig = "Variant", .expected = .nil },
        .{ .ref = .{ .builtin = "String" }, .zig = "String", .expected = .init },
        .{ .ref = .{ .typed_array = "Node" }, .zig = "Array", .expected = .init },
        .{
            .ref = .{ .typed_dictionary = "StringName;Variant" },
            .zig = "Dictionary",
            .expected = .init,
        },
        .{ .ref = .{ .builtin = "Vector2" }, .zig = "Vector2", .expected = .undefined },
        .{
            .ref = .{ .class_ptr = .{ .name = "Node", .nullable = true } },
            .zig = "?*Node",
            .expected = .undefined,
        },
    };
    for (cases) |case| {
        try std.testing.expectEqual(case.expected, classifyResultInit(.{
            .ref = case.ref,
            .zig = case.zig,
        }));
    }
}

test "planning fails closed on unknown native member types" {
    const src =
        \\{
        \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
        \\  "builtin_class_sizes": [{ "build_configuration": "float_64", "sizes": [] }],
        \\  "builtin_class_member_offsets": [{ "build_configuration": "float_64", "classes": [] }],
        \\  "native_structures": [{ "name": "Broken", "format": "MissingType value" }]
        \\}
    ;

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try model.Schema.parse(arena, src);
    const catalog = try builtin_catalog.collect(arena, parsed.value, .float_64);
    const api = try Api.init(arena, parsed.value, .float_64, catalog);
    const options: Options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = .float_64 },
        .interface_json = "interface.json",
        .output_dir = "out",
    };
    try std.testing.expectError(error.UnknownNativeMemberType, build(arena, api, options));
}

test "planning fails closed on unknown singleton types" {
    const src =
        \\{
        \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
        \\  "builtin_class_sizes": [{ "build_configuration": "float_64", "sizes": [] }],
        \\  "builtin_class_member_offsets": [{ "build_configuration": "float_64", "classes": [] }],
        \\  "classes": [{ "name": "Engine" }],
        \\  "singletons": [{ "name": "Broken", "type": "Missing" }]
        \\}
    ;

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try model.Schema.parse(arena, src);
    const catalog = try builtin_catalog.collect(arena, parsed.value, .float_64);
    const api = try Api.init(arena, parsed.value, .float_64, catalog);
    const options: Options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = .float_64 },
        .interface_json = "interface.json",
        .output_dir = "out",
    };
    try std.testing.expectError(error.UnknownSingletonType, build(arena, api, options));
}

test "build resolves layout, scalars, enums, imports and globals" {
    const src =
        \\{
        \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
        \\  "builtin_class_sizes": [
        \\    {
        \\      "build_configuration": "float_64",
        \\      "sizes": [
        \\        { "name": "Vector3", "size": 12 },
        \\        { "name": "AABB", "size": 24 }
        \\      ]
        \\    }
        \\  ],
        \\  "builtin_class_member_offsets": [
        \\    {
        \\      "build_configuration": "float_64",
        \\      "classes": [
        \\        {
        \\          "name": "AABB",
        \\          "members": [
        \\            { "member": "position", "offset": 0, "meta": "Vector3" },
        \\            { "member": "size", "offset": 12, "meta": "Vector3" }
        \\          ]
        \\        }
        \\      ]
        \\    }
        \\  ],
        \\  "builtin_classes": [
        \\    { "name": "Vector3", "members": [{ "name": "x", "type": "float" }] },
        \\    {
        \\      "name": "AABB",
        \\      "members": [{ "name": "position", "type": "Vector3", "description": "Origin." }],
        \\      "methods": [
        \\        { "name": "abs", "return_type": "AABB", "hash": 1 },
        \\        { "name": "get_volume", "return_type": "float", "hash": 2 },
        \\        {
        \\          "name": "flag",
        \\          "return_type": "bool",
        \\          "hash": 3,
        \\          "arguments": [
        \\            { "name": "p_mode", "type": "enum::Error" },
        \\            { "name": "p_mask", "type": "bitfield::MouseButtonMask" }
        \\          ]
        \\        }
        \\      ],
        \\      "constructors": [
        \\        { "index": 0, "arguments": [{ "name": "from", "type": "Vector3" }] }
        \\      ],
        \\      "operators": [
        \\        { "name": "==", "right_type": "AABB", "return_type": "bool" }
        \\      ]
        \\    }
        \\  ],
        \\  "global_constants": [
        \\    { "name": "uint8_max", "value": 255, "description": "Maximum value." }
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

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const parsed = try model.Schema.parse(std.testing.allocator, src);
    defer parsed.deinit();
    const catalog = try builtin_catalog.collect(arena, parsed.value, .float_64);
    const api = try Api.init(arena, parsed.value, .float_64, catalog);
    const options: Options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = .float_64 },
        .interface_json = "interface.json",
        .output_dir = "out",
    };

    const planned = try build(arena, api, options);
    try verify(&planned, &api, options);

    try std.testing.expectEqual(@as(usize, 2), planned.builtins.len);
    try std.testing.expectEqual(@as(usize, 0), planned.classes.len);
    try std.testing.expectEqual(@as(usize, 1), planned.globals.constants.len);
    try std.testing.expectEqualStrings("uint8_max", planned.globals.constants[0].name);
    try std.testing.expectEqual(@as(i128, 255), planned.globals.constants[0].value);
    try std.testing.expectEqual(@as(usize, 2), planned.globals.enums.len);
    try std.testing.expectEqualStrings("Error", planned.globals.enums[0].name);

    const vector3 = planned.builtins[0];
    try std.testing.expectEqualStrings("Vector3", vector3.name);
    try std.testing.expectEqual(@as(usize, 12), vector3.size);
    try std.testing.expect(vector3.layout == null);

    const aabb = planned.builtins[1];
    try std.testing.expectEqualStrings("AABB", aabb.name);
    try std.testing.expectEqual(@as(usize, 24), aabb.size);
    try std.testing.expectEqual(@as(usize, 8), aabb.alignment);

    const layout = aabb.layout orelse return error.MissingLayout;
    try std.testing.expectEqual(@as(usize, 2), layout.len);
    try std.testing.expectEqualStrings("position", layout[0].name);
    try std.testing.expectEqual(@as(usize, 0), layout[0].offset);
    try std.testing.expect(layout[0].type_id != null);
    try std.testing.expectEqualStrings("Vector3", layout[0].zigType(&planned.types));
    try std.testing.expectEqualStrings("Origin.", layout[0].doc.?);
    try std.testing.expectEqual(@as(usize, 12), layout[1].offset);

    try std.testing.expectEqual(@as(usize, 3), aabb.methods.len);
    const abs = aabb.methods[0];
    try std.testing.expectEqualStrings("AABB", planned.types.resolved(abs.returns.type_id).zig);
    try std.testing.expect(abs.returns.scalar == null);
    const volume = aabb.methods[1];
    try std.testing.expectEqualStrings("f32", volume.returns.scalar.?.public_type);
    const flag = aabb.methods[2];
    try std.testing.expect(flag.arguments[0].type_use.is_enum);
    try std.testing.expect(!flag.arguments[0].type_use.is_bitfield);
    try std.testing.expect(flag.arguments[1].type_use.is_enum);
    try std.testing.expect(flag.arguments[1].type_use.is_bitfield);
    try std.testing.expectEqual(@as(u8, 64), flag.arguments[1].type_use.bitfield_bits);
    try std.testing.expect(aabb.imports.enums);

    try std.testing.expectEqual(@as(usize, 1), aabb.constructors.len);
    try std.testing.expectEqualStrings(
        "Vector3",
        planned.types.resolved(aabb.constructors[0].arguments[0].type_use.type_id).zig,
    );

    try std.testing.expectEqual(@as(usize, 1), aabb.operators.len);
    try std.testing.expectEqualStrings("AABB", planned.types.resolved(aabb.operators[0].right.?.type_id).zig);
    try std.testing.expectEqualStrings("bool", aabb.operators[0].returns.scalar.?.public_type);
}

test "build resolves native members, singletons and utility signatures" {
    const src =
        \\{
        \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
        \\  "builtin_class_sizes": [
        \\    {
        \\      "build_configuration": "float_64",
        \\      "sizes": [
        \\        { "name": "Vector2", "size": 8 },
        \\        { "name": "StringName", "size": 8 }
        \\      ]
        \\    }
        \\  ],
        \\  "builtin_class_member_offsets": [
        \\    { "build_configuration": "float_64", "classes": [] }
        \\  ],
        \\  "builtin_classes": [
        \\    { "name": "Vector2" },
        \\    { "name": "StringName" }
        \\  ],
        \\  "classes": [
        \\    { "name": "Object", "api_type": "core" },
        \\    { "name": "Engine", "api_type": "core" },
        \\    { "name": "Node", "api_type": "core", "enums": [{ "name": "ProcessMode" }] }
        \\  ],
        \\  "native_structures": [
        \\    { "name": "AudioFrame", "format": "float left = 0.f;float right" },
        \\    {
        \\      "name": "Mixed",
        \\      "format": "Object *collider;Vector2 position;Node::ProcessMode mode;real_t scale;uint8_t data[4]"
        \\    }
        \\  ],
        \\  "singletons": [
        \\    { "name": "Engine", "type": "Engine" }
        \\  ],
        \\  "utility_functions": [
        \\    {
        \\      "name": "sin",
        \\      "return_type": "float",
        \\      "category": "math",
        \\      "hash": 1,
        \\      "arguments": [{ "name": "p_angle", "type": "float" }]
        \\    },
        \\    {
        \\      "name": "error_name",
        \\      "return_type": "enum::Error",
        \\      "category": "general",
        \\      "hash": 2,
        \\      "arguments": [{ "name": "p_obj", "type": "Object*" }]
        \\    },
        \\    {
        \\      "name": "mask",
        \\      "return_type": "bitfield::MouseButtonMask",
        \\      "category": "general",
        \\      "hash": 3
        \\    },
        \\    {
        \\      "name": "join",
        \\      "return_type": "StringName",
        \\      "category": "general",
        \\      "hash": 4,
        \\      "arguments": [{ "name": "p_name", "type": "StringName" }]
        \\    }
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

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const parsed = try model.Schema.parse(std.testing.allocator, src);
    defer parsed.deinit();
    const catalog = try builtin_catalog.collect(arena, parsed.value, .float_64);
    const api = try Api.init(arena, parsed.value, .float_64, catalog);
    const options: Options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = .float_64 },
        .interface_json = "interface.json",
        .output_dir = "out",
    };

    const planned = try build(arena, api, options);
    try verify(&planned, &api, options);

    try std.testing.expectEqual(@as(usize, 2), planned.native_structures.len);
    const audio_frame = planned.native_structures[0];
    try std.testing.expectEqualStrings("AudioFrame", audio_frame.name);
    try std.testing.expectEqual(@as(usize, 2), audio_frame.members.len);
    try std.testing.expectEqualStrings("left", audio_frame.members[0].name);
    try std.testing.expectEqualStrings("f32", audio_frame.members[0].zig);
    try std.testing.expectEqual(@as(?usize, null), audio_frame.members[0].array_len);

    const mixed = planned.native_structures[1];
    try std.testing.expectEqualStrings("collider", mixed.members[0].name);
    try std.testing.expectEqualStrings("*classes.core.Object", mixed.members[0].zig);
    try std.testing.expectEqualStrings("position", mixed.members[1].name);
    try std.testing.expectEqualStrings("builtins.Vector2", mixed.members[1].zig);
    try std.testing.expectEqualStrings("mode", mixed.members[2].name);
    try std.testing.expectEqualStrings("classes.core.Node.ProcessMode", mixed.members[2].zig);
    try std.testing.expectEqualStrings("scale", mixed.members[3].name);
    try std.testing.expectEqualStrings("f32", mixed.members[3].zig);
    try std.testing.expectEqualStrings("data", mixed.members[4].name);
    try std.testing.expectEqualStrings("u8", mixed.members[4].zig);
    try std.testing.expectEqual(@as(?usize, 4), mixed.members[4].array_len);

    try std.testing.expectEqual(@as(usize, 1), planned.singletons.len);
    try std.testing.expectEqualStrings("Engine", planned.singletons[0].name);
    try std.testing.expectEqualStrings("core.Engine", planned.singletons[0].class_path);

    try std.testing.expectEqual(@as(usize, 4), planned.utility_functions.len);
    const sin = planned.utility_functions[0];
    try std.testing.expectEqualStrings("math", sin.category);
    try std.testing.expectEqual(@as(usize, 1), sin.arguments.len);
    try std.testing.expectEqualStrings("f64", sin.arguments[0].type_use.scalar.?.public_type);
    try std.testing.expectEqual(abi.SlotKind.float64, sin.arguments[0].type_use.scalar.?.slot);
    try std.testing.expectEqualStrings("f64", sin.returns.scalar.?.public_type);

    const error_name = planned.utility_functions[1];
    try std.testing.expect(error_name.arguments[0].type_use.scalar == null);
    try std.testing.expectEqualStrings(
        "*classes.core.Object",
        planned.types.resolved(error_name.arguments[0].type_use.type_id).zig,
    );
    try std.testing.expect(error_name.returns.is_enum);
    try std.testing.expect(!error_name.returns.is_bitfield);

    const mask = planned.utility_functions[2];
    try std.testing.expect(mask.returns.is_enum);
    try std.testing.expect(mask.returns.is_bitfield);
    try std.testing.expectEqual(@as(u8, 64), mask.returns.bitfield_bits);

    const join = planned.utility_functions[3];
    try std.testing.expect(join.returns.scalar == null);
    try std.testing.expectEqualStrings(
        "builtins.StringName",
        planned.types.resolved(join.returns.type_id).zig,
    );
}

test "build plans class shells, own wrappers and inherited forwarders" {
    const src =
        \\{
        \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
        \\  "builtin_class_sizes": [
        \\    { "build_configuration": "float_64", "sizes": [
        \\      { "name": "String", "size": 8 },
        \\      { "name": "StringName", "size": 8 }
        \\    ] }
        \\  ],
        \\  "builtin_class_member_offsets": [
        \\    { "build_configuration": "float_64", "classes": [] }
        \\  ],
        \\  "builtin_classes": [
        \\    { "name": "String" },
        \\    { "name": "StringName" }
        \\  ],
        \\  "classes": [
        \\    {
        \\      "name": "Object",
        \\      "api_type": "core",
        \\      "brief_description": "Base object.",
        \\      "description": "Every engine object derives from it.",
        \\      "is_instantiable": true,
        \\      "methods": [
        \\        { "name": "get_instance_id", "is_const": true, "hash": 11, "return_value": { "type": "int", "meta": "int64" } },
        \\        { "name": "_init", "is_virtual": true, "hash": 12, "return_value": { "type": "void" } }
        \\      ],
        \\      "signals": [
        \\        { "name": "script_changed", "description": "Emitted when the script changes." },
        \\        { "name": "property_list_changed" }
        \\      ],
        \\      "constants": [
        \\        { "name": "MAX_ID", "value": 42, "description": "Largest id." }
        \\      ],
        \\      "enums": [
        \\        { "name": "Mode", "values": [{ "name": "MODE_IDLE", "value": 0 }] }
        \\      ],
        \\      "properties": [
        \\        { "name": "name", "type": "String", "getter": "get_name", "setter": "set_name" },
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
        \\          "hash": 21,
        \\          "return_value": { "type": "void" },
        \\          "arguments": [
        \\            { "name": "p_mode", "type": "enum::Error" },
        \\            { "name": "p_mask", "type": "bitfield::MouseButtonMask" }
        \\          ]
        \\        },
        \\        {
        \\          "name": "_process",
        \\          "is_virtual": true,
        \\          "hash": 22,
        \\          "return_value": { "type": "void" },
        \\          "arguments": [{ "name": "p_delta", "type": "float" }]
        \\        },
        \\        { "name": "_ready", "is_virtual": true, "is_required": true, "hash": 23, "return_value": { "type": "void" } },
        \\        { "name": "call_it", "is_vararg": true, "hash": 24, "return_value": { "type": "void" } },
        \\        { "name": "get_parent", "is_const": true, "hash": 25, "return_value": { "type": "Node" } },
        \\        { "name": "get_resource", "is_const": true, "hash": 26, "return_value": { "type": "Resource" } }
        \\      ],
        \\      "signals": [
        \\        {
        \\          "name": "ready",
        \\          "arguments": [{ "name": "p_id", "type": "int" }]
        \\        },
        \\        {
        \\          "name": "script_changed",
        \\          "arguments": [{ "name": "p_script", "type": "Node" }]
        \\        }
        \\      ],
        \\      "constants": [
        \\        { "name": "NODE_FLAG", "value": 7 },
        \\        { "name": "MAX_ID", "value": 99 }
        \\      ],
        \\      "enums": [
        \\        { "name": "ProcessMode", "values": [{ "name": "PROCESS_IDLE", "value": 0 }] }
        \\      ],
        \\      "properties": [
        \\        { "name": "multi_type", "type": "Node,-Resource" },
        \\        { "name": "node_index", "type": "int", "index": 3 },
        \\        { "name": "name", "type": "StringName" }
        \\      ]
        \\    },
        \\    {
        \\      "name": "Resource",
        \\      "api_type": "core",
        \\      "is_refcounted": true,
        \\      "is_instantiable": true
        \\    }
        \\  ],
        \\  "singletons": [{ "name": "Engine", "type": "Node" }],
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

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const parsed = try model.Schema.parse(std.testing.allocator, src);
    defer parsed.deinit();
    const catalog = try builtin_catalog.collect(arena, parsed.value, .float_64);
    const api = try Api.init(arena, parsed.value, .float_64, catalog);
    const options: Options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = .float_64 },
        .interface_json = "interface.json",
        .output_dir = "out",
    };

    const planned = try build(arena, api, options);
    try verify(&planned, &api, options);

    try std.testing.expectEqual(@as(usize, 3), planned.classes.len);
    const node = planned.classes[0];
    try std.testing.expectEqualStrings("Node", node.name);
    try std.testing.expectEqualStrings("core", node.api_type.?);
    try std.testing.expectEqualStrings("Object", node.inherits.?);
    try std.testing.expectEqualStrings("classes/core/node.zig", node.path);
    try std.testing.expectEqualStrings(node.path, node.custom_path);
    try std.testing.expect(node.is_singleton);
    try std.testing.expect(!node.is_instantiable);
    try std.testing.expectEqual(@as(usize, 1), node.ancestors.len);
    try std.testing.expectEqualStrings("Object", node.ancestors[0]);
    try std.testing.expectEqualStrings("Node", node.zig_class_name);
    try std.testing.expectEqualStrings("../../", node.root_prefix);
    try std.testing.expectEqual(@as(usize, 2), node.template_ancestry.len);
    try std.testing.expectEqualStrings("Node", node.template_ancestry[0]);
    try std.testing.expectEqualStrings("Object", node.template_ancestry[1]);
    try std.testing.expectEqual(@as(usize, 1), node.ancestor_custom_paths.len);
    try std.testing.expectEqualStrings("classes/core/object.zig", node.ancestor_custom_paths[0]);
    try std.testing.expectEqual(@as(usize, 6), node.api_method_names.len);
    try std.testing.expectEqualStrings("set_mode", node.api_method_names[0]);
    try std.testing.expectEqual(@as(usize, 8), node.reserved_method_names.len);
    try std.testing.expect(containsName(node.reserved_method_names, "_process"));

    try std.testing.expectEqual(@as(usize, 3), node.imports.entries.len);
    try std.testing.expectEqualStrings("Object", node.imports.entries[0].name);
    try std.testing.expectEqualStrings("Node", node.imports.entries[1].name);
    try std.testing.expectEqualStrings("Resource", node.imports.entries[2].name);
    try std.testing.expect(!node.imports.native);
    try std.testing.expectEqual(@as(usize, 5), node.methods.len);
    try std.testing.expectEqual(@as(usize, 2), node.method_exposures.len);

    try std.testing.expectEqual(@as(usize, 2), node.constants.len);
    try std.testing.expectEqual(@as(usize, 0), node.constant_exposures.len);
    try std.testing.expectEqualStrings("NODE_FLAG", node.constants[0].name);
    try std.testing.expectEqual(@as(i64, 7), node.constants[0].value);
    try std.testing.expectEqualStrings("MAX_ID", node.constants[1].name);
    try std.testing.expectEqual(@as(i64, 99), node.constants[1].value);

    try std.testing.expectEqual(@as(usize, 1), node.enums.len);
    try std.testing.expectEqualStrings("ProcessMode", node.enums[0].name);
    try std.testing.expectEqualStrings("ProcessMode", node.enums[0].zig_name);

    try std.testing.expectEqual(@as(usize, 3), node.properties.len);
    try std.testing.expectEqual(@as(usize, 1), node.property_exposures.len);
    try std.testing.expectEqualStrings("multi_type", node.properties[0].name);
    try std.testing.expect(node.properties[0].type_use == null);
    try std.testing.expectEqualStrings("node_index", node.properties[1].name);
    try std.testing.expectEqual(@as(i64, 3), node.properties[1].index.?);
    const node_index_type = node.properties[1].type_use.?;
    try std.testing.expectEqualStrings("i64", node_index_type.scalar.?.public_type);
    try std.testing.expectEqualStrings("i64", planned.types.resolved(node_index_type.type_id).zig);
    const name_property = node.properties[2];
    try std.testing.expectEqualStrings(
        "builtins.StringName",
        planned.types.resolved(name_property.type_use.?.type_id).zig,
    );
    const mode_property = exposedProperty(planned.classes, node.property_exposures[0]);
    try std.testing.expectEqualStrings("mode", mode_property.name);
    try std.testing.expectEqualStrings("Object", mode_property.origin.inherited.owner);
    try std.testing.expect(mode_property.type_use.?.is_enum);
    try std.testing.expectEqualStrings(
        "Object.Mode",
        planned.types.resolved(mode_property.type_use.?.type_id).zig,
    );

    const set_mode = node.methods[0];
    try std.testing.expectEqualStrings("setMode", set_mode.zig_name);
    try std.testing.expect(set_mode.origin == .own);
    try std.testing.expectEqual(@as(usize, 2), set_mode.arguments.len);
    try std.testing.expect(set_mode.arguments[0].type_use.is_enum);
    try std.testing.expect(!set_mode.arguments[0].type_use.is_bitfield);
    try std.testing.expectEqualStrings(
        "enums.Error",
        set_mode.arguments[0].type_use.publicZig(&planned.types),
    );
    try std.testing.expect(set_mode.arguments[1].type_use.is_enum);
    try std.testing.expect(set_mode.arguments[1].type_use.is_bitfield);
    try std.testing.expectEqual(@as(u8, 64), set_mode.arguments[1].type_use.bitfield_bits);

    const process = node.methods[1];
    try std.testing.expectEqualStrings("_process", process.name);
    try std.testing.expect(process.is_virtual);
    try std.testing.expectEqualStrings(
        "f32",
        process.arguments[0].type_use.publicZig(&planned.types),
    );

    const call_it = node.methods[2];
    try std.testing.expect(call_it.is_vararg);
    try std.testing.expectEqualStrings("callIt", call_it.zig_name);
    try std.testing.expectEqualStrings(
        "void",
        call_it.returns.type_use.publicZig(&planned.types),
    );

    const get_parent = node.methods[3];
    try std.testing.expectEqualStrings(
        "?*Node",
        get_parent.returns.type_use.publicZig(&planned.types),
    );
    try std.testing.expectEqualStrings(
        "Node",
        planned.types.resolved(get_parent.returns.type_use.type_id).import_class.?,
    );
    try std.testing.expect(!get_parent.returns.is_refcounted_class);

    const get_resource = node.methods[4];
    try std.testing.expect(get_resource.returns.is_refcounted_class);

    const get_instance_id = exposedMethod(planned.classes, node.method_exposures[0]);
    try std.testing.expectEqualStrings("getInstanceId", get_instance_id.zig_name);
    try std.testing.expectEqualStrings(
        "i64",
        get_instance_id.returns.type_use.scalar.?.public_type,
    );
    try std.testing.expectEqualStrings(
        "Object",
        get_instance_id.origin.inherited.class_name,
    );
    try std.testing.expectEqual(@as(usize, 0), get_instance_id.origin.inherited.ancestor_index);
    try std.testing.expect(get_instance_id.origin.inherited.wrapper_name == null);
    try std.testing.expectEqualStrings("Object", get_instance_id.origin.inherited.doc_owner);
    try std.testing.expectEqualStrings("getInstanceId", get_instance_id.origin.inherited.doc_symbol);

    const init = exposedMethod(planned.classes, node.method_exposures[1]);
    try std.testing.expectEqualStrings("_init", init.name);
    try std.testing.expectEqualStrings("_init", init.origin.inherited.wrapper_name.?);
    try std.testing.expectEqualStrings("Object", init.origin.inherited.doc_owner);
    try std.testing.expectEqualStrings("_init", init.origin.inherited.doc_symbol);

    try std.testing.expectEqual(@as(usize, 2), node.signals.len);
    const ready = node.signals[0];
    try std.testing.expectEqualStrings("ready", ready.name);
    try std.testing.expectEqualStrings("Ready", ready.zig_name);
    try std.testing.expectEqualStrings("Node", ready.class_name);
    try std.testing.expect(!ready.is_object);
    try std.testing.expectEqual(@as(usize, 1), ready.arguments.len);
    try std.testing.expectEqualStrings("i64", ready.arguments[0].type_use.publicZig(&planned.types));

    const script_changed = node.signals[1];
    try std.testing.expectEqualStrings("ScriptChanged", script_changed.zig_name);
    try std.testing.expectEqual(@as(usize, 1), script_changed.arguments.len);
    try std.testing.expectEqualStrings(
        "*Node",
        script_changed.arguments[0].type_use.publicZig(&planned.types),
    );
    try std.testing.expectEqualStrings(
        "Node",
        planned.types.resolved(script_changed.arguments[0].type_use.type_id).import_class.?,
    );

    try std.testing.expectEqual(@as(usize, 1), node.signal_exposures.len);
    const property_list_changed = exposedSignal(planned.classes, node.signal_exposures[0]);
    try std.testing.expectEqualStrings("PropertyListChanged", property_list_changed.zig_name);
    try std.testing.expectEqualStrings("property_list_changed", property_list_changed.name);
    try std.testing.expectEqualStrings("Node", property_list_changed.class_name);
    try std.testing.expectEqualStrings("Object", property_list_changed.origin.inherited.owner);
    try std.testing.expect(!property_list_changed.owner_has_docs);
    try std.testing.expectEqual(@as(usize, 0), property_list_changed.arguments.len);

    try std.testing.expectEqual(@as(usize, 2), node.virtuals.len);
    const process_virtual = node.virtuals[0];
    try std.testing.expectEqualStrings("_process", process_virtual.name);
    try std.testing.expectEqualStrings("_process", process_virtual.zig_name);
    try std.testing.expect(!process_virtual.required);
    try std.testing.expectEqual(@as(usize, 1), process_virtual.arguments.len);
    try std.testing.expectEqualStrings(
        "f32",
        process_virtual.arguments[0].type_use.publicZig(&planned.types),
    );
    try std.testing.expectEqualStrings("void", process_virtual.returns.publicZig(&planned.types));
    try std.testing.expectEqualStrings("_ready", node.virtuals[1].name);
    try std.testing.expect(node.virtuals[1].required);
    try std.testing.expectEqual(@as(usize, 1), node.virtual_exposures.len);
    const init_virtual = exposedVirtual(planned.classes, node.virtual_exposures[0]);
    try std.testing.expectEqualStrings("_init", init_virtual.name);
    try std.testing.expectEqualStrings("_init", init_virtual.zig_name);
    try std.testing.expectEqualStrings("_init", init_virtual.declaring_zig_name.?);
    try std.testing.expect(!init_virtual.required);
    try std.testing.expectEqualStrings("Object", init_virtual.origin.inherited.owner);

    const object = planned.classes[1];
    try std.testing.expectEqualStrings("Object", object.name);
    try std.testing.expect(object.inherits == null);
    try std.testing.expectEqualStrings("Base object.", object.docs.brief.?);
    try std.testing.expectEqualStrings("Every engine object derives from it.", object.docs.description.?);
    try std.testing.expectEqualStrings("classes/core/object.zig", object.path);
    try std.testing.expectEqual(@as(usize, 0), object.ancestors.len);
    try std.testing.expectEqual(@as(usize, 2), object.methods.len);
    try std.testing.expectEqual(@as(usize, 1), object.virtuals.len);
    try std.testing.expectEqualStrings("_init", object.virtuals[0].name);
    try std.testing.expect(object.methods[0].origin == .own);
    try std.testing.expect(object.is_instantiable);
    try std.testing.expect(!object.is_singleton);
    try std.testing.expectEqual(@as(usize, 2), object.signals.len);
    try std.testing.expectEqualStrings("ScriptChanged", object.signals[0].zig_name);
    try std.testing.expectEqualStrings("Object", object.signals[0].class_name);
    try std.testing.expect(object.signals[0].is_object);
    try std.testing.expectEqual(@as(usize, 0), object.signals[0].arguments.len);
    try std.testing.expectEqual(@as(usize, 1), object.constants.len);
    try std.testing.expectEqualStrings("MAX_ID", object.constants[0].name);
    try std.testing.expectEqual(@as(i64, 42), object.constants[0].value);
    try std.testing.expectEqual(@as(usize, 1), object.enums.len);
    try std.testing.expectEqualStrings("Mode", object.enums[0].name);
    try std.testing.expectEqual(@as(usize, 2), object.properties.len);
    try std.testing.expectEqualStrings("name", object.properties[0].name);
    try std.testing.expectEqualStrings("get_name", object.properties[0].getter.?);
    try std.testing.expectEqualStrings("set_name", object.properties[0].setter.?);

    const resource = planned.classes[2];
    try std.testing.expectEqualStrings("Resource", resource.name);
    try std.testing.expect(resource.is_instantiable);
    try std.testing.expectEqual(@as(usize, 0), resource.signals.len);
    try std.testing.expectEqual(@as(usize, 0), resource.virtuals.len);
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const diag = @import("../diagnostics.zig");
const benchmark = @import("../benchmark.zig");
const model = @import("../model/Api.zig");
const Api = model.Api;
const abi = @import("../model/abi.zig");
const builtin_catalog = @import("../model/builtin_catalog.zig");
const declaration = @import("../model/decl.zig");
const defaults = @import("../model/defaults.zig");
const docs = @import("../emit/docs.zig");
const lowered = @import("../model/lowered.zig");
const lowered_verify = @import("../model/verify/lowered.zig");
const names = @import("../model/names.zig");
const plan_verify = @import("../model/verify/plan.zig");
const semantic_types = @import("../model/types/semantic.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const type_pool = @import("../model/types/pool.zig");
const TypeId = type_pool.TypeId;
const TypePool = type_pool.TypePool;
const type_ref = @import("../model/types/ref.zig");
const type_resolver = @import("../model/types/resolver.zig");
const Options = @import("../bindgen/Options.zig");
const default_emit = @import("../bindgen/default_emit.zig");
const variant_support = @import("../bindgen/variant_support.zig");

const shared_build = @import("../bindgen/plan/imports.zig");
const ClassImportBuilder = shared_build.ClassImportBuilder;
const accountClassImports = shared_build.accountClassImports;
const accountImports = shared_build.accountImports;
const classifyResultInit = plan_mod.classifyResultInit;
const containsName = shared_build.containsName;

const plan_mod = @import("../bindgen/plan.zig");
const Plan = plan_mod.Plan;
const Declaration = plan_mod.Declaration;
const Globals = plan_mod.Globals;
const GlobalConstant = plan_mod.GlobalConstant;
const GlobalEnum = plan_mod.GlobalEnum;
const NativeStructure = plan_mod.NativeStructure;
const NativeMember = plan_mod.NativeMember;
const Singleton = plan_mod.Singleton;
const UtilityFunction = plan_mod.UtilityFunction;
const UtilityArgument = plan_mod.UtilityArgument;
const Builtin = plan_mod.Builtin;
const Imports = plan_mod.Imports;
const Member = plan_mod.Member;
const Argument = plan_mod.Argument;
const Default = plan_mod.Default;
const Method = plan_mod.Method;
const Constructor = plan_mod.Constructor;
const Operator = plan_mod.Operator;
const TypeUse = plan_mod.TypeUse;
const VarargReturn = plan_mod.VarargReturn;
const ResultInit = plan_mod.ResultInit;
const Class = plan_mod.Class;
const ClassMethodExposure = plan_mod.ClassMethodExposure;
const exposedMethod = plan_mod.exposedMethod;
const ClassImports = plan_mod.ClassImports;
const ClassImport = plan_mod.ClassImport;
const ClassConstant = plan_mod.ClassConstant;
const ClassProperty = plan_mod.ClassProperty;
const ClassConstantExposure = plan_mod.ClassConstantExposure;
const ClassPropertyExposure = plan_mod.ClassPropertyExposure;
const ClassSignalExposure = plan_mod.ClassSignalExposure;
const exposedSignal = plan_mod.exposedSignal;
const ClassVirtualExposure = plan_mod.ClassVirtualExposure;
const exposedVirtual = plan_mod.exposedVirtual;
const ClassSignal = plan_mod.ClassSignal;
const ClassSignalArgument = plan_mod.ClassSignalArgument;
const ClassVirtual = plan_mod.ClassVirtual;
const ClassMethod = plan_mod.ClassMethod;
const ClassArgument = plan_mod.ClassArgument;
const ClassReturn = plan_mod.ClassReturn;
const exposedProperty = plan_mod.exposedProperty;

const plan_build = @import("../bindgen/plan/build.zig");
const template_mod = @import("../bindgen/templates.zig");

fn build(arena: Allocator, api: Api, options: Options) !Plan {
    const templates = try template_mod.load(arena, std.testing.io, options.custom_root);
    return plan_build.build(arena, std.testing.io, api, options, &templates);
}

const projectBuiltinMembers = plan_build.projectBuiltinMembers;
const projectGlobals = plan_build.projectGlobals;

const plan_members = @import("../bindgen/plan/build/members.zig");
const varargReturn = plan_members.varargReturn;

const plan_defaults = @import("../bindgen/plan/build/defaults.zig");
const buildDefault = plan_defaults.buildDefault;

const plan_verify_mod = @import("../bindgen/plan/verify.zig");

fn verify(planned: *const Plan, api: *const Api, options: Options) !void {
    const templates = try template_mod.load(api.resolver.arena, std.testing.io, options.custom_root);
    return plan_verify_mod.verify(planned, api, std.testing.io, options, &templates);
}
