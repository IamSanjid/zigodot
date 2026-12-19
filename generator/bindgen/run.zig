pub fn run(arena: Allocator, io: Io, args: []const [:0]const u8) !void {
    var options = try Options.parseFromArgs(args);
    var custom_cache = custom_code.Cache.init(arena, io);
    options.custom_cache = &custom_cache;
    std.debug.print("Parsed options: {f}\n", .{options});

    benchmark.mark("input load");
    const interface_json = try load.loadInterface(arena, io, options.interface_json);
    const schema = try load.loadExtensionApi(arena, io, options.api.extension_api_json);
    benchmark.mark("catalog/Api");

    std.debug.print("Parsed interface JSON: types: {}, interface: {}\n", .{
        interface_json.types.len,
        interface_json.interface.len,
    });
    std.debug.print("Parsed extension API JSON: builtin classes: {}, classes: {}, singletons: {}, native: {}, utility: {}, sizes configs: {}, offset configs: {}, constants: {}, enums: {}\n", .{
        schema.builtin_classes.len,
        schema.classes.len,
        schema.singletons.len,
        schema.native_structures.len,
        schema.utility_functions.len,
        schema.builtin_class_sizes.len,
        schema.builtin_class_member_offsets.len,
        schema.global_constants.len,
        schema.global_enums.len,
    });

    const catalog = try BuiltinCatalog.init(arena, io, schema, options);
    const api = try Api.initWithInterface(
        arena,
        schema,
        options.api.builtin_build_conf,
        catalog.entries,
        .{
            .names = .bindgen,
            .interface = try interface_types.Registry.init(arena, interface_json.types, false),
        },
    );

    try emit.run(arena, io, interface_json, &api, options);
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const benchmark = @import("../benchmark.zig");
const cli = @import("../cli.zig");
const load = cli.load;
const model = @import("../model.zig");
const Api = model.Api;
const interface_types = model.interface_types;
const Options = @import("Options.zig");
const BuiltinCatalog = @import("builtin_catalog.zig").BuiltinCatalog;
const custom_code = @import("custom.zig");
const emit = @import("emit.zig");
