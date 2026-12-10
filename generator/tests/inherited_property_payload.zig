test "custom extend on an inherited property renders the owner descriptor from the owner entry" {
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
        \\      "name": "HoverPayloadBase",
        \\      "api_type": "core",
        \\      "brief_description": "Base with property descriptors.",
        \\      "description": "Base class.",
        \\      "properties": [
        \\        { "name": "payload_name", "type": "int", "getter": "get_payload_name", "setter": "set_payload_name", "description": "Base payload property." },
        \\        { "name": "payload_index", "type": "int", "getter": "get_payload_index", "setter": "set_payload_index", "index": 2, "description": "Indexed payload property." },
        \\        { "name": "plain_value", "type": "int", "getter": "get_plain_value", "setter": "set_plain_value", "description": "Plain inherited property." }
        \\      ]
        \\    },
        \\    {
        \\      "name": "HoverPayloadChild",
        \\      "api_type": "core",
        \\      "inherits": "HoverPayloadBase",
        \\      "brief_description": "Derived with no own properties.",
        \\      "description": "Derived class.",
        \\      "is_instantiable": true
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
    const api = try Api.init(arena, parsed.value, config, catalog);
    const build_options: bindgen_options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = config },
        .interface_json = "interface.json",
        .output_dir = "bindgen-out",
    };
    const template_set = try bindgen_templates.load(arena, io, bindgen_options.default_custom_root);
    const planned = try bindgen_plan_build.build(arena, io, api, build_options, &template_set);
    try bindgen_plan_verify.verify(&planned, &api, io, build_options, &template_set);

    const base = findClass(planned.classes, "HoverPayloadBase");
    const child = findClass(planned.classes, "HoverPayloadChild");

    try std.testing.expectEqual(@as(usize, 3), base.properties.len);
    try std.testing.expectEqual(@as(usize, 0), child.properties.len);
    try std.testing.expectEqual(@as(usize, 3), child.property_exposures.len);
    try std.testing.expect(@sizeOf(bindgen_plan.ClassPropertyExposure) < @sizeOf(bindgen_plan.ClassProperty));

    const inherited = bindgen_plan.exposedProperty(planned.classes, child.property_exposures[0]);
    const owner = base.properties[0];
    try std.testing.expectEqualStrings(owner.name, inherited.name);
    try std.testing.expectEqualStrings(owner.type, inherited.type);
    try std.testing.expectEqualStrings(owner.getter.?, inherited.getter.?);
    try std.testing.expectEqualStrings(owner.setter.?, inherited.setter.?);
    try std.testing.expectEqual(owner.index, inherited.index);
    try std.testing.expectEqual(owner.multi_type, inherited.multi_type);
    try std.testing.expect(inherited.type_use != null);
    try std.testing.expectEqual(owner.type_use.?.type_id, inherited.type_use.?.type_id);
    try std.testing.expectEqual(@as(?[]const u8, null), inherited.description);
    try std.testing.expect(inherited.origin == .inherited);
    try std.testing.expectEqualStrings("HoverPayloadBase", inherited.origin.inherited.owner);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const tmp_root = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{&tmp.sub_path});
    const custom_root = try std.fs.path.join(arena, &.{ tmp_root, "custom" });
    try writeFixture(arena, io, custom_root, "classes/core/hover_payload_child.zig",
        \\// @section extend payload_name
        \\pub const payload_name_extension = true;
        \\// @section_end extend payload_name
        \\
        \\// @section extend payload_index
        \\pub const payload_index_extension = true;
        \\// @section_end extend payload_index
        \\
    );
    const render_options: bindgen_options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = config },
        .interface_json = "interface.json",
        .output_dir = try std.fs.path.join(arena, &.{ tmp_root, "bindgen" }),
        .custom_root = custom_root,
    };
    const classes_dir = try bindgen_class_gen.prepare(arena, io, render_options);
    for (planned.classes) |*planned_class| {
        try bindgen_class_gen.render(
            arena,
            io,
            render_options,
            planned_class,
            planned.classes,
            &planned.types,
            &template_set,
            classes_dir,
        );
    }
    const child_src = try Io.Dir.cwd().readFileAlloc(
        io,
        try std.fs.path.join(arena, &.{ render_options.output_dir, "classes/core/hover_payload_child.zig" }),
        arena,
        .unlimited,
    );
    const base_src = try Io.Dir.cwd().readFileAlloc(
        io,
        try std.fs.path.join(arena, &.{ render_options.output_dir, "classes/core/hover_payload_base.zig" }),
        arena,
        .unlimited,
    );

    const name_descriptor_lines = [_][]const u8{
        "        pub const payload_name = struct {",
        "            pub const Type = i64;",
        "            pub const getter: ?[]const u8 = \"get_payload_name\";",
        "            pub const setter: ?[]const u8 = \"set_payload_name\";",
        "            pub const index: ?i64 = null;",
    };
    const index_descriptor_lines = [_][]const u8{
        "        pub const payload_index = struct {",
        "            pub const Type = i64;",
        "            pub const getter: ?[]const u8 = \"get_payload_index\";",
        "            pub const setter: ?[]const u8 = \"set_payload_index\";",
        "            pub const index: ?i64 = 2;",
    };
    for (name_descriptor_lines) |line| {
        try expectLine(base_src, line);
        try expectLine(child_src, line);
    }
    for (index_descriptor_lines) |line| {
        try expectLine(base_src, line);
        try expectLine(child_src, line);
    }

    try expectLine(child_src, "    pub const payload_name_extension = true;");
    try expectLine(child_src, "    pub const payload_index_extension = true;");
    try std.testing.expectEqual(@as(usize, 1), countOccurrences(child_src, "pub const payload_name = struct {"));

    try std.testing.expect(std.mem.indexOf(u8, child_src, "pub const payload_name = Extends.") == null);
    try std.testing.expect(std.mem.indexOf(u8, child_src, "pub const payload_index = Extends.") == null);
    try std.testing.expect(std.mem.indexOf(u8, child_src, "Inherited from HoverPayloadBase.payload_name") == null);
    try std.testing.expect(std.mem.indexOf(u8, child_src, "Inherited from HoverPayloadBase.payload_index") == null);
    try expectLine(
        child_src,
        "        pub const plain_value = Extends.Properties.plain_value;",
    );
    try expectLine(child_src, "        /// Inherited from HoverPayloadBase.plain_value.");

    try std.testing.expectEqual(@as(usize, 1), countOccurrences(base_src, "pub const payload_name = struct {"));
    try std.testing.expectEqual(@as(usize, 1), countOccurrences(base_src, "pub const payload_index = struct {"));
    try std.testing.expectEqual(@as(usize, 1), countOccurrences(base_src, "/// Base payload property."));
    try std.testing.expectEqual(@as(usize, 0), countOccurrences(child_src, "Base payload property."));
}

fn findClass(classes: anytype, name: []const u8) @TypeOf(classes[0]) {
    for (classes) |planned_class| {
        if (std.mem.eql(u8, planned_class.name, name)) return planned_class;
    }
    @panic("test fixture class missing");
}

fn writeFixture(
    arena: Allocator,
    io: Io,
    custom_root: []const u8,
    relative_path: []const u8,
    source: []const u8,
) !void {
    const path = try std.fs.path.join(arena, &.{ custom_root, relative_path });
    if (std.fs.path.dirname(path)) |parent| {
        Io.Dir.cwd().createDirPath(io, parent) catch |err| {
            std.log.err("Failed to create custom fixture directory `{s}`: {}", .{ parent, err });
            return err;
        };
    }
    const file = Io.Dir.cwd().createFile(io, path, .{}) catch |err| {
        std.log.err("Failed to create custom fixture `{s}`: {}", .{ path, err });
        return err;
    };
    defer file.close(io);
    try file.writeStreamingAll(io, source);
}

fn expectLine(source: []const u8, expected: []const u8) !void {
    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |line| {
        if (std.mem.eql(u8, line, expected)) return;
    }
    std.debug.print("missing rendered line: `{s}`\n", .{expected});
    return error.MissingRenderedLine;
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
const Allocator = std.mem.Allocator;
const Io = std.Io;

const bindgen_options = @import("../bindgen/Options.zig");
const bindgen_class_gen = @import("../bindgen/class.zig");
const bindgen_plan = @import("../bindgen/plan.zig");
const bindgen_plan_build = @import("../bindgen/plan/build.zig");
const bindgen_plan_verify = @import("../bindgen/plan/verify.zig");
const bindgen_templates = @import("../bindgen/templates.zig");
const api_mod = @import("../model/Api.zig");
const Api = api_mod.Api;
const Schema = api_mod.Schema;
const BuildConfiguration = @import("../model/build_configuration.zig").BuildConfiguration;
const builtin_catalog = @import("../model/builtin_catalog.zig");
