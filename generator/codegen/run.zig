pub fn run(arena: Allocator, io: Io, args: []const [:0]const u8) !void {
    var options = try Options.parseFromArgs(args);
    var custom_cache = custom_code.Cache.init(arena, io);
    options.custom_cache = &custom_cache;

    std.log.info("Parsed options: {f}\n", .{options});

    benchmark.mark("input load");
    const schema = try load.loadExtensionApi(arena, io, options.api.extension_api_json);
    // Interface declarations let the shared resolver spell C types that leak
    // into the extension API; generated code reaches them through `bindings`.
    const interface_lookup = if (options.interface_json) |path|
        try interface_types.Registry.init(arena, (try load.loadInterface(arena, io, path)).types, false)
    else
        interface_types.Registry{};
    benchmark.mark("catalog/Api");

    std.log.info("Parsed extension API JSON: builtin classes: {}, classes: {}, singletons: {}, native: {}, global constants: {}, global enums: {}\n", .{
        schema.builtin_classes.len,
        schema.classes.len,
        schema.singletons.len,
        schema.native_structures.len,
        schema.global_constants.len,
        schema.global_enums.len,
    });

    const catalog = try builtin_catalog.collect(arena, schema, options.api.build_configuration);
    const api = try Api.initWithInterface(
        arena,
        schema,
        options.api.build_configuration,
        catalog,
        .{ .names = .codegen, .interface = interface_lookup },
    );

    try model.types.coverage.logReport(arena, schema, interface_lookup);

    try emit.run(arena, io, api, options);
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const benchmark = @import("../benchmark.zig");
const cli = @import("../cli.zig");
const load = cli.load;
const model = @import("../model.zig");
const Api = model.Api;
const builtin_catalog = model.builtin_catalog;
const interface_types = model.interface_types;
const Options = @import("Options.zig");
const custom_code = @import("custom.zig");
const emit = @import("emit.zig");
