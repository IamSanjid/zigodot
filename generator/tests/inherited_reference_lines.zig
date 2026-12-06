test "inherited reference lines follow the docs-hover policy" {
    const src =
        \\{
        \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
        \\  "builtin_class_sizes": [
        \\    {
        \\      "build_configuration": "float_64",
        \\      "sizes": [
        \\        { "name": "String", "size": 8 },
        \\        { "name": "StringName", "size": 8 },
        \\        { "name": "Array", "size": 0 }
        \\      ]
        \\    }
        \\  ],
        \\  "builtin_class_member_offsets": [
        \\    { "build_configuration": "float_64", "classes": [] }
        \\  ],
        \\  "builtin_classes": [
        \\    { "name": "String" },
        \\    { "name": "StringName" },
        \\    { "name": "Array" }
        \\  ],
        \\  "classes": [
        \\    {
        \\      "name": "HoverObject",
        \\      "api_type": "core",
        \\      "brief_description": "Base object.",
        \\      "description": "Root of the class hierarchy.",
        \\      "is_instantiable": true,
        \\      "constants": [
        \\        { "name": "MAX_ID", "value": 42, "description": "Largest id." },
        \\        { "name": "HIDDEN_FLAG", "value": 7 }
        \\      ],
        \\      "properties": [
        \\        { "name": "name", "type": "String", "getter": "get_name", "setter": "set_name", "description": "Instance name." },
        \\        { "name": "hidden", "type": "int", "getter": "get_hidden", "setter": "set_hidden" }
        \\      ],
        \\      "signals": [
        \\        { "name": "script_changed", "description": "Emitted when the script changes." },
        \\        { "name": "property_list_changed" }
        \\      ],
        \\      "methods": [
        \\        { "name": "_init", "is_virtual": true, "hash": 1, "description": "Called when the object is initialized." },
        \\        { "name": "_notification", "is_virtual": true, "is_required": true, "hash": 2, "description": "Called for notifications." },
        \\        { "name": "get_instance_id", "hash": 3, "return_value": { "type": "int" }, "description": "Returns the object id." },
        \\        { "name": "notify", "hash": 4, "arguments": [{ "name": "p_what", "type": "int", "default_value": "0" }], "description": "Sends a notification." },
        \\        { "name": "undocumented", "hash": 5 }
        \\      ]
        \\    },
        \\    {
        \\      "name": "HoverNode",
        \\      "api_type": "scene",
        \\      "inherits": "HoverObject",
        \\      "brief_description": "Scene node.",
        \\      "description": "A node in the scene tree.",
        \\      "is_instantiable": true,
        \\      "signals": [{ "name": "ready" }],
        \\      "methods": [
        \\        { "name": "_process", "is_virtual": true, "is_required": true, "hash": 6, "description": "Called each frame." },
        \\        { "name": "_tick", "is_virtual": true, "hash": 7, "description": "Called on a tick." },
        \\        { "name": "call_it", "is_vararg": true, "hash": 8, "arguments": [{ "name": "p_arg", "type": "int" }], "description": "Calls the method." }
        \\      ]
        \\    },
        \\    {
        \\      "name": "HoverTimer",
        \\      "api_type": "core",
        \\      "inherits": "HoverNode",
        \\      "brief_description": "HoverTimer node.",
        \\      "description": "Waits and emits a timeout.",
        \\      "is_instantiable": true,
        \\      "methods": [
        \\        { "name": "start", "hash": 9, "description": "Starts the timer." }
        \\      ]
        \\    }
        \\  ],
        \\  "native_structures": [],
        \\  "singletons": [],
        \\  "utility_functions": [],
        \\  "global_constants": [],
        \\  "global_enums": []
        \\}
    ;
    const config: BuildConfiguration = .float_64;

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    const parsed = try Schema.parse(arena, src);
    const catalog = try builtin_catalog.collect(arena, parsed.value, config);
    const bindgen_api = try Api.init(arena, parsed.value, config, catalog);
    const codegen_api = try Api.init(arena, parsed.value, config, catalog);

    const bindgen_planned = try bindgen_plan_build.build(arena, bindgen_api, bindgen_options{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = config },
        .interface_json = "interface.json",
        .output_dir = "bindgen-out",
    });
    try bindgen_plan_verify.verify(&bindgen_planned, &bindgen_api);
    const codegen_planned = try codegen_plan_build.build(arena, codegen_api, codegen_options{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = config },
        .output_dir = "codegen-out",
    });
    try codegen_plan_verify.verify(&codegen_planned, &codegen_api);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const tmp_root = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{&tmp.sub_path});

    const bindgen_templates_set = try bindgen_templates.load(arena, io, bindgen_options.default_custom_root);
    const bindgen_opts: bindgen_options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = config },
        .interface_json = "interface.json",
        .output_dir = try std.fs.path.join(arena, &.{ tmp_root, "bindgen" }),
    };
    const bindgen_dir = try bindgen_class_gen.prepare(arena, io, bindgen_opts);
    for (bindgen_planned.classes) |*planned_class| {
        try bindgen_class_gen.render(arena, io, bindgen_opts, planned_class, bindgen_planned.classes, &bindgen_planned.types, &bindgen_templates_set, bindgen_dir);
    }
    const timer_path = try std.fs.path.join(arena, &.{ bindgen_opts.output_dir, "classes/core/hover_timer.zig" });
    const object_path = try std.fs.path.join(arena, &.{ bindgen_opts.output_dir, "classes/core/hover_object.zig" });
    const timer_src = try Io.Dir.cwd().readFileAlloc(io, timer_path, arena, .unlimited);
    const object_src = try Io.Dir.cwd().readFileAlloc(io, object_path, arena, .unlimited);

    try expectReference(timer_src, "HoverObject._init");
    try expectReference(timer_src, "HoverObject._notification");
    try expectReference(timer_src, "HoverObject.getInstanceId");
    try expectReference(timer_src, "HoverObject.notify");
    try expectReference(timer_src, "HoverNode._process");
    try expectReference(timer_src, "HoverNode._tick");
    try expectReference(timer_src, "HoverNode.callIt");

    try expectReference(timer_src, "HoverObject.ScriptChanged");

    try expectAliasReference(timer_src, "HoverObject.max_id", "pub const max_id = Extends.");
    try expectAliasReference(timer_src, "HoverObject.name", "pub const name = Extends.Properties.name;");

    try std.testing.expect(std.mem.indexOf(u8, timer_src, "Inherited from HoverObject.undocumented") == null);
    try std.testing.expect(std.mem.indexOf(u8, timer_src, "Inherited from HoverObject.PropertyListChanged") == null);
    try std.testing.expect(std.mem.indexOf(u8, timer_src, "Inherited from HoverNode.Ready") == null);
    try std.testing.expect(std.mem.indexOf(u8, timer_src, "Inherited from HoverObject.hidden_flag") == null);
    try std.testing.expect(std.mem.indexOf(u8, timer_src, "Inherited from HoverObject.hidden") == null);

    try std.testing.expect(std.mem.indexOf(u8, timer_src, "/// Starts the timer.") != null);

    const bindgen_timer = findClass(bindgen_planned.classes, "HoverTimer");
    try std.testing.expectEqual(
        expectedReferenceCount(bindgen_timer),
        countOccurrences(timer_src, "/// Inherited from "),
    );
    try expectNoStackedReferences(timer_src);
    try expectReferencesAttachToDeclarations(timer_src);

    try std.testing.expectEqual(@as(usize, 1), countOccurrences(object_src, "Returns the object id."));
    try std.testing.expectEqual(@as(usize, 1), countOccurrences(object_src, "Emitted when the script changes."));
    try std.testing.expectEqual(@as(usize, 1), countOccurrences(object_src, "Largest id."));
    try std.testing.expectEqual(@as(usize, 1), countOccurrences(object_src, "Instance name."));
    try std.testing.expectEqual(@as(usize, 0), countOccurrences(timer_src, "Returns the object id."));
    try std.testing.expectEqual(@as(usize, 0), countOccurrences(timer_src, "Emitted when the script changes."));
    try std.testing.expectEqual(@as(usize, 0), countOccurrences(timer_src, "Largest id."));
    try std.testing.expectEqual(@as(usize, 0), countOccurrences(timer_src, "Instance name."));

    const codegen_templates_set = try codegen_templates.load(arena, io);
    const codegen_opts: codegen_options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = config },
        .output_dir = try std.fs.path.join(arena, &.{ tmp_root, "codegen" }),
    };
    const codegen_dir = try codegen_class_gen.prepare(arena, io, codegen_opts);
    for (codegen_planned.classes) |*planned_class| {
        try codegen_class_gen.render(arena, io, codegen_opts, planned_class, codegen_planned.classes, &codegen_planned.types, &codegen_templates_set, codegen_dir);
    }
    const codegen_timer_path = try std.fs.path.join(arena, &.{ codegen_opts.output_dir, "classes/core/hover_timer.zig" });
    const codegen_object_path = try std.fs.path.join(arena, &.{ codegen_opts.output_dir, "classes/core/hover_object.zig" });
    const codegen_timer_src = try Io.Dir.cwd().readFileAlloc(io, codegen_timer_path, arena, .unlimited);
    const codegen_object_src = try Io.Dir.cwd().readFileAlloc(io, codegen_object_path, arena, .unlimited);

    try expectReference(codegen_timer_src, "HoverObject._init");
    try expectReference(codegen_timer_src, "HoverObject._notification");
    try expectReference(codegen_timer_src, "HoverObject.getInstanceId");
    try expectReference(codegen_timer_src, "HoverObject.notify");
    try expectReference(codegen_timer_src, "HoverNode._process");
    try expectReference(codegen_timer_src, "HoverNode._tick");
    try expectReference(codegen_timer_src, "HoverNode.callIt");

    try expectAliasReference(codegen_timer_src, "HoverObject.ScriptChanged", "pub const ScriptChanged = Extends.ScriptChanged;");
    try expectAliasReference(codegen_timer_src, "HoverObject.max_id", "pub const max_id = bindings.");
    try expectAliasReference(codegen_timer_src, "HoverObject.name", "pub const name = Extends.Properties.name;");
    try std.testing.expect(std.mem.indexOf(u8, codegen_timer_src, "Inherited from HoverObject.undocumented") == null);
    try std.testing.expect(std.mem.indexOf(u8, codegen_timer_src, "Inherited from HoverObject.hidden_flag") == null);
    try std.testing.expect(std.mem.indexOf(u8, codegen_timer_src, "Inherited from HoverObject.hidden") == null);
    try std.testing.expect(std.mem.indexOf(u8, codegen_timer_src, "/// Starts the timer.") != null);

    const codegen_timer = findClass(codegen_planned.classes, "HoverTimer");
    try std.testing.expectEqual(
        expectedReferenceCount(codegen_timer),
        countOccurrences(codegen_timer_src, "/// Inherited from "),
    );
    try expectNoStackedReferences(codegen_timer_src);
    try expectReferencesAttachToDeclarations(codegen_timer_src);

    try std.testing.expectEqual(@as(usize, 1), countOccurrences(codegen_object_src, "Returns the object id."));
    try std.testing.expectEqual(@as(usize, 1), countOccurrences(codegen_object_src, "Largest id."));
    try std.testing.expectEqual(@as(usize, 1), countOccurrences(codegen_object_src, "Instance name."));
    try std.testing.expectEqual(@as(usize, 0), countOccurrences(codegen_timer_src, "Returns the object id."));
    try std.testing.expectEqual(@as(usize, 0), countOccurrences(codegen_timer_src, "Largest id."));
    try std.testing.expectEqual(@as(usize, 0), countOccurrences(codegen_timer_src, "Instance name."));
}

fn expectedReferenceCount(planned_class: anytype) usize {
    var count: usize = 0;
    for (planned_class.method_exposures) |exposure| {
        if (exposure.owner_has_docs) count += 1;
    }
    for (planned_class.virtual_exposures) |exposure| {
        if (exposure.owner_has_docs) count += 1;
    }
    for (planned_class.signal_exposures) |exposure| {
        if (exposure.owner_has_docs) count += 1;
    }
    for (planned_class.constant_exposures) |exposure| {
        if (exposure.owner_has_docs) count += 1;
    }
    for (planned_class.property_exposures) |exposure| {
        if (exposure.owner_has_docs) count += 1;
    }
    return count;
}

fn findClass(classes: anytype, name: []const u8) @TypeOf(classes[0]) {
    for (classes) |planned_class| {
        if (std.mem.eql(u8, planned_class.name, name)) return planned_class;
    }
    @panic("test fixture class missing");
}

fn expectReference(source: []const u8, target: []const u8) !void {
    const line = try std.fmt.allocPrint(std.testing.allocator, "/// Inherited from {s}.", .{target});
    defer std.testing.allocator.free(line);
    try std.testing.expect(std.mem.indexOf(u8, source, line) != null);
}

fn expectNoStackedReferences(source: []const u8) !void {
    var lines = std.mem.splitScalar(u8, source, '\n');
    var previous_reference = false;
    while (lines.next()) |line| {
        const reference = std.mem.indexOf(u8, line, "/// Inherited from ") != null;
        if (reference) try std.testing.expect(!previous_reference);
        previous_reference = reference;
    }
}

fn expectAliasReference(source: []const u8, target: []const u8, alias: []const u8) !void {
    const line = try std.fmt.allocPrint(std.testing.allocator, "/// Inherited from {s}.", .{target});
    defer std.testing.allocator.free(line);
    try std.testing.expectEqual(@as(usize, 1), countOccurrences(source, line));

    var lines = std.mem.splitScalar(u8, source, '\n');
    var matched = false;
    var previous_was_reference = false;
    while (lines.next()) |current| {
        const trimmed = std.mem.trim(u8, current, " \t");
        if (previous_was_reference) {
            try std.testing.expect(std.mem.indexOf(u8, trimmed, alias) != null);
            matched = true;
        }
        previous_was_reference = std.mem.eql(u8, trimmed, line);
    }
    try std.testing.expect(matched);
}

fn expectReferencesAttachToDeclarations(source: []const u8) !void {
    var lines = std.mem.splitScalar(u8, source, '\n');
    var previous_was_reference = false;
    while (lines.next()) |current| {
        const trimmed = std.mem.trim(u8, current, " \t");
        if (previous_was_reference) {
            try std.testing.expect(std.mem.startsWith(u8, trimmed, "pub "));
        }
        previous_was_reference = std.mem.indexOf(u8, trimmed, "/// Inherited from ") != null;
    }
}

fn countOccurrences(source: []const u8, needle: []const u8) usize {
    var count: usize = 0;
    var index: usize = 0;
    while (std.mem.indexOfPos(u8, source, index, needle)) |found| {
        count += 1;
        index = found + needle.len;
    }
    return count;
}

const std = @import("std");
const Io = std.Io;

const bindgen_options = @import("../bindgen/Options.zig");
const bindgen_class_gen = @import("../bindgen/class.zig");
const bindgen_plan = @import("../bindgen/plan.zig");
const bindgen_plan_build = @import("../bindgen/plan/build.zig");
const bindgen_plan_verify = @import("../bindgen/plan/verify.zig");
const bindgen_templates = @import("../bindgen/templates.zig");
const codegen_options = @import("../codegen/Options.zig");
const codegen_class_gen = @import("../codegen/class.zig");
const codegen_plan = @import("../codegen/plan.zig");
const codegen_plan_build = @import("../codegen/plan/build.zig");
const codegen_plan_verify = @import("../codegen/plan/verify.zig");
const codegen_templates = @import("../codegen/templates.zig");
const api_mod = @import("../model/Api.zig");
const Api = api_mod.Api;
const Schema = api_mod.Schema;
const BuildConfiguration = @import("../model/build_configuration.zig").BuildConfiguration;
const builtin_catalog = @import("../model/builtin_catalog.zig");
