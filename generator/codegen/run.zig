pub fn run(arena: Allocator, io: Io, args: []const [:0]const u8) !void {
    var options = try Options.parseFromArgs(args);
    var custom_cache = custom_code.Cache.init(arena, io);
    options.custom_cache = &custom_cache;
    std.debug.print("Parsed options: {f}\n", .{options});

    benchmark.mark("input load");
    const schema = try load.loadExtensionApi(arena, io, options.api.extension_api_json);
    // Interface declarations let the shared resolver spell C types that leak
    // into the extension API; generated code reaches them through `bindings`.
    const interface_lookup = if (options.interface_json) |path|
        try interface_types.Registry.init(arena, (try load.loadInterface(arena, io, path)).types, false)
    else
        interface_types.Registry{};
    benchmark.mark("catalog/Api");
    std.debug.print("Parsed extension API JSON: builtin classes: {}, classes: {}, singletons: {}, native: {}, global constants: {}, global enums: {}\n", .{
        schema.builtin_classes.len,
        schema.classes.len,
        schema.singletons.len,
        schema.native_structures.len,
        schema.global_constants.len,
        schema.global_enums.len,
    });

    const catalog = try builtin_catalog.collect(arena, schema, options.api.builtin_build_conf);
    const api = try Api.initWithInterface(
        arena,
        schema,
        options.api.builtin_build_conf,
        catalog,
        .{ .names = .codegen, .interface = interface_lookup },
    );

    try emit.run(arena, io, api, options);
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const benchmark = @import("../benchmark.zig");
const load = @import("../cli/load.zig");
const Api = @import("../model/Api.zig").Api;
const builtin_catalog = @import("../model/builtin_catalog.zig");
const interface_types = @import("../model/interface_types.zig");
const Options = @import("Options.zig");
const custom_code = @import("custom.zig");
const emit = @import("emit.zig");
