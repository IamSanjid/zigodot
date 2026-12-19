test "both plans project the same lowered declaration facts" {
    const src =
        \\{
        \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
        \\  "builtin_class_sizes": [
        \\    {
        \\      "build_configuration": "float_64",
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
        \\      "build_configuration": "float_64",
        \\      "classes": [
        \\        {
        \\          "name": "Vector2",
        \\          "members": [
        \\            { "member": "x", "offset": 0, "meta": "float" },
        \\            { "member": "y", "offset": 4, "meta": "float" }
        \\          ]
        \\        },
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
        \\    {
        \\      "name": "Vector2",
        \\      "methods": [
        \\        { "name": "dot", "return_type": "float", "hash": 1, "arguments": [{ "name": "p_with", "type": "Vector2" }] },
        \\        { "name": "normalized", "return_type": "Vector2", "hash": 2 },
        \\        {
        \\          "name": "call",
        \\          "return_type": "void",
        \\          "is_vararg": true,
        \\          "hash": 3,
        \\          "arguments": [{ "name": "p_level", "type": "int" }]
        \\        }
        \\      ]
        \\    },
        \\    { "name": "Vector3" },
        \\    {
        \\      "name": "AABB",
        \\      "members": [{ "name": "position", "type": "Vector3", "description": "Origin." }],
        \\      "constructors": [
        \\        {
        \\          "index": 0,
        \\          "arguments": [
        \\            { "name": "p_position", "type": "Vector3" },
        \\            { "name": "p_size", "type": "Vector3" }
        \\          ]
        \\        }
        \\      ],
        \\      "operators": [{ "name": "+", "right_type": "AABB", "return_type": "AABB" }]
        \\    },
        \\    { "name": "String" }
        \\  ],
        \\  "classes": [
        \\    {
        \\      "name": "Object",
        \\      "api_type": "core",
        \\      "brief_description": "Base object.",
        \\      "description": "Root of the class hierarchy.",
        \\      "is_instantiable": true,
        \\      "constants": [{ "name": "NOTIFICATION_POSTINITIALIZE", "value": 0, "description": "Sent when created." }],
        \\      "enums": [{ "name": "ConnectFlags", "is_bitfield": true, "values": [{ "name": "CONNECT_DEFERRED", "value": 1 }] }],
        \\      "properties": [
        \\        { "name": "name", "type": "String", "getter": "get_name", "setter": "set_name", "description": "Instance name." },
        \\        { "name": "multi_type", "type": "Object,-Node" }
        \\      ],
        \\      "signals": [
        \\        { "name": "script_changed", "description": "Emitted when the script changes." },
        \\        { "name": "property_list_changed" }
        \\      ],
        \\      "methods": [
        \\        { "name": "_init", "is_virtual": true, "hash": 1, "return_value": { "type": "void" }, "arguments": [{ "name": "p_value", "type": "int" }] },
        \\        { "name": "get_instance_id", "hash": 2, "return_value": { "type": "int" }, "arguments": [{ "name": "p_default", "type": "int", "default_value": "0" }] },
        \\        { "name": "_notification", "is_virtual": true, "is_required": true, "hash": 3, "return_value": { "type": "void" } }
        \\      ]
        \\    },
        \\    {
        \\      "name": "Node",
        \\      "api_type": "scene",
        \\      "inherits": "Object",
        \\      "brief_description": "Scene node.",
        \\      "description": "A node in the scene tree.",
        \\      "is_instantiable": true,
        \\      "constants": [{ "name": "READ_ONLY", "value": 1 }],
        \\      "enums": [{ "name": "ProcessMode", "values": [{ "name": "PROCESS_MODE_INHERIT", "value": 0 }] }],
        \\      "properties": [
        \\        { "name": "node_index", "type": "int", "index": 3 },
        \\        { "name": "name", "type": "String" }
        \\      ],
        \\      "signals": [
        \\        { "name": "ready", "arguments": [{ "name": "p_id", "type": "int" }] },
        \\        { "name": "script_changed", "arguments": [{ "name": "p_script", "type": "String" }] }
        \\      ],
        \\      "methods": [
        \\        { "name": "_notification", "is_virtual": true, "hash": 4, "return_value": { "type": "void" } },
        \\        { "name": "_process", "is_virtual": true, "hash": 5, "arguments": [{ "name": "p_delta", "type": "float" }] },
        \\        { "name": "call_it", "is_vararg": true, "hash": 6, "arguments": [{ "name": "p_arg", "type": "int" }] }
        \\      ]
        \\    },
        \\    { "name": "Engine", "api_type": "core", "inherits": "Object", "brief_description": "Engine singleton." },
        \\    { "name": "Internal", "brief_description": "Root class.", "is_refcounted": true }
        \\  ],
        \\  "native_structures": [{ "name": "Owner", "format": "Object* p_owner;float weight" }],
        \\  "singletons": [{ "name": "Engine", "type": "Engine" }],
        \\  "utility_functions": [
        \\    { "name": "sin", "return_type": "float", "category": "math", "hash": 1, "arguments": [{ "name": "p_angle", "type": "float" }] }
        \\  ],
        \\  "global_constants": [{ "name": "uint8_max", "value": 255 }],
        \\  "global_enums": [{ "name": "Error" }]
        \\}
    ;
    const config: BuildConfiguration = .float_64;

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const parsed = try Schema.parse(arena, src);
    const catalog = try builtin_catalog.collect(arena, parsed.value, config);
    const bindgen_api = try Api.init(arena, parsed.value, config, catalog);
    const codegen_api = try Api.init(arena, parsed.value, config, catalog);

    const io = std.testing.io;
    const bindgen_templates_set = try bindgen_templates.load(arena, io, bindgen_options.default_custom_root);
    const bindgen_planned = try bindgen_plan_build.build(arena, io, bindgen_api, bindgen_options{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = config },
        .interface_json = "interface.json",
        .output_dir = "bindgen-out",
    }, &bindgen_templates_set);
    const codegen_templates_set = try codegen_templates.load(arena, io, codegen_options.default_custom_root);
    const codegen_planned = try codegen_plan_build.build(arena, io, codegen_api, codegen_options{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = config },
        .output_dir = "codegen-out",
    }, &codegen_templates_set);

    try std.testing.expectEqual(bindgen_planned.declarations.len, codegen_planned.declarations.len);
    for (bindgen_planned.declarations, codegen_planned.declarations) |bindgen_entry, codegen_entry| {
        try std.testing.expectEqual(
            std.meta.activeTag(bindgen_entry),
            std.meta.activeTag(codegen_entry),
        );
    }

    try std.testing.expectEqualStrings("uint8_max", bindgen_planned.globals.constants[0].name);
    try std.testing.expectEqualStrings("uint8_max", codegen_planned.globals.constants[0].name);
    try std.testing.expectEqualStrings("Error", bindgen_planned.globals.enums[0].name);
    try std.testing.expectEqualStrings("Error", codegen_planned.globals.enums[0].name);

    try std.testing.expectEqual(@as(usize, 2), bindgen_planned.native_structures[0].members.len);
    try std.testing.expectEqual(
        bindgen_planned.native_structures[0].members.len,
        codegen_planned.native_structures[0].members.len,
    );
    try std.testing.expectEqualStrings("*classes.core.Object", bindgen_planned.native_structures[0].members[0].zig);
    try std.testing.expectEqualStrings("f32", bindgen_planned.native_structures[0].members[1].zig);
    try std.testing.expectEqualStrings(
        bindgen_planned.native_structures[0].members[0].zig,
        codegen_planned.native_structures[0].members[0].zig,
    );
    try std.testing.expectEqualStrings(
        bindgen_planned.native_structures[0].members[1].zig,
        codegen_planned.native_structures[0].members[1].zig,
    );
    try std.testing.expectEqual(
        std.meta.Tag(lowered.NativeMemberType).class,
        std.meta.activeTag(codegen_planned.native_structures[0].members[0].type),
    );
    try std.testing.expectEqual(
        std.meta.Tag(lowered.NativeMemberType).primitive,
        std.meta.activeTag(codegen_planned.native_structures[0].members[1].type),
    );

    try std.testing.expectEqual(
        bindgen_planned.native_structures[0].members[0].semantic_id.?,
        codegen_planned.native_structures[0].members[0].semantic_id.?,
    );
    try std.testing.expectEqual(
        bindgen_planned.native_structures[0].members[1].semantic_id.?,
        codegen_planned.native_structures[0].members[1].semantic_id.?,
    );
    try std.testing.expect(type_ref.eql(
        bindgen_planned.types.semantic.ref(
            bindgen_planned.native_structures[0].members[0].semantic_id.?,
        ),
        .{ .class_ptr = .{ .name = "Object", .nullable = false } },
    ));
    try std.testing.expect(type_ref.eql(
        bindgen_planned.types.semantic.ref(
            bindgen_planned.native_structures[0].members[1].semantic_id.?,
        ),
        .{ .native_primitive = "f32" },
    ));

    try std.testing.expectEqual(@as(usize, 4), bindgen_planned.builtins.len);
    try std.testing.expectEqual(bindgen_planned.builtins.len, codegen_planned.builtins.len);
    for (bindgen_planned.builtins, codegen_planned.builtins) |bindgen_builtin, codegen_builtin| {
        try std.testing.expectEqualStrings(bindgen_builtin.name, codegen_builtin.name);
        try std.testing.expectEqual(@as(?usize, bindgen_builtin.size), codegen_builtin.size);
        try std.testing.expectEqual(bindgen_builtin.alignment, codegen_builtin.alignment);
        try std.testing.expectEqual(bindgen_builtin.layout == null, codegen_builtin.layout == null);
    }
    const string_builtin = bindgen_planned.builtins[3];
    try std.testing.expectEqualStrings("String", string_builtin.name);
    try std.testing.expect(string_builtin.layout == null);
    try std.testing.expect(codegen_planned.builtins[3].layout == null);
    const bindgen_aabb = bindgen_planned.builtins[2].layout.?;
    const codegen_aabb = codegen_planned.builtins[2].layout.?;
    try std.testing.expectEqual(bindgen_aabb.len, codegen_aabb.len);
    try std.testing.expectEqualStrings("position", bindgen_aabb[0].name);
    try std.testing.expectEqualStrings("position", codegen_aabb[0].name);
    try std.testing.expectEqual(bindgen_aabb[0].offset, codegen_aabb[0].offset);
    try std.testing.expectEqualStrings("Origin.", bindgen_aabb[0].doc.?);
    try std.testing.expectEqualStrings("Origin.", codegen_aabb[0].doc.?);
    try std.testing.expectEqual(
        std.meta.activeTag(bindgen_aabb[0].member_type),
        std.meta.activeTag(codegen_aabb[0].member_type),
    );
    try std.testing.expectEqualStrings(
        "Vector3",
        bindgen_planned.types.resolved(bindgen_aabb[0].type_id.?).zig,
    );
    try std.testing.expectEqualStrings(
        "builtins.Vector3",
        codegen_planned.types.resolved(codegen_aabb[0].type_id.?).zig,
    );
    try std.testing.expectEqualStrings("Vector3", bindgen_aabb[1].zigType(&bindgen_planned.types));
    try std.testing.expectEqualStrings(
        "builtins.Vector3",
        codegen_planned.types.resolved(codegen_aabb[1].type_id.?).zig,
    );

    try std.testing.expectEqual(bindgen_aabb[0].semantic_id.?, codegen_aabb[0].semantic_id.?);
    try std.testing.expectEqual(bindgen_aabb[1].semantic_id.?, codegen_aabb[1].semantic_id.?);
    try std.testing.expectEqual(
        bindgen_aabb[0].semantic_id.?,
        bindgen_planned.types.semantic.lookup(
            bindgen_planned.types.resolved(bindgen_aabb[0].type_id.?).ref,
        ).?,
    );
    try std.testing.expectEqual(
        codegen_aabb[0].semantic_id.?,
        codegen_planned.types.semantic.lookup(
            codegen_planned.types.resolved(codegen_aabb[0].type_id.?).ref,
        ).?,
    );
    try std.testing.expect(type_ref.eql(
        .{ .builtin = "Vector3" },
        bindgen_planned.types.semantic.ref(bindgen_aabb[0].semantic_id.?),
    ));

    for (bindgen_planned.builtins[0].layout.?) |member| {
        try std.testing.expect(member.semantic_id == null);
    }
    for (codegen_planned.builtins[0].layout.?) |member| {
        try std.testing.expect(member.semantic_id == null);
    }

    try std.testing.expectEqual(@as(usize, 3), bindgen_planned.builtins[0].methods.len);
    try std.testing.expectEqual(
        bindgen_planned.builtins[0].methods.len,
        codegen_planned.builtins[0].methods.len,
    );
    const bindgen_dot = bindgen_planned.builtins[0].methods[0];
    const codegen_dot = codegen_planned.builtins[0].methods[0];
    try std.testing.expectEqualStrings("dot", bindgen_dot.name);
    try std.testing.expectEqualStrings(bindgen_dot.name, codegen_dot.name);
    try std.testing.expectEqual(@as(usize, 1), bindgen_dot.arguments.len);
    try std.testing.expectEqual(bindgen_dot.arguments.len, codegen_dot.arguments.len);
    const bindgen_dot_argument = bindgen_dot.arguments[0];
    const codegen_dot_argument = codegen_dot.arguments[0];
    try std.testing.expectEqualStrings("p_with", bindgen_dot_argument.name);
    try std.testing.expectEqualStrings(
        "Vector2",
        bindgen_planned.types.resolved(bindgen_dot_argument.type_use.type_id).zig,
    );
    try std.testing.expectEqualStrings(
        "builtins.Vector2",
        codegen_planned.types.resolved(codegen_dot_argument.type_use.type_id).zig,
    );
    try std.testing.expect(type_ref.eql(
        bindgen_planned.types.resolved(bindgen_dot_argument.type_use.type_id).ref,
        codegen_planned.types.resolved(codegen_dot_argument.type_use.type_id).ref,
    ));

    try std.testing.expectEqualStrings("f32", bindgen_dot.returns.publicZig(&bindgen_planned.types));
    try std.testing.expectEqualStrings("f32", codegen_dot.returns.publicZig(&codegen_planned.types));

    const bindgen_vector2_id = bindgen_planned.types.semantic.lookup(
        bindgen_planned.types.resolved(bindgen_dot_argument.type_use.type_id).ref,
    ).?;
    const codegen_vector2_id = codegen_planned.types.semantic.lookup(
        codegen_planned.types.resolved(codegen_dot_argument.type_use.type_id).ref,
    ).?;
    try std.testing.expectEqual(bindgen_vector2_id, codegen_vector2_id);
    try std.testing.expectEqual(
        bindgen_planned.types.semantic.len(),
        codegen_planned.types.semantic.len(),
    );

    try std.testing.expect(bindgen_planned.types.semantic.lookup(
        .{ .native_primitive = "f32" },
    ) != null);

    const bindgen_normalized = bindgen_planned.builtins[0].methods[1];
    const codegen_normalized = codegen_planned.builtins[0].methods[1];
    try std.testing.expectEqualStrings(
        "Vector2",
        bindgen_planned.types.resolved(bindgen_normalized.returns.type_id).zig,
    );
    try std.testing.expectEqualStrings(
        "builtins.Vector2",
        codegen_planned.types.resolved(codegen_normalized.returns.type_id).zig,
    );
    try std.testing.expect(type_ref.eql(
        bindgen_planned.types.resolved(bindgen_normalized.returns.type_id).ref,
        codegen_planned.types.resolved(codegen_normalized.returns.type_id).ref,
    ));

    const bindgen_call = bindgen_planned.builtins[0].methods[2];
    const codegen_call = codegen_planned.builtins[0].methods[2];
    try std.testing.expectEqual(plan.VarargReturn.void, bindgen_call.vararg_return.?);
    try std.testing.expect(!bindgen_call.has_options);
    try std.testing.expect(!codegen_call.has_options);
    try std.testing.expectEqualStrings(
        "i64",
        bindgen_planned.types.resolved(bindgen_call.arguments[0].type_use.type_id).zig,
    );

    const bindgen_aabb_builtin = bindgen_planned.builtins[2];
    const codegen_aabb_builtin = codegen_planned.builtins[2];
    try std.testing.expectEqual(@as(usize, 1), bindgen_aabb_builtin.constructors.len);
    try std.testing.expectEqual(
        bindgen_aabb_builtin.constructors.len,
        codegen_aabb_builtin.constructors.len,
    );
    const bindgen_constructor = bindgen_aabb_builtin.constructors[0];
    const codegen_constructor = codegen_aabb_builtin.constructors[0];
    try std.testing.expectEqual(@as(usize, 2), bindgen_constructor.arguments.len);
    try std.testing.expectEqual(bindgen_constructor.arguments.len, codegen_constructor.arguments.len);
    try std.testing.expectEqualStrings(
        "Vector3",
        bindgen_planned.types.resolved(bindgen_constructor.arguments[0].type_use.type_id).zig,
    );
    try std.testing.expectEqualStrings(
        "builtins.Vector3",
        codegen_planned.types.resolved(codegen_constructor.arguments[0].type_use.type_id).zig,
    );
    try std.testing.expect(type_ref.eql(
        bindgen_planned.types.resolved(bindgen_constructor.arguments[0].type_use.type_id).ref,
        codegen_planned.types.resolved(codegen_constructor.arguments[0].type_use.type_id).ref,
    ));

    try std.testing.expectEqual(@as(usize, 1), bindgen_aabb_builtin.operators.len);
    try std.testing.expectEqual(bindgen_aabb_builtin.operators.len, codegen_aabb_builtin.operators.len);
    const bindgen_operator = bindgen_aabb_builtin.operators[0];
    const codegen_operator = codegen_aabb_builtin.operators[0];
    try std.testing.expectEqualStrings("+", bindgen_operator.name);
    try std.testing.expectEqualStrings(
        "AABB",
        bindgen_planned.types.resolved(bindgen_operator.returns.type_id).zig,
    );
    try std.testing.expectEqualStrings(
        "builtins.AABB",
        codegen_planned.types.resolved(codegen_operator.returns.type_id).zig,
    );
    try std.testing.expectEqualStrings(
        "AABB",
        bindgen_planned.types.resolved(bindgen_operator.right.?.type_id).zig,
    );
    try std.testing.expectEqualStrings(
        "builtins.AABB",
        codegen_planned.types.resolved(codegen_operator.right.?.type_id).zig,
    );
    try std.testing.expect(type_ref.eql(
        bindgen_planned.types.resolved(bindgen_operator.right.?.type_id).ref,
        codegen_planned.types.resolved(codegen_operator.right.?.type_id).ref,
    ));

    const optionalStrings = struct {
        fn expect(a: ?[]const u8, b: ?[]const u8) !void {
            try std.testing.expectEqual(a == null, b == null);
            if (a) |value| try std.testing.expectEqualStrings(value, b.?);
        }
    }.expect;

    try std.testing.expectEqual(@as(usize, 4), bindgen_planned.classes.len);
    try std.testing.expectEqual(bindgen_planned.classes.len, codegen_planned.classes.len);
    for (bindgen_planned.classes, codegen_planned.classes) |bindgen_class, codegen_class| {
        try std.testing.expectEqualStrings(bindgen_class.name, codegen_class.name);
        try std.testing.expectEqualStrings(bindgen_class.zig_class_name, codegen_class.zig_class_name);
        try std.testing.expectEqualStrings(bindgen_class.root_prefix, codegen_class.root_prefix);
        try std.testing.expectEqualStrings(bindgen_class.path, codegen_class.path);
        try std.testing.expectEqualStrings(bindgen_class.custom_path, codegen_class.custom_path);
        try optionalStrings(bindgen_class.api_type, codegen_class.api_type);
        try optionalStrings(bindgen_class.inherits, codegen_class.inherits);
        try optionalStrings(bindgen_class.docs.brief, codegen_class.docs.brief);
        try optionalStrings(bindgen_class.docs.description, codegen_class.docs.description);
        try std.testing.expectEqual(bindgen_class.is_singleton, codegen_class.is_singleton);
        try std.testing.expectEqual(bindgen_class.is_instantiable, codegen_class.is_instantiable);
        try std.testing.expectEqual(bindgen_class.is_refcounted, codegen_class.is_refcounted);
        try std.testing.expectEqual(bindgen_class.ancestors.len, codegen_class.ancestors.len);
        for (bindgen_class.ancestors, codegen_class.ancestors) |bindgen_ancestor, codegen_ancestor| {
            try std.testing.expectEqualStrings(bindgen_ancestor, codegen_ancestor);
        }
        try std.testing.expectEqual(
            bindgen_class.template_ancestry.len,
            codegen_class.template_ancestry.len,
        );
        for (bindgen_class.template_ancestry, codegen_class.template_ancestry) |bindgen_name, codegen_name| {
            try std.testing.expectEqualStrings(bindgen_name, codegen_name);
        }
        try std.testing.expectEqual(bindgen_class.constants.len, codegen_class.constants.len);
        for (bindgen_class.constants, codegen_class.constants) |bindgen_constant, codegen_constant| {
            try std.testing.expectEqualStrings(bindgen_constant.name, codegen_constant.name);
            try std.testing.expectEqual(bindgen_constant.value, codegen_constant.value);
        }
        try std.testing.expectEqual(
            bindgen_class.constant_exposures.len,
            codegen_class.constant_exposures.len,
        );
        for (bindgen_class.constant_exposures, codegen_class.constant_exposures) |bindgen_exposure, codegen_exposure| {
            try std.testing.expectEqual(bindgen_exposure.ancestor_index, codegen_exposure.ancestor_index);
            try std.testing.expectEqual(bindgen_exposure.owner_class_index, codegen_exposure.owner_class_index);
            try std.testing.expectEqual(bindgen_exposure.member_index, codegen_exposure.member_index);
            try std.testing.expectEqual(bindgen_exposure.owner_has_docs, codegen_exposure.owner_has_docs);
        }

        try std.testing.expectEqual(bindgen_class.properties.len, codegen_class.properties.len);
        for (bindgen_class.properties, codegen_class.properties) |bindgen_property, codegen_property| {
            try std.testing.expectEqualStrings(bindgen_property.name, codegen_property.name);
            try std.testing.expectEqualStrings(bindgen_property.type, codegen_property.type);
            try std.testing.expectEqual(bindgen_property.type_use == null, codegen_property.type_use == null);
            if (bindgen_property.type_use) |bindgen_use| {
                const codegen_use = codegen_property.type_use.?;
                try std.testing.expect(type_ref.eql(
                    bindgen_planned.types.resolved(bindgen_use.type_id).ref,
                    codegen_planned.types.resolved(codegen_use.type_id).ref,
                ));

                try std.testing.expectEqual(bindgen_use.semantic_id.?, codegen_use.semantic_id.?);
                try std.testing.expectEqual(
                    bindgen_use.semantic_id.?,
                    bindgen_planned.types.semantic.lookup(
                        bindgen_planned.types.resolved(bindgen_use.type_id).ref,
                    ).?,
                );
                try std.testing.expectEqual(
                    codegen_use.semantic_id.?,
                    codegen_planned.types.semantic.lookup(
                        codegen_planned.types.resolved(codegen_use.type_id).ref,
                    ).?,
                );
            }
        }
        try std.testing.expectEqual(
            bindgen_class.property_exposures.len,
            codegen_class.property_exposures.len,
        );
        for (bindgen_class.property_exposures, codegen_class.property_exposures) |bindgen_exposure, codegen_exposure| {
            try std.testing.expectEqual(bindgen_exposure.ancestor_index, codegen_exposure.ancestor_index);
            try std.testing.expectEqual(bindgen_exposure.owner_class_index, codegen_exposure.owner_class_index);
            try std.testing.expectEqual(bindgen_exposure.member_index, codegen_exposure.member_index);
            try std.testing.expectEqual(bindgen_exposure.owner_has_docs, codegen_exposure.owner_has_docs);
        }
        try std.testing.expectEqual(bindgen_class.signals.len, codegen_class.signals.len);
        for (bindgen_class.signals, codegen_class.signals) |bindgen_signal, codegen_signal| {
            try std.testing.expectEqualStrings(bindgen_signal.name, codegen_signal.name);
            try std.testing.expectEqualStrings(bindgen_signal.zig_name, codegen_signal.zig_name);
            try std.testing.expectEqual(bindgen_signal.arguments.len, codegen_signal.arguments.len);
            for (bindgen_signal.arguments, codegen_signal.arguments) |bindgen_argument, codegen_argument| {
                try std.testing.expectEqualStrings(bindgen_argument.name, codegen_argument.name);
                try std.testing.expectEqualStrings(
                    try names.memberName(arena, bindgen_argument.name),
                    bindgen_argument.member_name,
                );
                try std.testing.expect(type_ref.eql(
                    bindgen_planned.types.resolved(bindgen_argument.type_use.type_id).ref,
                    codegen_planned.types.resolved(codegen_argument.type_use.type_id).ref,
                ));
                try std.testing.expectEqual(
                    bindgen_argument.type_use.semantic_id.?,
                    codegen_argument.type_use.semantic_id.?,
                );
            }
        }

        try std.testing.expectEqual(bindgen_class.virtuals.len, codegen_class.virtuals.len);
        for (bindgen_class.virtuals, codegen_class.virtuals) |bindgen_virtual, codegen_virtual| {
            try std.testing.expectEqualStrings(bindgen_virtual.name, codegen_virtual.name);
            try std.testing.expectEqualStrings(bindgen_virtual.zig_name, codegen_virtual.zig_name);
            try std.testing.expectEqual(bindgen_virtual.required, codegen_virtual.required);
            try std.testing.expect(bindgen_virtual.owner_zig_name == null);
            try std.testing.expectEqualStrings("void", codegen_virtual.return_raw);
            try std.testing.expectEqual(bindgen_virtual.arguments.len, codegen_virtual.arguments.len);
            for (bindgen_virtual.arguments, codegen_virtual.arguments) |bindgen_argument, codegen_argument| {
                try std.testing.expectEqualStrings(bindgen_argument.name, codegen_argument.name);
                try std.testing.expectEqualStrings(bindgen_argument.zig_name, codegen_argument.zig_name);
                try std.testing.expectEqualStrings(bindgen_argument.member_name, codegen_argument.member_name);
                try std.testing.expectEqualStrings(bindgen_argument.actual_name, codegen_argument.actual_name);
                try std.testing.expectEqual(
                    bindgen_argument.type_use.semantic_id.?,
                    codegen_argument.type_use.semantic_id.?,
                );
            }
            try std.testing.expectEqual(
                bindgen_virtual.returns.semantic_id.?,
                codegen_virtual.returns.semantic_id.?,
            );
        }
        try std.testing.expectEqual(bindgen_class.methods.len, codegen_class.methods.len);
        for (bindgen_class.methods, codegen_class.methods) |bindgen_method, codegen_method| {
            try std.testing.expectEqualStrings(bindgen_method.name, codegen_method.name);
            try std.testing.expectEqualStrings(bindgen_method.zig_name, codegen_method.zig_name);
            try std.testing.expectEqual(bindgen_method.arguments.len, codegen_method.arguments.len);
            for (bindgen_method.arguments, codegen_method.arguments) |bindgen_argument, codegen_argument| {
                try std.testing.expectEqualStrings(bindgen_argument.name, codegen_argument.name);
                try std.testing.expectEqualStrings(bindgen_argument.zig_name, codegen_argument.zig_name);
                try std.testing.expectEqualStrings(bindgen_argument.member_name, codegen_argument.member_name);
                try std.testing.expectEqualStrings(bindgen_argument.actual_name, codegen_argument.actual_name);
                try std.testing.expectEqual(
                    bindgen_argument.type_use.semantic_id.?,
                    codegen_argument.type_use.semantic_id.?,
                );
            }
            try std.testing.expectEqual(
                bindgen_method.returns.type_use.semantic_id.?,
                codegen_method.returns.type_use.semantic_id.?,
            );
            const bindgen_is_own = bindgen_method.origin == .own;
            try std.testing.expectEqual(bindgen_is_own, codegen_method.origin == .own);
        }

        try std.testing.expectEqual(
            bindgen_class.method_exposures.len,
            codegen_class.method_exposures.len,
        );
        for (bindgen_class.method_exposures, codegen_class.method_exposures) |bindgen_exposure, codegen_exposure| {
            try std.testing.expectEqual(bindgen_exposure.ancestor_index, codegen_exposure.ancestor_index);
            try std.testing.expectEqual(bindgen_exposure.owner_class_index, codegen_exposure.owner_class_index);
            try std.testing.expectEqual(bindgen_exposure.member_index, codegen_exposure.member_index);
            try std.testing.expectEqualStrings(bindgen_exposure.zig_name, codegen_exposure.zig_name);
            try std.testing.expectEqual(bindgen_exposure.owner_has_docs, codegen_exposure.owner_has_docs);
            switch (bindgen_exposure.origin) {
                .own => return error.ExpectedInheritedExposure,
                .inherited => |inherited| {
                    try std.testing.expectEqual(
                        inherited.ancestor_index,
                        codegen_exposure.origin.inherited.ancestor_index,
                    );
                    try std.testing.expectEqualStrings(
                        inherited.owner_zig,
                        codegen_exposure.origin.inherited.owner_zig,
                    );
                },
            }
        }
    }

    try std.testing.expectEqualStrings("Engine", bindgen_planned.classes[0].name);
    try std.testing.expectEqualStrings("Internal", bindgen_planned.classes[1].name);
    try std.testing.expectEqualStrings("Node", bindgen_planned.classes[2].name);
    try std.testing.expectEqualStrings("Object", bindgen_planned.classes[3].name);

    const bindgen_object = bindgen_planned.classes[3];
    try std.testing.expect(bindgen_object.is_instantiable);
    try std.testing.expect(!bindgen_object.is_singleton);
    try std.testing.expectEqualStrings("Base object.", bindgen_object.docs.brief.?);
    try std.testing.expectEqualStrings("Root of the class hierarchy.", bindgen_object.docs.description.?);
    try std.testing.expectEqualStrings("classes/core/object.zig", bindgen_object.path);
    try std.testing.expectEqualStrings("../../", bindgen_object.root_prefix);
    try std.testing.expectEqual(@as(usize, 1), bindgen_object.constants.len);
    try std.testing.expectEqualStrings("NOTIFICATION_POSTINITIALIZE", bindgen_object.constants[0].name);
    try std.testing.expectEqual(@as(usize, 1), bindgen_object.enums.len);
    try std.testing.expectEqualStrings("ConnectFlags", bindgen_object.enums[0].name);
    try std.testing.expectEqualStrings("ConnectFlags", bindgen_object.enums[0].zig_name);
    try std.testing.expectEqual(@as(usize, 1), codegen_planned.classes[3].enums.len);
    try std.testing.expectEqualStrings(bindgen_object.enums[0].zig_name, codegen_planned.classes[3].enums[0].zig_name);
    try std.testing.expectEqual(bindgen_object.enums[0].is_bitfield, codegen_planned.classes[3].enums[0].is_bitfield);
    try std.testing.expect(bindgen_object.enums[0].is_bitfield);
    try std.testing.expectEqual(bindgen_object.enums[0].values.len, codegen_planned.classes[3].enums[0].values.len);
    try std.testing.expectEqualStrings(bindgen_object.enums[0].values[0].name, codegen_planned.classes[3].enums[0].values[0].name);
    try std.testing.expectEqual(bindgen_object.enums[0].values[0].value, codegen_planned.classes[3].enums[0].values[0].value);
    try std.testing.expectEqualStrings("CONNECT_DEFERRED", codegen_planned.classes[3].enums[0].values[0].name);
    try std.testing.expectEqual(@as(i64, 1), codegen_planned.classes[3].enums[0].values[0].value);
    try std.testing.expectEqualStrings("classes.core.Object", codegen_planned.classes[3].enums[0].binding_path);
    try std.testing.expectEqual(@as(usize, 2), bindgen_object.properties.len);
    try std.testing.expectEqualStrings("name", bindgen_object.properties[0].name);
    try std.testing.expectEqualStrings("Instance name.", bindgen_object.properties[0].description.?);
    try std.testing.expectEqual(@as(usize, 2), bindgen_object.signals.len);
    try std.testing.expectEqualStrings("ScriptChanged", bindgen_object.signals[0].zig_name);
    try std.testing.expectEqualStrings("Object", bindgen_object.signals[0].class_name);
    try std.testing.expect(bindgen_object.signals[0].is_object);
    try std.testing.expectEqual(@as(usize, 2), codegen_planned.classes[3].signals.len);

    const bindgen_internal = bindgen_planned.classes[1];
    try std.testing.expectEqual(@as(?[]const u8, null), bindgen_internal.api_type);
    try std.testing.expectEqualStrings("../", bindgen_internal.root_prefix);
    try std.testing.expectEqualStrings("classes/internal.zig", bindgen_internal.path);
    try std.testing.expect(bindgen_internal.is_refcounted);

    const bindgen_node = bindgen_planned.classes[2];
    const codegen_node = codegen_planned.classes[2];
    try std.testing.expectEqualStrings("Object", bindgen_node.inherits.?);
    try std.testing.expectEqual(@as(usize, 1), bindgen_node.ancestors.len);
    try std.testing.expectEqualStrings("Object", bindgen_node.ancestors[0]);
    try std.testing.expectEqual(@as(usize, 2), bindgen_node.template_ancestry.len);
    try std.testing.expectEqual(@as(usize, 1), bindgen_node.constants.len);
    try std.testing.expectEqual(@as(usize, 1), bindgen_node.constant_exposures.len);
    try std.testing.expectEqualStrings("READ_ONLY", bindgen_node.constants[0].name);
    try std.testing.expectEqual(
        @as(usize, 1),
        codegen_node.constant_exposures.len,
    );
    const bindgen_notification = plan_build.exposedConstant(
        bindgen_planned.classes,
        bindgen_node.constant_exposures[0],
    );
    try std.testing.expectEqualStrings("NOTIFICATION_POSTINITIALIZE", bindgen_notification.name);
    try std.testing.expectEqualStrings("Object", bindgen_notification.origin.inherited.owner);
    try std.testing.expectEqual(@as(usize, 1), bindgen_node.enums.len);
    try std.testing.expectEqualStrings("ProcessMode", bindgen_node.enums[0].name);
    try std.testing.expectEqual(@as(usize, 2), codegen_node.enums.len);
    try std.testing.expectEqualStrings("ProcessMode", codegen_node.enums[0].name);
    try std.testing.expectEqualStrings("classes.scene.Node", codegen_node.enums[0].binding_path);
    try std.testing.expectEqualStrings("ConnectFlags", codegen_node.enums[1].name);
    try std.testing.expectEqualStrings("classes.core.Object", codegen_node.enums[1].binding_path);

    try std.testing.expectEqual(@as(usize, 2), bindgen_node.properties.len);
    try std.testing.expectEqual(@as(usize, 1), bindgen_node.property_exposures.len);
    try std.testing.expectEqualStrings("node_index", bindgen_node.properties[0].name);
    try std.testing.expectEqualStrings("name", bindgen_node.properties[1].name);
    const bindgen_multi_property = plan_build.exposedProperty(
        bindgen_planned.classes,
        bindgen_node.property_exposures[0],
    );
    try std.testing.expectEqualStrings("multi_type", bindgen_multi_property.name);
    try std.testing.expect(bindgen_multi_property.type_use == null);
    try std.testing.expectEqual(@as(usize, 2), codegen_node.properties.len);
    try std.testing.expectEqual(@as(usize, 1), codegen_node.property_exposures.len);
    try std.testing.expectEqualStrings("node_index", codegen_node.properties[0].name);
    try std.testing.expectEqualStrings("name", codegen_node.properties[1].name);
    const codegen_multi_property = plan_build.exposedProperty(
        codegen_planned.classes,
        codegen_node.property_exposures[0],
    );
    try std.testing.expectEqualStrings("multi_type", codegen_multi_property.name);
    try std.testing.expect(codegen_multi_property.type_use == null);
    try std.testing.expectEqualStrings(
        "builtins.String",
        bindgen_planned.types.resolved(bindgen_node.properties[1].type_use.?.type_id).zig,
    );
    try std.testing.expectEqualStrings(
        "builtins.String",
        codegen_planned.types.resolved(codegen_node.properties[1].type_use.?.type_id).zig,
    );

    try std.testing.expectEqualStrings("String", bindgen_node.properties[1].type);

    try std.testing.expectEqual(@as(usize, 2), bindgen_node.signals.len);
    try std.testing.expectEqualStrings("ready", bindgen_node.signals[0].name);
    try std.testing.expectEqual(@as(usize, 1), bindgen_node.signals[0].arguments.len);
    try std.testing.expectEqualStrings("Ready", bindgen_node.signals[0].zig_name);
    try std.testing.expectEqualStrings("script_changed", bindgen_node.signals[1].name);
    try std.testing.expectEqualStrings("ScriptChanged", bindgen_node.signals[1].zig_name);
    try std.testing.expectEqual(@as(usize, 2), codegen_node.signals.len);
    try std.testing.expectEqual(@as(usize, 1), bindgen_node.signal_exposures.len);
    try std.testing.expectEqual(@as(usize, 1), codegen_node.signal_exposures.len);
    const bindgen_signal_view = plan_build.exposedSignal(
        bindgen_planned.classes,
        bindgen_node.signal_exposures[0],
    );
    const codegen_signal_view = plan_build.exposedSignal(
        codegen_planned.classes,
        codegen_node.signal_exposures[0],
    );
    try std.testing.expectEqualStrings("property_list_changed", bindgen_signal_view.name);
    try std.testing.expectEqualStrings("PropertyListChanged", bindgen_signal_view.zig_name);
    try std.testing.expectEqualStrings(bindgen_signal_view.name, codegen_signal_view.name);
    try std.testing.expectEqualStrings(bindgen_signal_view.zig_name, codegen_signal_view.zig_name);
    try std.testing.expectEqualStrings("Object", bindgen_signal_view.origin.inherited.owner);
    try std.testing.expectEqualStrings("Object", codegen_signal_view.origin.inherited.owner);
    for (bindgen_node.signals) |signal| {
        try std.testing.expectEqualStrings("Node", signal.class_name);
        try std.testing.expect(!signal.is_object);
    }

    try std.testing.expectEqual(@as(usize, 2), bindgen_node.virtuals.len);
    try std.testing.expectEqualStrings("_notification", bindgen_node.virtuals[0].name);
    try std.testing.expect(!bindgen_node.virtuals[0].required);
    try std.testing.expectEqualStrings("_notification", bindgen_node.virtuals[0].name);
    try std.testing.expectEqualStrings("_process", bindgen_node.virtuals[1].name);
    try std.testing.expectEqualStrings("_process", bindgen_node.virtuals[1].name);
    try std.testing.expectEqual(@as(usize, 1), bindgen_node.virtual_exposures.len);
    try std.testing.expectEqual(@as(usize, 1), codegen_node.virtual_exposures.len);
    const bindgen_virtual_view = plan_build.exposedVirtual(
        bindgen_planned.classes,
        bindgen_node.virtual_exposures[0],
    );
    const codegen_virtual_view = plan_build.exposedVirtual(
        codegen_planned.classes,
        codegen_node.virtual_exposures[0],
    );
    try std.testing.expectEqualStrings("_init", bindgen_virtual_view.name);
    try std.testing.expectEqualStrings("_init", codegen_virtual_view.name);
    try std.testing.expectEqualStrings("_init", bindgen_virtual_view.zig_name);
    try std.testing.expectEqualStrings("_init", codegen_virtual_view.zig_name);
    try std.testing.expectEqualStrings("_init", bindgen_virtual_view.declaring_zig_name.?);
    try std.testing.expectEqualStrings("_init", codegen_virtual_view.declaring_zig_name.?);
    try std.testing.expect(bindgen_virtual_view.owner_zig_name == null);
    try std.testing.expectEqualStrings("void", bindgen_virtual_view.return_raw);
    try std.testing.expectEqualStrings("_init", codegen_virtual_view.owner_zig_name.?);
    try std.testing.expectEqualStrings("void", codegen_virtual_view.return_raw);

    try std.testing.expectEqual(@as(usize, 3), bindgen_node.methods.len);
    try std.testing.expectEqual(@as(usize, 3), codegen_node.methods.len);
    try std.testing.expectEqual(@as(usize, 2), bindgen_node.method_exposures.len);
    try std.testing.expectEqual(@as(usize, 2), codegen_node.method_exposures.len);
    try std.testing.expectEqualStrings("_notification", bindgen_node.methods[0].name);
    try std.testing.expect(bindgen_node.methods[0].origin == .own);
    try std.testing.expectEqualStrings("_process", bindgen_node.methods[1].name);
    try std.testing.expectEqualStrings("_process", codegen_node.methods[1].name);
    try std.testing.expectEqualStrings("call_it", bindgen_node.methods[2].name);
    try std.testing.expectEqualStrings("callIt", bindgen_node.methods[2].zig_name);
    try std.testing.expectEqualStrings("callIt", codegen_node.methods[2].zig_name);
    try std.testing.expect(bindgen_node.methods[2].origin == .own);
    const bindgen_init = plan_build.exposedMethod(bindgen_planned.classes, bindgen_node.method_exposures[0]);
    const codegen_init = plan_build.exposedMethod(codegen_planned.classes, codegen_node.method_exposures[0]);
    switch (bindgen_node.method_exposures[0].origin) {
        .own => return error.ExpectedInheritedMethod,
        .inherited => |inherited| {
            try std.testing.expectEqualStrings("_init", bindgen_init.name);
            try std.testing.expectEqual(@as(usize, 0), inherited.ancestor_index);
            try std.testing.expectEqualStrings("Object", inherited.owner_zig);

            try std.testing.expectEqualStrings("_init", inherited.wrapper_zig.?);
        },
    }
    try std.testing.expectEqualStrings("_init", codegen_node.method_exposures[0].zig_name);
    switch (codegen_node.method_exposures[0].origin) {
        .own => return error.ExpectedInheritedMethod,
        .inherited => |inherited| {
            try std.testing.expectEqual(@as(usize, 0), inherited.ancestor_index);
            try std.testing.expectEqualStrings("Object", inherited.owner_zig);
        },
    }
    const bindgen_get_instance_id = plan_build.exposedMethod(bindgen_planned.classes, bindgen_node.method_exposures[1]);
    switch (bindgen_node.method_exposures[1].origin) {
        .own => return error.ExpectedInheritedMethod,
        .inherited => |inherited| {
            try std.testing.expectEqualStrings("get_instance_id", bindgen_get_instance_id.name);
            try std.testing.expectEqualStrings("getInstanceId", bindgen_node.method_exposures[1].zig_name);
            try std.testing.expectEqual(@as(usize, 0), inherited.ancestor_index);

            try std.testing.expect(inherited.wrapper_zig == null);
            try std.testing.expectEqualStrings("Object", inherited.doc_owner);
            try std.testing.expectEqualStrings("getInstanceId", inherited.doc_symbol);
        },
    }
    try std.testing.expectEqualStrings("GetInstanceIdOptions", bindgen_get_instance_id.options_name.?);

    const bindgen_object_class = bindgen_planned.classes[3];
    const codegen_object_class = codegen_planned.classes[3];
    try std.testing.expectEqual(@as(usize, 2), bindgen_object_class.virtuals.len);
    try std.testing.expect(bindgen_object_class.virtuals[1].required);
    try std.testing.expectEqualStrings("_notification", bindgen_object_class.virtuals[1].name);
    try std.testing.expectEqual(@as(usize, 2), bindgen_object_class.methods.len);
    try std.testing.expectEqualStrings("get_instance_id", bindgen_object_class.methods[1].name);
    try std.testing.expectEqual(bindgen_object_class.methods.len, codegen_object_class.methods.len);

    try std.testing.expectEqual(@as(usize, 1), bindgen_object_class.methods[0].arguments.len);
    try std.testing.expectEqual(@as(usize, 1), codegen_object_class.methods[0].arguments.len);
    try std.testing.expectEqual(
        @intFromPtr(bindgen_init.arguments.ptr),
        @intFromPtr(bindgen_object_class.methods[0].arguments.ptr),
    );
    try std.testing.expectEqual(
        @intFromPtr(codegen_init.arguments.ptr),
        @intFromPtr(codegen_object_class.methods[0].arguments.ptr),
    );
    try std.testing.expectEqual(
        @intFromPtr(bindgen_init.returns),
        @intFromPtr(bindgen_object_class.methods[0].returns),
    );
    try std.testing.expectEqual(
        @intFromPtr(codegen_init.returns),
        @intFromPtr(codegen_object_class.methods[0].returns),
    );
    try std.testing.expectEqual(@as(usize, 1), bindgen_object_class.virtuals[0].arguments.len);
    try std.testing.expectEqual(
        @intFromPtr(bindgen_virtual_view.arguments.ptr),
        @intFromPtr(bindgen_object_class.virtuals[0].arguments.ptr),
    );
    try std.testing.expectEqual(
        @intFromPtr(codegen_virtual_view.arguments.ptr),
        @intFromPtr(codegen_object_class.virtuals[0].arguments.ptr),
    );

    try std.testing.expect(bindgen_get_instance_id.options_name != null);
    const codegen_get_instance_id = plan_build.exposedMethod(codegen_planned.classes, codegen_node.method_exposures[1]);
    try std.testing.expect(codegen_get_instance_id.options != null);
    try std.testing.expectEqual(
        @intFromPtr(codegen_get_instance_id.options.?.fields.ptr),
        @intFromPtr(codegen_object_class.methods[1].options.?.fields.ptr),
    );
    try std.testing.expectEqual(@as(usize, 1), codegen_object_class.methods[1].options.?.fields.len);
    try std.testing.expectEqualStrings(
        bindgen_object_class.methods[1].arguments[0].name,
        codegen_object_class.methods[1].options.?.fields[0].name,
    );
    try std.testing.expectEqualStrings(
        bindgen_object_class.methods[1].arguments[0].member_name,
        codegen_object_class.methods[1].options.?.fields[0].member_name,
    );

    const bindgen_engine = bindgen_planned.classes[0];
    try std.testing.expect(bindgen_engine.is_singleton);
    try std.testing.expectEqual(@as(usize, 0), bindgen_engine.constants.len);
    try std.testing.expectEqual(@as(usize, 1), bindgen_engine.constant_exposures.len);
    const bindgen_engine_notification = plan_build.exposedConstant(
        bindgen_planned.classes,
        bindgen_engine.constant_exposures[0],
    );
    try std.testing.expectEqualStrings(
        "NOTIFICATION_POSTINITIALIZE",
        bindgen_engine_notification.name,
    );
    try std.testing.expectEqual(@as(usize, 0), bindgen_engine.enums.len);

    try std.testing.expectEqualStrings("Engine", bindgen_planned.singletons[0].name);
    try std.testing.expectEqualStrings("Engine", codegen_planned.singletons[0].name);
    try std.testing.expectEqualStrings(
        bindgen_planned.singletons[0].class_path,
        codegen_planned.singletons[0].class_path,
    );
    const bindgen_return = bindgen_planned.utility_functions[0].returns;
    const codegen_return = codegen_planned.utility_functions[0].returns;
    try std.testing.expectEqualStrings(
        bindgen_return.publicZig(&bindgen_planned.types),
        codegen_return.publicZig(&codegen_planned.types),
    );
    try std.testing.expectEqual(
        std.meta.activeTag(bindgen_planned.types.resolved(bindgen_return.type_id).ref),
        std.meta.activeTag(codegen_planned.types.resolved(codegen_return.type_id).ref),
    );
}

const default_guard_prefix =
    \\{
    \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
    \\  "builtin_class_sizes": [{ "build_configuration": "float_64", "sizes": [] }],
    \\  "builtin_class_member_offsets": [{ "build_configuration": "float_64", "classes": [] }],
    \\  "classes": [
    \\    {
    \\      "name": "Object",
    \\      "methods": [
;

const default_guard_suffix =
    \\      ]
    \\    }
    \\  ]
    \\}
;

fn expectDefaultGuardFailure(
    arena: std.mem.Allocator,
    src: []const u8,
    expected: anyerror,
    expected_code: diagnostics.Code,
    detail: []const u8,
) !void {
    const config: BuildConfiguration = .float_64;
    const parsed = try Schema.parse(arena, src);
    const catalog = try builtin_catalog.collect(arena, parsed.value, config);
    const bindgen_api = try Api.init(arena, parsed.value, config, catalog);
    const codegen_api = try Api.init(arena, parsed.value, config, catalog);

    var sink: diagnostics.Sink = .{};
    diagnostics.captureInto(&sink);
    defer diagnostics.captureInto(null);

    const io = std.testing.io;
    const bindgen_templates_set = try bindgen_templates.load(arena, io, bindgen_options.default_custom_root);
    try std.testing.expectError(expected, bindgen_plan_build.build(arena, io, bindgen_api, bindgen_options{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = config },
        .interface_json = "interface.json",
        .output_dir = "bindgen-out",
    }, &bindgen_templates_set));
    try std.testing.expectEqual(@as(usize, 1), sink.count);
    try std.testing.expectEqual(expected_code, sink.items[0].code);
    try std.testing.expect(std.mem.indexOf(u8, sink.items[0].detail.?, detail) != null);

    const codegen_templates_set = try codegen_templates.load(arena, io, codegen_options.default_custom_root);
    try std.testing.expectError(expected, codegen_plan_build.build(arena, io, codegen_api, codegen_options{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = config },
        .output_dir = "codegen-out",
    }, &codegen_templates_set));
    try std.testing.expectEqual(@as(usize, 2), sink.count);
    try std.testing.expectEqual(expected_code, sink.items[1].code);
}

test "both plan builders reject a vararg method with a defaulted argument" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const src = default_guard_prefix ++
        \\        { "name": "call_it", "is_vararg": true, "hash": 1, "return_value": { "type": "void" }, "arguments": [{ "name": "p_level", "type": "int", "default_value": "0" }] }
    ++ default_guard_suffix;
    try expectDefaultGuardFailure(
        arena_state.allocator(),
        src,
        error.UnsupportedVarargDefault,
        .unsupported_vararg_default,
        "Object.call_it",
    );
}

test "both plan builders reject a virtual method with a defaulted argument" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    const src = default_guard_prefix ++
        \\        { "name": "_process", "is_virtual": true, "hash": 1, "return_value": { "type": "void" }, "arguments": [{ "name": "p_delta", "type": "int", "default_value": "0" }] }
    ++ default_guard_suffix;
    try expectDefaultGuardFailure(
        arena_state.allocator(),
        src,
        error.UnsupportedVirtualDefault,
        .unsupported_virtual_default,
        "Object._process",
    );
}

const std = @import("std");

const bindgen_options = @import("../bindgen/Options.zig");
const bindgen_plan_build = @import("../bindgen/plan/build.zig");
const bindgen_templates = @import("../bindgen/templates.zig");
const codegen_options = @import("../codegen/Options.zig");
const codegen_templates = @import("../codegen/templates.zig");
const codegen_plan_build = @import("../codegen/plan/build.zig");
const api_mod = @import("../model/Api.zig");
const Api = api_mod.Api;
const Schema = api_mod.Schema;
const BuildConfiguration = @import("../model/build_configuration.zig").BuildConfiguration;
const builtin_catalog = @import("../model/builtin_catalog.zig");
const diagnostics = @import("../diagnostics.zig");
const lowered = @import("../model/lowered.zig");
const names = @import("../model/names.zig");
const plan = @import("../model/plan.zig");
const plan_build = @import("../model/plan_build.zig");
const type_ref = @import("../model/types/ref.zig");
