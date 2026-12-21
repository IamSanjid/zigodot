pub const std_options: std.Options = .{ .logFn = logFn };

// One global switch: sub-commands do not each declare --silent.
var silent = false;

/// Drops non-error logs while `--silent` is set; errors always pass through.
fn logFn(
    comptime message_level: std.log.Level,
    comptime scope: @EnumLiteral(),
    comptime format: []const u8,
    args: anytype,
) void {
    if (message_level != .err and silent) return;
    return std.log.defaultLog(message_level, scope, format, args);
}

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

    for (args) |arg| {
        if (std.mem.eql(u8, arg, "--silent") or std.mem.eql(u8, arg, "-s")) {
            silent = true;
            break;
        }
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
        \\  generator codegen --extension-api-json=<path> --output-dir=<path> [--interface-json=<path>] [--cache-root=<path>]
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
        \\  --silent, -s          Disable non-error diagnostic logging; errors are
        \\                        always logged. The build passes it for cacheable
        \\                        declared-output runs.
        \\  --build-configuration <float_32|float_64|double_32|double_64>
        \\  --member-initialization <none|undefined|zero>
        \\  --strip-deprecation <true|false>
        \\
    , .{});
}

const std = @import("std");

const benchmark = @import("benchmark.zig");
const bindgen = @import("bindgen.zig");
const codegen = @import("codegen.zig");
