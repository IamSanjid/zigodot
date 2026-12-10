pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);

    var bench_storage: ?benchmark.Bench = null;
    if (benchmark.flagPresent(args)) {
        bench_storage = benchmark.Bench.init(init.io, "startup");
        benchmark.setActive(&bench_storage.?);
    }
    defer {
        benchmark.setActive(null);
        if (bench_storage) |*bench| bench.finish(init.arena.queryCapacity());
    }

    if (args.len < 2 or std.mem.eql(u8, args[1], "--help") or std.mem.eql(u8, args[1], "-h")) {
        try writeUsage();
        if (args.len < 2) return error.MissingSubcommand;
        return;
    }

    const command = args[1];
    if (std.mem.eql(u8, command, "bindgen")) {
        return bindgen.run(arena, init.io, args[2..]);
    }
    if (std.mem.eql(u8, command, "codegen")) {
        return codegen.run(arena, init.io, args[2..]);
    }

    std.log.err("Unknown generator subcommand: {s}", .{command});
    try writeUsage();
    return error.UnknownSubcommand;
}

fn writeUsage() !void {
    std.debug.print(
        \\Usage:
        \\  generator bindgen --interface-json=<path> --extension-api-json=<path> --output-dir=<path> [--cache-root=<path>]
        \\  generator codegen --extension-api-json=<path> --out-dir=<path> [--interface-json=<path>] [--cache-root=<path>]
        \\
        \\Shared options:
        \\  --benchmark           Print a per-phase wall-time table and the process
        \\                        arena high-water mark on stderr. Off by default;
        \\                        no allocation or output when absent.
        \\  --interface-json=<path>
        \\                        GDExtension interface declarations. Bindgen requires
        \\                        it; codegen uses it to spell raw C types as
        \\                        `bindings.interface.<Type>` and fails closed otherwise.
        \\  --cache-root=<path>   Generator state root. The run lock and the
        \\                        ownership manifest live under
        \\                        <cache-root>/generator/{{locks,manifests}}/
        \\                        <root-hash>.{{lock,manifest}}.
        \\                        The build passes the Zig global cache root, so
        \\                        every local `--cache-dir` build shares one lock
        \\                        and one manifest per output root; only a custom
        \\                        global cache root splits them. A direct run
        \\                        should pass that global root to share state with
        \\                        the build (`zig env` prints `global_cache_dir`);
        \\                        without this flag it falls back to `.zig-cache`
        \\                        resolved against the current directory.
        \\  --custom-root=<path>  Custom overlay tree root. Custom section
        \\                        reads and templates (`<path>/templates`)
        \\                        resolve under it in both backends; the
        \\                        default differs per backend
        \\                        (`generator/bindgen/custom` /
        \\                        `generator/codegen/custom`).
        \\  --builtin-build-conf <float_32|float_64|double_32|double_64>
        \\  --member-initialization <none|undefined|zero>
        \\  --strip-deprecation <true|false>
        \\
    , .{});
}

const std = @import("std");

const benchmark = @import("benchmark.zig");
const bindgen = @import("bindgen/run.zig");
const codegen = @import("codegen/run.zig");
