//! Generation benchmark harness behind `zig build benchmark-generator`.
//!
//! Runs the real generator several times (bindgen then codegen per iteration)
//! into output roots under the build cache root, reports median wall time plus
//! deterministic output metrics (files, bytes, newline count), and compares
//! those deterministic metrics against a stored baseline. Timing is advisory:
//! it varies by host and load, so it is reported but never enforced.
//!
//! The generated trees are scratch output, not cache-worthy state: they are
//! deleted after every run, successful or not, and only the baseline file
//! survives under the global cache. Pass `--keep` to retain the work tree for
//! inspection (it then stays until the next benchmark run clears it).
//!
//! The generator itself takes an opt-in `--benchmark` flag that prints a
//! per-phase table; this harness passes it only on the last iteration so the
//! phase breakdown is visible once without flooding all iterations.

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const raw = try init.minimal.args.toSlice(arena);

    const generator = argValue(raw, "--generator") orelse return usage("missing --generator");
    const interface_json = argValue(raw, "--interface-json") orelse return usage("missing --interface-json");
    const extension_api_json = argValue(raw, "--extension-api-json") orelse
        return usage("missing --extension-api-json");
    const cache_root = argValue(raw, "--cache-root") orelse return usage("missing --cache-root");
    const fingerprint = argValue(raw, "--fingerprint") orelse "defaults";
    const builtin_build_conf = argValue(raw, "--builtin-build-conf") orelse "float_64";
    const member_initialization = argValue(raw, "--member-initialization") orelse "none";
    const strip_deprecation = argValue(raw, "--strip-deprecation") orelse "false";
    const iterations = parseIterations(argValue(raw, "--iterations")) orelse
        return usage("invalid --iterations");
    const update_baseline = flagPresent(raw, "--update-baseline");
    const keep_work_tree = flagPresent(raw, "--keep");

    const work_root = try path.join(arena, &.{ cache_root, "generator", "benchmark" });
    // The baseline outlives the per-run output roots: it lives beside them, not
    // inside the work tree this harness clears and then removes.
    const baseline_path = try path.join(arena, &.{ cache_root, "generator", "benchmark-baseline.txt" });

    // Only cache-owned state survives between runs; output roots are rebuilt.
    Io.Dir.cwd().deleteTree(io, work_root) catch {};
    try Io.Dir.cwd().createDirPath(io, work_root);
    // The generated trees are disposable by default. `defer` (not only
    // `errdefer`) means a failed benchmark also drops them, so a broken run
    // cannot leave ~400 MB behind; the baseline is written only on success and
    // is never removed here.
    defer {
        if (!keep_work_tree) removeWorkTree(io, work_root);
    }

    const options: RunOptions = .{
        .generator = generator,
        .interface_json = interface_json,
        .extension_api_json = extension_api_json,
        .builtin_build_conf = builtin_build_conf,
        .member_initialization = member_initialization,
        .strip_deprecation = strip_deprecation,
    };

    var walls: [max_iterations]u64 = undefined;
    var metrics: [max_iterations]Metrics = undefined;
    for (0..iterations) |index| {
        const run_root = try std.fmt.allocPrint(arena, "{s}/run-{d}", .{ work_root, index + 1 });
        const bindgen_root = try path.join(arena, &.{ run_root, "bindings" });
        const codegen_root = try path.join(arena, &.{ run_root, "codegen" });

        // The last iteration streams the generator output so the opt-in
        // per-phase table is part of the harness output.
        const visible = index + 1 == iterations;
        var wall_ns: u64 = 0;
        wall_ns += try runGenerator(io, arena, options, .bindgen, bindgen_root, work_root, visible);
        wall_ns += try runGenerator(io, arena, options, .codegen, codegen_root, work_root, visible);

        var run_metrics: Metrics = .{};
        try scanTree(io, arena, bindgen_root, &run_metrics);
        try scanTree(io, arena, codegen_root, &run_metrics);
        walls[index] = wall_ns;
        metrics[index] = run_metrics;
    }

    for (metrics[1..iterations], 1..) |value, index| {
        if (!value.eql(metrics[0])) {
            std.debug.print(
                "benchmark-generator: non-deterministic output metrics: run 1 (files={d} bytes={d} lines={d}) vs run {d} (files={d} bytes={d} lines={d})\n",
                .{
                    metrics[0].files,
                    metrics[0].bytes,
                    metrics[0].lines,
                    index + 1,
                    value.files,
                    value.bytes,
                    value.lines,
                },
            );
            return error.NonDeterministicOutput;
        }
    }

    std.debug.print("\ngenerator benchmark: {d} iterations (bindgen + codegen each)\n", .{iterations});
    std.debug.print("work tree: {s} ({s})\n", .{
        work_root,
        if (keep_work_tree) "kept (--keep)" else "removed after this run",
    });
    std.debug.print("{s:<4} {s:>12} {s:>8} {s:>14} {s:>12}\n", .{ "run", "wall_ms", "files", "bytes", "lines" });
    for (0..iterations) |index| {
        std.debug.print("{d:<4} {d:>12.1} {d:>8} {d:>14} {d:>12}\n", .{
            index + 1,
            @as(f64, @floatFromInt(walls[index])) / std.time.ns_per_ms,
            metrics[index].files,
            metrics[index].bytes,
            metrics[index].lines,
        });
    }
    std.debug.print("{s:<4} {d:>12.1} {d:>8} {d:>14} {d:>12}\n", .{
        "med",
        medianMs(&walls, iterations),
        metrics[0].files,
        metrics[0].bytes,
        metrics[0].lines,
    });

    try reportBaseline(io, arena, baseline_path, fingerprint, update_baseline, &metrics[0], medianMs(&walls, iterations));
    std.debug.print("timing is advisory; files/bytes/lines are enforced budgets\n", .{});
}

const max_iterations = 9;

const RunOptions = struct {
    generator: []const u8,
    interface_json: []const u8,
    extension_api_json: []const u8,
    builtin_build_conf: []const u8,
    member_initialization: []const u8,
    strip_deprecation: []const u8,
};

const Mode = enum { bindgen, codegen };

/// Deterministic output facts for one generation run.
const Metrics = struct {
    files: u64 = 0,
    bytes: u64 = 0,
    /// Newline count, i.e. `wc -l`; every generated file ends with a newline.
    lines: u64 = 0,

    fn eql(a: Metrics, b: Metrics) bool {
        return a.files == b.files and a.bytes == b.bytes and a.lines == b.lines;
    }
};

fn runGenerator(
    io: Io,
    arena: Allocator,
    options: RunOptions,
    mode: Mode,
    output_root: []const u8,
    state_root: []const u8,
    visible: bool,
) !u64 {
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.append(arena, options.generator);
    try argv.append(arena, @tagName(mode));
    try argv.append(arena, try std.fmt.allocPrint(arena, "--extension-api-json={s}", .{options.extension_api_json}));
    try argv.append(arena, try std.fmt.allocPrint(arena, "--cache-root={s}", .{state_root}));
    try argv.append(arena, try std.fmt.allocPrint(arena, "--builtin-build-conf={s}", .{options.builtin_build_conf}));
    try argv.append(
        arena,
        try std.fmt.allocPrint(arena, "--member-initialization={s}", .{options.member_initialization}),
    );
    try argv.append(
        arena,
        try std.fmt.allocPrint(arena, "--strip-deprecation={s}", .{options.strip_deprecation}),
    );
    switch (mode) {
        .bindgen => {
            try argv.append(
                arena,
                try std.fmt.allocPrint(arena, "--interface-json={s}", .{options.interface_json}),
            );
            try argv.append(arena, try std.fmt.allocPrint(arena, "--output-dir={s}", .{output_root}));
        },
        .codegen => {
            try argv.append(arena, try std.fmt.allocPrint(arena, "--out-dir={s}", .{output_root}));
        },
    }
    if (visible) try argv.append(arena, "--benchmark");

    const start = std.Io.Clock.Timestamp.now(io, .awake);
    var child = try std.process.spawn(io, .{
        .argv = argv.items,
        .stdin = .ignore,
        .stdout = if (visible) .inherit else .ignore,
        .stderr = if (visible) .inherit else .ignore,
    });
    defer child.kill(io);
    const term = try child.wait(io);
    switch (term) {
        .exited => |code| if (code != 0) {
            std.debug.print("benchmark-generator: {s} run failed: exited with code {d}\n", .{ @tagName(mode), code });
            return error.GeneratorFailed;
        },
        else => {
            std.debug.print("benchmark-generator: {s} run failed: {f}\n", .{ @tagName(mode), term });
            return error.GeneratorFailed;
        },
    }
    const end = std.Io.Clock.Timestamp.now(io, .awake);
    return @intCast(end.raw.nanoseconds - start.raw.nanoseconds);
}

/// Recursively counts files, bytes and newlines under `root`. A missing root
/// counts as empty so an optional category that generates nothing is not an
/// error here; the artifact-set check inside the generator is the real gate.
fn scanTree(io: Io, arena: Allocator, root: []const u8, into: *Metrics) !void {
    var dir = Io.Dir.cwd().openDir(io, root, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer dir.close(io);

    var walker = try dir.walk(arena);
    defer walker.deinit(io);

    var buffer: [64 * 1024]u8 = undefined;
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file) continue;
        const file = try entry.dir.openFile(io, entry.basename, .{});
        defer file.close(io);
        into.files += 1;
        const stat = try file.stat(io);
        into.bytes += stat.size;

        var offset: u64 = 0;
        while (true) {
            const read = try file.readPositionalAll(io, &buffer, offset);
            for (buffer[0..read]) |byte| {
                if (byte == '\n') into.lines += 1;
            }
            offset += read;
            if (read < buffer.len) break;
        }
    }
}

/// Compares or records deterministic budgets in `baseline_path`. A fingerprint
/// mismatch (different generator options) replaces the baseline: budgets are
/// only meaningful for one identity.
fn reportBaseline(
    io: Io,
    arena: Allocator,
    baseline_path: []const u8,
    fingerprint: []const u8,
    update: bool,
    metrics: *const Metrics,
    median_wall_ms: f64,
) !void {
    const existing = Io.Dir.cwd().readFileAlloc(io, baseline_path, arena, .limited(64 * 1024)) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };

    if (existing) |text| {
        const baseline = parseBaseline(text);
        if (baseline.fingerprint.len != 0 and !std.mem.eql(u8, baseline.fingerprint, fingerprint)) {
            try writeBaseline(io, arena, baseline_path, fingerprint, metrics, median_wall_ms);
            std.debug.print("baseline: options changed ({s} -> {s}); baseline replaced\n", .{
                baseline.fingerprint, fingerprint,
            });
            return;
        }
        if (!update) {
            if (baseline.files != metrics.files or baseline.bytes != metrics.bytes or baseline.lines != metrics.lines) {
                std.debug.print(
                    "baseline: FAILED deterministic budgets\n  expected files={d} bytes={d} lines={d}\n  actual   files={d} bytes={d} lines={d}\n",
                    .{ baseline.files, baseline.bytes, baseline.lines, metrics.files, metrics.bytes, metrics.lines },
                );
                std.debug.print("  rerun with -- --update-baseline to accept an intended change\n", .{});
                return error.BenchmarkBudgetExceeded;
            }
            std.debug.print("baseline: deterministic budgets match (files/bytes/lines)\n", .{});
            std.debug.print("baseline: timing advisory, recorded median {d:.1} ms, current {d:.1} ms\n", .{
                baseline.median_wall_ms, median_wall_ms,
            });
            return;
        }
    }

    try writeBaseline(io, arena, baseline_path, fingerprint, metrics, median_wall_ms);
    std.debug.print("baseline: written to {s}\n", .{baseline_path});
}

fn writeBaseline(
    io: Io,
    arena: Allocator,
    baseline_path: []const u8,
    fingerprint: []const u8,
    metrics: *const Metrics,
    median_wall_ms: f64,
) !void {
    const text = try std.fmt.allocPrint(
        arena,
        "# generated by zig build benchmark-generator; deterministic budgets only\nfingerprint={s}\nfiles={d}\nbytes={d}\nlines={d}\nmedian_ms={d:.1}\n",
        .{ fingerprint, metrics.files, metrics.bytes, metrics.lines, median_wall_ms },
    );
    // Write beside the baseline and rename over it: replacing budgets is an
    // atomic step, so an interrupted or failed run can never leave the cache
    // with a half-written or missing baseline.
    const temp_path = try std.fmt.allocPrint(arena, "{s}.tmp", .{baseline_path});
    defer Io.Dir.cwd().deleteFile(io, temp_path) catch {};
    try Io.Dir.cwd().writeFile(io, .{ .sub_path = temp_path, .data = text });
    try Io.Dir.cwd().rename(temp_path, Io.Dir.cwd(), baseline_path, io);
}

const Baseline = struct {
    fingerprint: []const u8 = "",
    files: u64 = 0,
    bytes: u64 = 0,
    lines: u64 = 0,
    median_wall_ms: f64 = 0,
};

fn parseBaseline(text: []const u8) Baseline {
    var baseline: Baseline = .{};
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        const key = line[0..eq];
        const value = line[eq + 1 ..];
        if (std.mem.eql(u8, key, "fingerprint")) {
            baseline.fingerprint = value;
        } else if (std.mem.eql(u8, key, "files")) {
            baseline.files = std.fmt.parseInt(u64, value, 10) catch continue;
        } else if (std.mem.eql(u8, key, "bytes")) {
            baseline.bytes = std.fmt.parseInt(u64, value, 10) catch continue;
        } else if (std.mem.eql(u8, key, "lines")) {
            baseline.lines = std.fmt.parseInt(u64, value, 10) catch continue;
        } else if (std.mem.eql(u8, key, "median_ms")) {
            baseline.median_wall_ms = std.fmt.parseFloat(f64, value) catch continue;
        }
    }
    return baseline;
}

fn medianMs(walls: []const u64, count: usize) f64 {
    var sorted: [max_iterations]f64 = undefined;
    for (0..count) |index| sorted[index] = @as(f64, @floatFromInt(walls[index])) / std.time.ns_per_ms;
    std.mem.sort(f64, sorted[0..count], {}, std.sort.asc(f64));
    return sorted[count / 2];
}

fn parseIterations(raw: ?[]const u8) ?usize {
    const text = raw orelse return 3;
    const value = std.fmt.parseInt(usize, text, 10) catch return null;
    if (value == 0 or value > max_iterations) return null;
    return value;
}

/// Reads `--name=value` or `--name value` from the process arguments. The last
/// occurrence wins, so passthru args (appended by `addPassthruArgs`) override
/// the defaults the build step supplies, e.g. `-- --iterations=1`.
fn argValue(args: []const [:0]const u8, name: []const u8) ?[]const u8 {
    var found: ?[]const u8 = null;
    var index: usize = 0;
    while (index < args.len) : (index += 1) {
        const arg = args[index];
        if (std.mem.eql(u8, arg, name)) {
            if (index + 1 < args.len) {
                found = args[index + 1];
                index += 1;
            }
            continue;
        }
        const eq = std.mem.indexOfScalar(u8, arg, '=') orelse continue;
        if (std.mem.eql(u8, arg[0..eq], name)) found = arg[eq + 1 ..];
    }
    return found;
}

fn flagPresent(args: []const [:0]const u8, name: []const u8) bool {
    for (args) |arg| {
        if (std.mem.eql(u8, arg, name)) return true;
    }
    return false;
}

fn usage(message: []const u8) error{Usage} {
    std.debug.print("benchmark-generator: {s}\n", .{message});
    return error.Usage;
}

/// Deletes the benchmark work tree. Cleanup is best effort: the benchmark has
/// already produced its result, so a locked or partially removed tree is
/// reported but does not turn a passing run into a failing one. The next run
/// clears any remainder before it starts.
fn removeWorkTree(io: Io, work_root: []const u8) void {
    Io.Dir.cwd().deleteTree(io, work_root) catch |err| {
        std.debug.print("benchmark-generator: could not remove work tree {s}: {s}\n", .{
            work_root, @errorName(err),
        });
    };
}

const std = @import("std");
const path = std.fs.path;
const Allocator = std.mem.Allocator;
const Io = std.Io;
