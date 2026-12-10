test "validate rejects a custom method colliding with an inherited virtual" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const custom_root = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{&tmp.sub_path});

    const parsed = try model.Schema.parse(arena, validateTestSource());
    const catalog = try builtin_catalog.collect(arena, parsed.value, .float_64);
    const api = try Api.init(arena, parsed.value, .float_64, catalog);
    const options: Options = .{
        .api = .{ .extension_api_json = "extension_api.json", .builtin_build_conf = .float_64 },
        .interface_json = "interface.json",
        .output_dir = "out",
        .custom_root = custom_root,
    };
    const templates = try template_mod.load(arena, io, custom_root);
    var planned = try plan_build.build(arena, io, api, options, &templates);
    planned.builtins = &.{.{ .name = "Variant", .file_name = "variant" }};

    try validate.validate(arena, io, &planned, &templates, options, &api.resolver);

    const node = findClass(planned.classes, "Node");
    const path = try std.fs.path.join(arena, &.{ custom_root, node.custom_path });
    if (std.fs.path.dirname(path)) |parent| try Io.Dir.cwd().createDirPath(io, parent);
    const file = try Io.Dir.cwd().createFile(io, path, .{});
    defer file.close(io);
    try file.writeStreamingAll(io,
        \\// @section artifact _init
        \\pub fn _init(self: *Node) void {}
        \\// @section_end artifact _init
        \\
    );

    try std.testing.expectError(
        error.DuplicateCustomMethod,
        validate.validate(arena, io, &planned, &templates, options, &api.resolver),
    );
}

fn findClass(classes: []const plan_mod.Class, name: []const u8) plan_mod.Class {
    for (classes) |class| {
        if (std.mem.eql(u8, class.name, name)) return class;
    }
    @panic("test fixture class missing");
}

fn validateTestSource() []const u8 {
    return
    \\{
    \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
    \\  "builtin_class_sizes": [
    \\    { "build_configuration": "float_64", "sizes": [] }
    \\  ],
    \\  "builtin_class_member_offsets": [
    \\    { "build_configuration": "float_64", "classes": [] }
    \\  ],
    \\  "builtin_classes": [],
    \\  "classes": [
    \\    {
    \\      "name": "Object",
    \\      "api_type": "core",
    \\      "is_instantiable": true,
    \\      "methods": [
    \\        { "name": "get_instance_id", "is_const": true, "hash": 1, "return_value": { "type": "int", "meta": "int64" } },
    \\        { "name": "_init", "is_virtual": true, "hash": 2, "return_value": { "type": "void" } }
    \\      ]
    \\    },
    \\    {
    \\      "name": "Node",
    \\      "api_type": "core",
    \\      "inherits": "Object",
    \\      "methods": [
    \\        { "name": "_process", "is_virtual": true, "hash": 3, "return_value": { "type": "void" }, "arguments": [{ "name": "p_delta", "type": "float" }] }
    \\      ]
    \\    }
    \\  ]
    \\}
    ;
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const builtin_catalog = @import("../model/builtin_catalog.zig");
const model = @import("../model/Api.zig");
const Api = model.Api;
const Options = @import("../bindgen/Options.zig");
const plan_build = @import("../bindgen/plan/build.zig");
const plan_mod = @import("../bindgen/plan.zig");
const template_mod = @import("../bindgen/templates.zig");
const validate = @import("../bindgen/validate.zig");
