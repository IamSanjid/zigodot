test "inherited wrapper exposure is a compact ref, not a method entry" {
    try std.testing.expect(@sizeOf(ClassMethodExposure) < @sizeOf(ClassMethod));
    std.debug.print(
        "codegen class method entry = {d} bytes, inherited exposure = {d} bytes\n",
        .{ @sizeOf(ClassMethod), @sizeOf(ClassMethodExposure) },
    );
}

test "inherited constant and property exposures are compact refs" {
    try std.testing.expect(@sizeOf(ClassConstantExposure) < @sizeOf(ClassConstant));
    try std.testing.expect(@sizeOf(ClassPropertyExposure) < @sizeOf(ClassProperty));
    std.debug.print(
        "codegen constant entry = {d} bytes, exposure = {d}; property entry = {d} bytes, exposure = {d}\n",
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
        "codegen signal entry = {d} bytes, exposure = {d}; virtual entry = {d} bytes, exposure = {d}\n",
        .{
            @sizeOf(ClassSignal),
            @sizeOf(ClassSignalExposure),
            @sizeOf(ClassVirtual),
            @sizeOf(ClassVirtualExposure),
        },
    );
}

test "shared builtin layout members project through the builtins aggregate" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var pool: TypePool = .init(arena);

    var resolver = try TypeResolver.init(
        arena,
        .{},
        "f64",
        &.{"Vector3"},
    );

    const vector3_semantic = try pool.semantic.intern(.{ .builtin = "Vector3" });
    const semantic_len_before = pool.semantic.len();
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

    const members = try projectBuiltinMembers(arena, &pool, &resolver, &shared_members);
    try std.testing.expectEqual(@as(usize, 2), members.len);
    try std.testing.expectEqualStrings("builtins.Vector3", pool.resolved(members[0].type_id.?).zig);
    try std.testing.expectEqualStrings("Origin.", members[0].doc.?);
    try std.testing.expect(members[1].type_id == null);
    try std.testing.expectEqualStrings("f32", members[1].member_type.primitiveZig().?);

    try std.testing.expectEqual(vector3_semantic, members[0].semantic_id.?);
    try std.testing.expectEqual(
        vector3_semantic,
        pool.semantic.lookup(pool.resolved(members[0].type_id.?).ref).?,
    );
    try std.testing.expect(members[1].semantic_id == null);
    try std.testing.expectEqual(semantic_len_before, pool.semantic.len());
}

test "builtin without an offsets entry plans as opaque from its catalog size" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const sizes = [_]model.Size{.{ .name = "Vector2", .size = 8 }};
    const size_configs = [_]Schema.BuildConfigurationSizes{.{ .build_configuration = "float_32", .sizes = &sizes }};
    const builtin_classes = [_]model.BuiltinClass{.{ .name = "Vector2" }};
    const schema: Schema = .{
        .builtin_class_sizes = &size_configs,
        .builtin_classes = &builtin_classes,
    };
    const resolver = try TypeResolver.init(arena, schema, "f32", &.{"Vector2"});
    const catalog = try builtin_catalog.collect(arena, schema, .float_32);
    const options: Options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = .float_32 },
        .output_dir = "out",
    };

    const planned = try build(arena, planTestApi(schema, &resolver, catalog), options);
    try std.testing.expectEqual(@as(usize, 1), planned.builtins.len);
    try std.testing.expectEqual(@as(?usize, 8), planned.builtins[0].size);
    try std.testing.expect(planned.builtins[0].layout == null);
    try std.testing.expect(planned.builtins[0].top_level);
    try std.testing.expectEqualStrings("builtins.Vector2", planned.builtins[0].self_type);
}

test "build plans own and inherited class signals with Variant transport types" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const classes = [_]model.Class{
        .{
            .name = "Base",
            .signals = &.{
                .{ .name = "ready", .description = "Base ready." },
                .{ .name = "base_only" },
            },
        },
        .{
            .name = "Example",
            .inherits = "Base",
            .signals = &.{
                .{ .name = "ready", .description = "Example ready." },
                .{
                    .name = "value_changed",
                    .arguments = &.{
                        .{ .name = "value", .type = "float" },
                        .{ .name = "count", .type = "int", .meta = "int32" },
                        .{ .name = "node", .type = "Node" },
                        .{ .name = "mode", .type = "enum::Error" },
                    },
                },
            },
        },
        .{ .name = "Node" },
    };
    const global_enums = [_]model.GlobalEnum{.{ .name = "Error" }};
    const schema: Schema = .{ .classes = &classes, .global_enums = &global_enums };
    const resolver = try TypeResolver.init(arena, schema, "f32", &.{});
    const options: Options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = .float_32 },
        .output_dir = "out",
    };

    const planned = try build(arena, planTestApi(schema, &resolver, &.{}), options);
    try std.testing.expectEqual(@as(usize, 3), planned.classes.len);

    const example = planned.classes[1];
    try std.testing.expectEqualStrings("Example", example.name);
    try std.testing.expectEqual(@as(usize, 2), example.signals.len);
    try std.testing.expectEqualStrings("ready", example.signals[0].name);
    try std.testing.expectEqualStrings("Ready", example.signals[0].zig_name);
    try std.testing.expectEqualStrings("Example ready.", example.signals[0].description.?);
    try std.testing.expectEqual(@as(usize, 0), example.signals[0].arguments.len);
    try std.testing.expectEqualStrings("ValueChanged", example.signals[1].zig_name);
    try std.testing.expectEqual(@as(usize, 1), example.signal_exposures.len);
    const base_only = exposedSignal(planned.classes, example.signal_exposures[0]);
    try std.testing.expectEqualStrings("base_only", base_only.name);
    try std.testing.expectEqualStrings("BaseOnly", base_only.zig_name);
    try std.testing.expectEqualStrings("Base", base_only.origin.inherited.owner);
    try std.testing.expect(!base_only.owner_has_docs);

    const changed = example.signals[1];
    try std.testing.expectEqual(@as(usize, 4), changed.arguments.len);

    const value = changed.arguments[0];
    try std.testing.expectEqualStrings("f64", value.type_use.scalar.?.public_type);
    try std.testing.expectEqualStrings("f64", value.type_use.publicZig(&planned.types));
    try std.testing.expectEqualStrings("f32", planned.types.resolved(value.type_use.type_id).zig);
    try std.testing.expect(!value.borrowed_object);

    const count = changed.arguments[1];
    try std.testing.expectEqualStrings("i32", count.type_use.publicZig(&planned.types));
    try std.testing.expectEqualStrings("i64", planned.types.resolved(count.type_use.type_id).zig);

    const node = changed.arguments[2];
    try std.testing.expect(node.borrowed_object);
    try std.testing.expectEqualStrings("*Node", node.type_use.publicZig(&planned.types));
    try std.testing.expectEqualStrings(
        "Node",
        planned.types.resolved(node.type_use.type_id).import_class.?,
    );

    const mode = changed.arguments[3];
    try std.testing.expect(mode.type_use.is_enum);
    try std.testing.expectEqualStrings("enums.Error", mode.type_use.publicZig(&planned.types));

    const base = planned.classes[0];
    try std.testing.expectEqual(@as(usize, 2), base.signals.len);
    try std.testing.expectEqualStrings("ready", base.signals[0].name);
    try std.testing.expectEqualStrings("Base ready.", base.signals[0].description.?);
}

test "build plans own and inherited class constants, properties and enums" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const classes = [_]model.Class{
        .{
            .name = "Base",
            .api_type = "core",
            .constants = &.{.{ .name = "BASE_FLAG", .value = 1, .description = "Base flag." }},
            .enums = &.{.{ .name = "BaseMode", .values = &.{.{ .name = "BASE_IDLE", .value = 0 }} }},
            .properties = &.{
                .{ .name = "base_value", .type = "int", .getter = "get_base_value", .setter = "set_base_value" },
                .{ .name = "base_mode", .type = "enum::Base.BaseMode" },
            },
        },
        .{
            .name = "Derived",
            .api_type = "core",
            .inherits = "Base",
            .constants = &.{
                .{ .name = "DERIVED_FLAG", .value = 2 },
                .{ .name = "BASE_FLAG", .value = 9 },
            },
            .enums = &.{.{ .name = "DerivedMode" }},
            .properties = &.{
                .{ .name = "derived_text", .type = "String" },
                .{ .name = "derived_multi", .type = "Base,-Derived" },
                .{ .name = "base_value", .type = "float" },
            },
        },
    };
    const schema: Schema = .{ .classes = &classes };
    const resolver = try TypeResolver.init(arena, schema, "f32", &.{"String"});
    const options: Options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = .float_32 },
        .output_dir = "out",
    };

    const planned = try build(arena, planTestApi(schema, &resolver, &.{}), options);
    try std.testing.expectEqual(@as(usize, 2), planned.classes.len);

    const derived = planned.classes[1];
    try std.testing.expectEqualStrings("Derived", derived.name);
    try std.testing.expectEqual(@as(usize, 2), derived.constants.len);
    try std.testing.expectEqual(@as(usize, 0), derived.constant_exposures.len);
    try std.testing.expectEqualStrings("DERIVED_FLAG", derived.constants[0].name);
    try std.testing.expectEqual(@as(i64, 2), derived.constants[0].value);
    try std.testing.expectEqualStrings("BASE_FLAG", derived.constants[1].name);
    try std.testing.expectEqual(@as(i64, 9), derived.constants[1].value);

    try std.testing.expectEqual(@as(usize, 2), derived.enums.len);
    try std.testing.expectEqualStrings("DerivedMode", derived.enums[0].name);
    try std.testing.expectEqualStrings("classes.core.Derived", derived.enums[0].binding_path);
    try std.testing.expectEqualStrings("BaseMode", derived.enums[1].name);
    try std.testing.expectEqualStrings("classes.core.Base", derived.enums[1].binding_path);

    try std.testing.expectEqual(@as(usize, 3), derived.properties.len);
    try std.testing.expectEqual(@as(usize, 1), derived.property_exposures.len);
    try std.testing.expectEqualStrings("derived_text", derived.properties[0].name);
    try std.testing.expectEqualStrings(
        "builtins.String",
        planned.types.resolved(derived.properties[0].type_use.?.type_id).zig,
    );
    try std.testing.expectEqualStrings("derived_multi", derived.properties[1].name);
    try std.testing.expect(derived.properties[1].type_use == null);
    try std.testing.expectEqualStrings("base_value", derived.properties[2].name);
    try std.testing.expectEqualStrings(
        "f32",
        planned.types.resolved(derived.properties[2].type_use.?.type_id).zig,
    );
    const base_mode_property = exposedProperty(planned.classes, derived.property_exposures[0]);
    try std.testing.expectEqualStrings("base_mode", base_mode_property.name);
    try std.testing.expectEqualStrings("Base", base_mode_property.origin.inherited.owner);
    const base_mode = base_mode_property.type_use.?;
    try std.testing.expect(base_mode.is_enum);
    try std.testing.expectEqualStrings("Base.BaseMode", planned.types.resolved(base_mode.type_id).zig);
    try std.testing.expectEqualStrings("Base", planned.types.resolved(base_mode.type_id).import_class.?);

    const base = planned.classes[0];
    try std.testing.expectEqual(@as(usize, 1), base.constants.len);
    try std.testing.expectEqual(@as(i64, 1), base.constants[0].value);
    try std.testing.expectEqual(@as(usize, 1), base.enums.len);
    try std.testing.expectEqualStrings("classes.core.Base", base.enums[0].binding_path);
    try std.testing.expectEqual(@as(usize, 2), base.properties.len);
}

test "planning fails closed on unknown singleton types" {
    const src =
        \\{
        \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
        \\  "builtin_class_sizes": [{ "build_configuration": "float_64", "sizes": [] }],
        \\  "classes": [{ "name": "Engine" }],
        \\  "singletons": [{ "name": "Broken", "type": "Missing" }]
        \\}
    ;

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try Schema.parse(arena, src);
    const catalog = try builtin_catalog.collect(arena, parsed.value, .float_64);
    const api = try Api.init(arena, parsed.value, .float_64, catalog);
    const options: Options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = .float_64 },
        .output_dir = "out",
    };
    try std.testing.expectError(error.UnknownSingletonType, build(arena, api, options));
}

test "planned inline defaults render math, primitive and enum literals" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var pool: TypePool = .init(arena);

    const vector_use: TypeUse = .{
        .type_id = try pool.intern(.{
            .ref = .{ .builtin = "Vector2" },
            .zig = "builtins.Vector2",
        }),
    };
    const vector = try planDefault(arena, &pool, vector_use, "Vector2", "Vector2(1, 2)");
    try std.testing.expect(vector.inline_default);
    try std.testing.expectEqualStrings("builtins.Vector2{ .x = 1, .y = 2 }", vector.inline_zig.?);

    const int_use: TypeUse = .{
        .type_id = try pool.intern(.{ .ref = .integer, .zig = "i64" }),
    };
    const integer = try planDefault(arena, &pool, int_use, "int", "0");
    try std.testing.expect(integer.inline_default);
    try std.testing.expectEqualStrings("0", integer.inline_zig.?);

    const enum_use: TypeUse = .{
        .type_id = try pool.intern(.{
            .ref = .{ .enum_ref = .{ .name = "Error" } },
            .zig = "enums.Error",
        }),
        .is_enum = true,
    };
    const enumeration = try planDefault(arena, &pool, enum_use, "enum::Error", "2");
    try std.testing.expect(enumeration.inline_default);
    try std.testing.expectEqualStrings("@as(enums.Error, @fromBackingInt(@intCast(2)))", enumeration.inline_zig.?);

    const owned = try planDefault(arena, &pool, vector_use, "RID", "RID()");
    try std.testing.expect(!owned.inline_default);
    try std.testing.expect(owned.inline_zig == null);
}

test "build resolves layout, self-type, defaults, enum facts, imports and globals" {
    const src =
        \\{
        \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
        \\  "builtin_class_sizes": [
        \\    {
        \\      "build_configuration": "float_32",
        \\      "sizes": [
        \\        { "name": "Vector2", "size": 8 },
        \\        { "name": "Vector3", "size": 12 },
        \\        { "name": "AABB", "size": 24 },
        \\        { "name": "String", "size": 8 }
        \\      ]
        \\    }
        \\  ],
        \\  "builtin_class_member_offsets": [
        \\    {
        \\      "build_configuration": "float_32",
        \\      "classes": [
        \\        {
        \\          "name": "AABB",
        \\          "members": [
        \\            { "member": "position", "offset": 0, "meta": "Vector3" },
        \\            { "member": "size", "offset": 12, "meta": "Vector3" }
        \\          ]
        \\        },
        \\        {
        \\          "name": "Vector2",
        \\          "members": [
        \\            { "member": "x", "offset": 0, "meta": "float" },
        \\            { "member": "y", "offset": 4, "meta": "float" }
        \\          ]
        \\        }
        \\      ]
        \\    }
        \\  ],
        \\  "builtin_classes": [
        \\    { "name": "bool" },
        \\    { "name": "Vector2", "members": [{ "name": "x", "type": "float" }] },
        \\    { "name": "Vector3" },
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
        \\        },
        \\        {
        \\          "name": "split",
        \\          "return_type": "float",
        \\          "hash": 4,
        \\          "arguments": [
        \\            { "name": "p_delimiter", "type": "AABB", "default_value": "AABB()" },
        \\            { "name": "p_allow_empty", "type": "bool", "default_value": "true" },
        \\            { "name": "p_mode", "type": "enum::Error", "default_value": "0" }
        \\          ]
        \\        },
        \\        { "name": "call", "return_type": "Variant", "is_vararg": true, "hash": 5 },
        \\        { "name": "get_node", "return_type": "Node*", "hash": 6 }
        \\      ],
        \\      "constructors": [
        \\        { "index": 0, "arguments": [{ "name": "from", "type": "Vector3" }] }
        \\      ],
        \\      "operators": [
        \\        { "name": "==", "right_type": "AABB", "return_type": "bool" }
        \\      ]
        \\    },
        \\    { "name": "String" }
        \\  ],
        \\  "classes": [{ "name": "Node" }],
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

    const parsed = try Schema.parse(std.testing.allocator, src);
    defer parsed.deinit();
    const resolver = try TypeResolver.init(arena, parsed.value, "f32", &.{ "Vector2", "Vector3", "AABB" });
    const catalog = try builtin_catalog.collect(arena, parsed.value, .float_32);
    const options: Options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = .float_32 },
        .output_dir = "out",
    };

    const planned = try build(arena, planTestApi(parsed.value, &resolver, catalog), options);
    try std.testing.expectEqual(@as(usize, 4), planned.builtins.len);
    try std.testing.expectEqual(@as(usize, 1), planned.globals.constants.len);
    try std.testing.expectEqualStrings("uint8_max", planned.globals.constants[0].name);
    try std.testing.expectEqual(@as(usize, 2), planned.globals.enums.len);
    try std.testing.expectEqualStrings("Error", planned.globals.enums[0].name);

    const vector2 = planned.builtins[0];
    try std.testing.expectEqualStrings("Vector2", vector2.name);
    try std.testing.expectEqual(@as(?usize, 8), vector2.size);
    try std.testing.expect(vector2.top_level);
    try std.testing.expectEqualStrings("builtins.Vector2", vector2.self_type);
    try std.testing.expectEqual(@as(usize, 2), vector2.layout.?.len);
    try std.testing.expectEqualStrings("f32", vector2.layout.?[0].member_type.primitiveZig().?);
    try std.testing.expect(vector2.layout.?[0].type_id == null);

    const aabb = planned.builtins[2];
    try std.testing.expectEqualStrings("AABB", aabb.name);
    try std.testing.expectEqual(@as(?usize, 24), aabb.size);
    try std.testing.expect(aabb.top_level);
    try std.testing.expectEqualStrings("builtins.AABB", aabb.self_type);

    const string = planned.builtins[3];
    try std.testing.expectEqualStrings("String", string.name);
    try std.testing.expect(!string.top_level);
    try std.testing.expectEqualStrings("String", string.self_type);

    const layout = aabb.layout orelse return error.MissingLayout;
    try std.testing.expectEqual(@as(usize, 2), layout.len);
    try std.testing.expectEqualStrings("position", layout[0].name);
    try std.testing.expectEqual(@as(usize, 0), layout[0].offset);
    try std.testing.expectEqualStrings("Origin.", layout[0].doc.?);
    try std.testing.expect(layout[0].type_id != null);
    try std.testing.expectEqualStrings("builtins.Vector3", planned.types.resolved(layout[0].type_id.?).zig);

    try std.testing.expectEqual(@as(usize, 6), aabb.methods.len);
    const abs = aabb.methods[0];
    try std.testing.expectEqualStrings("builtins.AABB", planned.types.resolved(abs.returns.type_id).zig);
    try std.testing.expect(!abs.has_options);
    try std.testing.expectEqualStrings("f32", planned.types.resolved(aabb.methods[1].returns.type_id).zig);

    const flag = aabb.methods[2];
    try std.testing.expect(flag.arguments[0].type_use.is_enum);
    try std.testing.expect(!flag.arguments[0].type_use.is_bitfield);
    try std.testing.expectEqualStrings(
        "enums.Error",
        planned.types.resolved(flag.arguments[0].type_use.type_id).zig,
    );
    try std.testing.expect(flag.arguments[1].type_use.is_enum);
    try std.testing.expect(flag.arguments[1].type_use.is_bitfield);
    try std.testing.expectEqual(@as(u8, 64), flag.arguments[1].type_use.bitfield_bits);

    const split = aabb.methods[3];
    try std.testing.expect(split.has_options);
    try std.testing.expect(!split.arguments[0].default.?.inline_default);
    try std.testing.expect(split.arguments[1].default.?.inline_default);
    try std.testing.expect(split.arguments[2].default.?.inline_default);
    try std.testing.expect(!aabb.methods[4].has_options);
    try std.testing.expectEqualStrings(
        "?*classes.Node",
        planned.types.resolved(aabb.methods[5].returns.type_id).zig,
    );

    try std.testing.expect(aabb.imports.enums);
    try std.testing.expect(aabb.imports.classes);
    try std.testing.expect(!aabb.imports.native);

    try std.testing.expectEqual(@as(usize, 1), aabb.constructors.len);
    try std.testing.expectEqualStrings(
        "builtins.Vector3",
        planned.types.resolved(aabb.constructors[0].arguments[0].type_use.type_id).zig,
    );

    try std.testing.expectEqual(@as(usize, 1), aabb.operators.len);
    try std.testing.expectEqualStrings("builtins.AABB", planned.types.resolved(aabb.operators[0].right.?.type_id).zig);
    try std.testing.expectEqualStrings("bool", planned.types.resolved(aabb.operators[0].returns.type_id).zig);
}

test "build resolves native structures, singletons and utility signatures" {
    const src =
        \\{
        \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
        \\  "classes": [
        \\    { "name": "Object", "api_type": "core" },
        \\    { "name": "Engine", "api_type": "core" }
        \\  ],
        \\  "native_structures": [
        \\    { "name": "AudioFrame", "format": "float left = 0.f;float right" }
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
        \\    { "name": "error_name", "return_type": "enum::Error", "category": "general", "hash": 2 },
        \\    { "name": "mask", "return_type": "bitfield::MouseButtonMask", "category": "general", "hash": 3 }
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

    const parsed = try Schema.parse(std.testing.allocator, src);
    defer parsed.deinit();
    const resolver = try TypeResolver.init(arena, parsed.value, "f32", &.{});
    const options: Options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = .float_32 },
        .output_dir = "out",
    };

    const planned = try build(arena, planTestApi(parsed.value, &resolver, &.{}), options);

    try std.testing.expectEqual(@as(usize, 1), planned.native_structures.len);
    const audio_frame = planned.native_structures[0];
    try std.testing.expectEqualStrings("AudioFrame", audio_frame.name);
    try std.testing.expectEqual(@as(usize, 2), audio_frame.members.len);

    try std.testing.expectEqual(@as(usize, 1), planned.singletons.len);
    try std.testing.expectEqualStrings("Engine", planned.singletons[0].name);
    try std.testing.expectEqualStrings("core.Engine", planned.singletons[0].class_path);

    try std.testing.expectEqual(@as(usize, 3), planned.utility_functions.len);
    const sin = planned.utility_functions[0];
    try std.testing.expectEqual(@as(usize, 1), sin.arguments.len);
    try std.testing.expectEqualStrings("f64", sin.arguments[0].type_use.scalar.?.public_type);
    try std.testing.expectEqualStrings("f64", planned.types.resolved(sin.arguments[0].type_use.type_id).zig);
    try std.testing.expectEqualStrings("f64", sin.returns.scalar.?.public_type);

    const error_name = planned.utility_functions[1];
    try std.testing.expect(error_name.returns.is_enum);
    try std.testing.expectEqualStrings("enums.Error", planned.types.resolved(error_name.returns.type_id).zig);

    const mask = planned.utility_functions[2];
    try std.testing.expect(mask.returns.is_enum);
    try std.testing.expect(mask.returns.is_bitfield);
    try std.testing.expectEqual(@as(u8, 64), mask.returns.bitfield_bits);
}

test "build plans class shells, ordered wrappers, options and resolved class types" {
    const src =
        \\{
        \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
        \\  "builtin_classes": [{ "name": "String" }, { "name": "Vector2" }],
        \\  "classes": [
        \\    {
        \\      "name": "Node",
        \\      "api_type": "core",
        \\      "inherits": "RefCounted",
        \\      "brief_description": "Scene graph node.",
        \\      "description": "Base class for scene objects.",
        \\      "methods": [
        \\        { "name": "get_name", "return_value": { "type": "String" }, "hash": 1 },
        \\        {
        \\          "name": "set_name",
        \\          "arguments": [{ "name": "p_name", "type": "String" }],
        \\          "hash": 2
        \\        },
        \\        {
        \\          "name": "set_mode",
        \\          "arguments": [{ "name": "p_mode", "type": "enum::Node.Mode" }],
        \\          "hash": 3
        \\        },
        \\        {
        \\          "name": "ignore_mouse",
        \\          "arguments": [{ "name": "p_mask", "type": "bitfield::MouseButtonMask" }],
        \\          "hash": 4
        \\        },
        \\        { "name": "release", "hash": 5 }
        \\      ],
        \\      "enums": [
        \\        { "name": "Mode", "values": [{ "name": "MODE_A", "value": 1 }] }
        \\      ]
        \\    },
        \\    {
        \\      "name": "RefCounted",
        \\      "api_type": "core",
        \\      "is_refcounted": true,
        \\      "methods": [{ "name": "release", "hash": 6 }]
        \\    },
        \\    {
        \\      "name": "Resource",
        \\      "api_type": "core",
        \\      "inherits": "RefCounted",
        \\      "is_refcounted": true,
        \\      "is_instantiable": true,
        \\      "methods": [
        \\        {
        \\          "name": "duplicate",
        \\          "is_const": true,
        \\          "return_value": { "type": "Resource" },
        \\          "hash": 7
        \\        },
        \\        { "name": "take_node", "return_value": { "type": "Node" }, "hash": 8 },
        \\        {
        \\          "name": "_ready",
        \\          "is_virtual": true,
        \\          "hash": 9,
        \\          "arguments": [
        \\            { "name": "p_delta", "type": "float" },
        \\            { "name": "p_owner", "type": "Node" }
        \\          ]
        \\        },
        \\        { "name": "_process", "is_virtual": true, "is_required": true, "hash": 10 },
        \\        {
        \\          "name": "load",
        \\          "hash": 11,
        \\          "arguments": [
        \\            { "name": "p_path", "type": "String" },
        \\            { "name": "p_flag", "type": "int", "meta": "int32", "default_value": "0" },
        \\            { "name": "p_vec", "type": "Vector2", "default_value": "Vector2(1, 2)" },
        \\            { "name": "p_label", "type": "String", "default_value": "String()" }
        \\          ]
        \\        }
        \\      ]
        \\    }
        \\  ],
        \\  "singletons": [{ "name": "Engine", "type": "Node" }],
        \\  "global_enums": [
        \\    {
        \\      "name": "MouseButtonMask",
        \\      "is_bitfield": true,
        \\      "values": [{ "name": "LEFT", "value": 1 }, { "name": "RIGHT", "value": 2 }]
        \\    }
        \\  ]
        \\}
    ;

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const parsed = try Schema.parse(std.testing.allocator, src);
    defer parsed.deinit();
    const resolver = try TypeResolver.init(arena, parsed.value, "f32", &.{ "String", "Vector2" });
    const options: Options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = .float_32 },
        .output_dir = "out",
    };

    const planned = try build(arena, planTestApi(parsed.value, &resolver, &.{}), options);
    try std.testing.expectEqual(@as(usize, 3), planned.classes.len);
    try std.testing.expectEqualStrings("Node", planned.classes[0].name);
    try std.testing.expectEqualStrings("RefCounted", planned.classes[1].name);
    try std.testing.expectEqualStrings("Resource", planned.classes[2].name);

    const node = planned.classes[0];
    try std.testing.expectEqualStrings("core", node.api_type.?);
    try std.testing.expectEqualStrings("RefCounted", node.inherits.?);
    try std.testing.expect(node.is_singleton);
    try std.testing.expect(!node.is_instantiable);
    try std.testing.expect(!node.is_refcounted);
    try std.testing.expectEqualStrings("Scene graph node.", node.docs.brief.?);
    try std.testing.expectEqualStrings("Base class for scene objects.", node.docs.description.?);
    try std.testing.expectEqualStrings("classes/core/node.zig", node.path);
    try std.testing.expectEqualStrings(node.path, node.custom_path);
    try std.testing.expectEqualStrings("classes.core.Node", node.binding_path);
    try std.testing.expectEqual(@as(usize, 1), node.ancestors.len);
    try std.testing.expectEqualStrings("RefCounted", node.ancestors[0]);
    try std.testing.expectEqualStrings("Node", node.zig_class_name);
    try std.testing.expectEqualStrings("../../", node.root_prefix);
    try std.testing.expectEqual(@as(usize, 2), node.template_ancestry.len);
    try std.testing.expectEqualStrings("Node", node.template_ancestry[0]);
    try std.testing.expectEqualStrings("RefCounted", node.template_ancestry[1]);

    try std.testing.expectEqual(@as(usize, 2), node.imports.entries.len);
    try std.testing.expectEqualStrings("RefCounted", node.imports.entries[0].name);
    try std.testing.expectEqualStrings("Node", node.imports.entries[1].name);
    try std.testing.expect(node.imports.enums);
    try std.testing.expect(!node.imports.native);

    try std.testing.expectEqual(@as(usize, 5), node.methods.len);
    try std.testing.expectEqualStrings("getName", node.methods[0].zig_name);
    try std.testing.expect(node.methods[0].origin == .own);
    try std.testing.expectEqualStrings("builtins.String", node.methods[0].returns.type_use.publicZig(&planned.types));
    try std.testing.expectEqualStrings("release", node.methods[4].zig_name);

    const mode = node.methods[2].arguments[0];
    try std.testing.expect(mode.type_use.is_enum);
    try std.testing.expect(!mode.type_use.is_bitfield);
    try std.testing.expectEqualStrings("Node.Mode", mode.type_use.publicZig(&planned.types));

    const mask = node.methods[3].arguments[0];
    try std.testing.expect(mask.type_use.is_enum);
    try std.testing.expect(mask.type_use.is_bitfield);
    try std.testing.expectEqual(@as(u8, 32), mask.type_use.bitfield_bits);

    const resource = planned.classes[2];
    try std.testing.expect(resource.is_instantiable);
    try std.testing.expect(resource.is_refcounted);
    try std.testing.expectEqual(@as(usize, 4), resource.methods.len);
    try std.testing.expectEqual(@as(usize, 1), resource.method_exposures.len);
    try std.testing.expectEqualStrings("duplicate", resource.methods[0].zig_name);
    try std.testing.expect(resource.methods[0].is_const);
    try std.testing.expect(resource.methods[0].returns.is_refcounted_class);
    try std.testing.expectEqualStrings("Resource", resource.methods[0].returns.ref_class.?);
    try std.testing.expect(!resource.methods[1].returns.is_refcounted_class);
    try std.testing.expectEqualStrings("?*Node", resource.methods[1].returns.type_use.publicZig(&planned.types));

    try std.testing.expect(resource.methods[2].is_virtual);
    try std.testing.expectEqualStrings("_ready", resource.methods[2].zig_name);
    try std.testing.expectEqual(@as(usize, 1), resource.ancestors.len);
    const resource_release = exposedMethod(planned.classes, resource.method_exposures[0]);
    try std.testing.expect(resource_release.origin == .inherited);
    try std.testing.expectEqual(@as(usize, 0), resource_release.origin.inherited.ancestor_index);
    try std.testing.expectEqualStrings("RefCounted", resource_release.origin.inherited.owner_zig);
    try std.testing.expectEqualStrings("RefCounted", resource_release.origin.inherited.doc_owner);
    try std.testing.expectEqualStrings("release", resource_release.origin.inherited.doc_symbol);

    try std.testing.expectEqual(@as(usize, 2), resource.virtuals.len);
    const ready_virtual = resource.virtuals[0];
    try std.testing.expectEqualStrings("_ready", ready_virtual.zig_name);
    try std.testing.expect(!ready_virtual.required);
    try std.testing.expectEqual(@as(usize, 2), ready_virtual.arguments.len);
    try std.testing.expectEqualStrings(
        "f32",
        ready_virtual.arguments[0].type_use.publicZig(&planned.types),
    );
    try std.testing.expectEqualStrings(
        "*Node",
        ready_virtual.arguments[1].type_use.publicZig(&planned.types),
    );
    try std.testing.expectEqualStrings(
        "Node",
        planned.types.resolved(ready_virtual.arguments[1].type_use.type_id).import_class.?,
    );
    try std.testing.expectEqualStrings("void", ready_virtual.returns.publicZig(&planned.types));
    try std.testing.expectEqualStrings("_process", resource.virtuals[1].zig_name);
    try std.testing.expect(resource.virtuals[1].required);
    try std.testing.expectEqual(@as(usize, 0), node.virtuals.len);

    const load = resource.methods[3];
    const load_options = load.options orelse return error.MissingOptions;
    try std.testing.expectEqualStrings("LoadOptions", load.options_name.?);
    try std.testing.expectEqual(@as(usize, 3), load_options.fields.len);
    try std.testing.expectEqualStrings("p_flag", load_options.fields[0].name);
    try std.testing.expect(load_options.fields[0].inline_default);
    try std.testing.expectEqualStrings("0", load_options.fields[0].inline_zig.?);
    try std.testing.expectEqualStrings("i32", load_options.fields[0].type_use.publicZig(&planned.types));
    try std.testing.expectEqualStrings("i64", planned.types.resolved(load_options.fields[0].type_use.type_id).zig);
    try std.testing.expectEqualStrings(
        "builtins.Vector2{ .x = 1, .y = 2 }",
        load_options.fields[1].inline_zig.?,
    );
    try std.testing.expect(!load_options.fields[2].inline_default);
    try std.testing.expect(load_options.fields[2].inline_zig == null);
}

pub fn planTestApi(schema: Schema, resolver: *const TypeResolver, catalog: []const builtin_catalog.Entry) Api {
    return .{
        .schema = schema,
        .config = .float_32,
        .catalog = catalog,
        .resolver = resolver.*,
        .header_report = .{},
    };
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const benchmark = @import("../benchmark.zig");
const defaults_emit = @import("../emit/defaults.zig");
const model = @import("../model/Api.zig");
const Api = model.Api;
const Schema = model.Schema;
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
const TypePool = type_pool.TypePool;
const type_resolver = @import("../model/types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const Options = @import("../codegen/Options.zig");
const type_mapping = @import("../codegen/type_mapping.zig");

const plan_mod = @import("../codegen/plan.zig");
const Plan = plan_mod.Plan;
const Declaration = plan_mod.Declaration;
const GlobalEnum = plan_mod.GlobalEnum;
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
const Class = plan_mod.Class;
const ClassMethodExposure = plan_mod.ClassMethodExposure;
const exposedMethod = plan_mod.exposedMethod;
const ClassImports = plan_mod.ClassImports;
const ClassImport = plan_mod.ClassImport;
const ClassConstant = plan_mod.ClassConstant;
const ClassEnum = plan_mod.ClassEnum;
const ClassProperty = plan_mod.ClassProperty;
const ClassConstantExposure = plan_mod.ClassConstantExposure;
const exposedConstant = plan_mod.exposedConstant;
const ClassPropertyExposure = plan_mod.ClassPropertyExposure;
const exposedProperty = plan_mod.exposedProperty;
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
const ClassOptions = plan_mod.ClassOptions;
const OptionField = plan_mod.OptionField;

const plan_build = @import("../codegen/plan/build.zig");
const template_mod = @import("../codegen/templates.zig");

fn build(arena: Allocator, api: Api, options: Options) !Plan {
    const templates = try template_mod.load(arena, std.testing.io, Options.default_custom_root);
    return plan_build.build(arena, std.testing.io, api, options, &templates);
}

const projectBuiltinMembers = plan_build.projectBuiltinMembers;

const plan_defaults = @import("../codegen/plan/build/defaults.zig");
const planDefault = plan_defaults.planDefault;
