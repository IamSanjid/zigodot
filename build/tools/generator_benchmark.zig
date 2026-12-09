//! Generation benchmark harness behind `zig build benchmark-generator`.
//!
//! Runs the real generator several times (bindgen then codegen per iteration)
//! into output roots under the build cache root, reports per-backend and total
//! wall time plus deterministic output metrics (files, bytes, newline count, and
//! a SHA-256 rollup of every file), and compares those metrics against a stored
//! baseline. Timing is advisory: it varies by host and load, so it is reported
//! but never enforced.
//!
//! The harness holds an exclusive lock on `<cache-root>/generator/benchmark.lock`
//! for its whole run, so concurrent invocations (or one invocation and a manual
//! tree inspection) cannot clear each other's work roots or race the baseline.
//!
//! By default every iteration writes into a fresh output root (cold). Pass
//! `--warm` to reuse one output root across iterations, which exercises the
//! re-run path a normal `zig build gen` takes: previous manifest read, previous
//! tree moved aside, stale owned files deleted, warm OS cache. The baseline
//! records the mode, so cold and warm budgets never compare against each other.
//!
//! The generated trees are scratch output, not cache-worthy state: they are
//! deleted after every run, successful or not, and only the baseline file
//! survives under the cache root. Pass `--keep` to retain the work tree for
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
    const interface_import = argValue(raw, "--interface-import") orelse "godot_interface";
    const bindings_module = argValue(raw, "--bindings-module") orelse "bindings";
    const base_fingerprint = argValue(raw, "--fingerprint") orelse "defaults";
    const builtin_build_conf = argValue(raw, "--builtin-build-conf") orelse "float_64";
    const member_initialization = argValue(raw, "--member-initialization") orelse "none";
    const strip_deprecation = argValue(raw, "--strip-deprecation") orelse "false";
    const iterations = parseIterations(argValue(raw, "--iterations")) orelse
        return usage("invalid --iterations");
    const update_baseline = flagPresent(raw, "--update-baseline");
    const keep_work_tree = flagPresent(raw, "--keep");
    const warm = flagPresent(raw, "--warm");

    const work_root = try path.join(arena, &.{ cache_root, "generator", "benchmark" });
    // The baseline outlives the per-run output roots: it lives beside them, not
    // inside the work tree this harness clears and then removes.
    const baseline_path = try path.join(arena, &.{ cache_root, "generator", "benchmark-baseline.txt" });
    const fingerprint = try std.fmt.allocPrint(arena, "{s}/{s}", .{ base_fingerprint, if (warm) "warm" else "cold" });

    // One harness per cache root: the lock covers the work tree, the baseline
    // and the generator state the runs write under it.
    const lock_file = try acquireLock(arena, io, cache_root);
    defer lock_file.close(io);

    // Only cache-owned state survives between runs; output roots are rebuilt.
    // Fail closed on a stale tree: silently continuing would scan old files as
    // if the run had produced them.
    try Io.Dir.cwd().deleteTree(io, work_root);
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
        .interface_import = interface_import,
        .bindings_module = bindings_module,
        .extension_api_json = extension_api_json,
        .builtin_build_conf = builtin_build_conf,
        .member_initialization = member_initialization,
        .strip_deprecation = strip_deprecation,
    };

    var times: [max_iterations]RunTimes = undefined;
    var digests: [max_iterations]TreeDigest = undefined;
    for (0..iterations) |index| {
        // Warm mode reuses one root so every iteration after the first takes the
        // commit-over-existing-tree path. Cold mode gives each iteration a
        // pristine root.
        const run_root = if (warm)
            try path.join(arena, &.{ work_root, "warm" })
        else
            try std.fmt.allocPrint(arena, "{s}/run-{d}", .{ work_root, index + 1 });
        const bindgen_root = try path.join(arena, &.{ run_root, "bindings" });
        const codegen_root = try path.join(arena, &.{ run_root, "codegen" });

        // The last iteration streams the generator output so the opt-in
        // per-phase table is part of the harness output.
        const visible = index + 1 == iterations;
        var run_times: RunTimes = .{};
        run_times.bindgen_ns = try runGenerator(io, arena, options, .bindgen, bindgen_root, work_root, visible);
        run_times.codegen_ns = try runGenerator(io, arena, options, .codegen, codegen_root, work_root, visible);

        var digest: TreeDigest = .{};
        try digest.scan(io, arena, bindgen_root, "bindings");
        try digest.scan(io, arena, codegen_root, "codegen");
        digest.finish();

        times[index] = run_times;
        digests[index] = digest;
    }

    for (digests[1..iterations], 1..) |value, index| {
        if (!value.eql(digests[0])) {
            reportDigestMismatch(digests[0], value, index + 1);
            return error.NonDeterministicOutput;
        }
    }

    std.debug.print("\ngenerator benchmark: {d} iterations (bindgen + codegen each, {s} output roots)\n", .{
        iterations,
        if (warm) "warm" else "cold",
    });
    std.debug.print("work tree: {s} ({s})\n", .{
        work_root,
        if (keep_work_tree) "kept (--keep)" else "removed after this run",
    });
    std.debug.print("{s:<4} {s:>11} {s:>11} {s:>11} {s:>8} {s:>12} {s:>10} {s:>10}\n", .{
        "run", "bindgen_ms", "codegen_ms", "total_ms", "files", "bytes", "lines", "sha256",
    });
    for (0..iterations) |index| {
        printRun(index + 1, times[index], digests[index]);
    }
    printSummary(times[0..iterations], iterations, digests[0]);

    try reportBaseline(io, arena, baseline_path, fingerprint, update_baseline, digests[0], medianTotalMs(times[0..iterations], iterations));
    std.debug.print("timing is advisory; files/bytes/lines/tree hash are enforced budgets\n", .{});
}

const max_iterations = 9;

const RunOptions = struct {
    generator: []const u8,
    interface_json: []const u8,
    interface_import: []const u8,
    bindings_module: []const u8,
    extension_api_json: []const u8,
    builtin_build_conf: []const u8,
    member_initialization: []const u8,
    strip_deprecation: []const u8,
};

const Mode = enum { bindgen, codegen };

const RunTimes = struct {
    bindgen_ns: u64 = 0,
    codegen_ns: u64 = 0,

    fn totalNs(self: RunTimes) u64 {
        return self.bindgen_ns + self.codegen_ns;
    }
};

const sha256_len = std.crypto.hash.sha2.Sha256.digest_length;

const FileDigest = struct {
    path: []const u8,
    hash: [sha256_len]u8,
};

/// A run's output digest: aggregate counts plus one entry per file, so a
/// mismatch names the file instead of only the totals.
const TreeDigest = struct {
    files: u64 = 0,
    bytes: u64 = 0,
    lines: u64 = 0,
    rollup: [sha256_len]u8 = @splat(0),
    entries: std.ArrayList(FileDigest) = .empty,

    fn scan(self: *TreeDigest, io: Io, arena: Allocator, root: []const u8, label: []const u8) !void {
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

            var hasher = std.crypto.hash.sha2.Sha256.init(.{});
            var bytes: u64 = 0;
            var lines: u64 = 0;
            var offset: u64 = 0;
            while (true) {
                const read = try file.readPositionalAll(io, &buffer, offset);
                const chunk = buffer[0..read];
                hasher.update(chunk);
                lines += std.mem.count(u8, chunk, "\n");
                bytes += read;
                offset += read;
                if (read < buffer.len) break;
            }
            var hash: [sha256_len]u8 = undefined;
            hasher.final(&hash);

            try self.entries.append(arena, .{
                .path = try std.fmt.allocPrint(arena, "{s}/{s}", .{ label, entry.path }),
                .hash = hash,
            });
            self.files += 1;
            self.bytes += bytes;
            self.lines += lines;
        }
    }

    /// Sorts the file entries and folds them into one rollup hash. Entries are
    /// sorted because directory iteration order is not part of the contract.
    fn finish(self: *TreeDigest) void {
        std.mem.sort(FileDigest, self.entries.items, {}, lessThanPath);
        var hasher = std.crypto.hash.sha2.Sha256.init(.{});
        for (self.entries.items) |entry| {
            hasher.update(entry.path);
            hasher.update(&.{0});
            hasher.update(&entry.hash);
        }
        hasher.final(&self.rollup);
    }

    fn eql(a: TreeDigest, b: TreeDigest) bool {
        if (a.files != b.files or a.bytes != b.bytes or a.lines != b.lines) return false;
        if (!std.mem.eql(u8, &a.rollup, &b.rollup)) return false;
        if (a.entries.items.len != b.entries.items.len) return false;
        for (a.entries.items, b.entries.items) |left, right| {
            if (!std.mem.eql(u8, left.path, right.path)) return false;
            if (!std.mem.eql(u8, &left.hash, &right.hash)) return false;
        }
        return true;
    }
};

fn lessThanPath(_: void, a: FileDigest, b: FileDigest) bool {
    return std.mem.order(u8, a.path, b.path) == .lt;
}

fn reportDigestMismatch(expected: TreeDigest, actual: TreeDigest, run: usize) void {
    std.debug.print(
        "benchmark-generator: non-deterministic output: run 1 (files={d} bytes={d} lines={d}) vs run {d} (files={d} bytes={d} lines={d})\n",
        .{
            expected.files, expected.bytes, expected.lines,
            run,            actual.files,   actual.bytes,
            actual.lines,
        },
    );
    if (!std.mem.eql(u8, &expected.rollup, &actual.rollup)) {
        std.debug.print("  tree sha256: expected {x} actual {x}\n", .{
            expected.rollup,
            actual.rollup,
        });
    }
    const common = @min(expected.entries.items.len, actual.entries.items.len);
    for (expected.entries.items[0..common], actual.entries.items[0..common]) |left, right| {
        if (!std.mem.eql(u8, left.path, right.path)) {
            std.debug.print("  first differing entry: expected `{s}`, actual `{s}`\n", .{ left.path, right.path });
            return;
        }
        if (!std.mem.eql(u8, &left.hash, &right.hash)) {
            std.debug.print("  first differing file: `{s}` expected {x} actual {x}\n", .{
                left.path,
                left.hash,
                right.hash,
            });
            return;
        }
    }
    if (expected.entries.items.len != actual.entries.items.len) {
        std.debug.print("  file set differs after {d} common entries\n", .{common});
    }
}

fn printRun(index: usize, times: RunTimes, digest: TreeDigest) void {
    var hash_buffer: [8]u8 = undefined;
    const hash = std.fmt.bufPrint(&hash_buffer, "{x}", .{digest.rollup[0..4]}) catch "";
    std.debug.print("{d:<4} {d:>11.1} {d:>11.1} {d:>11.1} {d:>8} {d:>12} {d:>10} {s:>10}\n", .{
        index,
        nsToMs(times.bindgen_ns),
        nsToMs(times.codegen_ns),
        nsToMs(times.totalNs()),
        digest.files,
        digest.bytes,
        digest.lines,
        hash,
    });
}

fn printSummary(times: []const RunTimes, count: usize, digest: TreeDigest) void {
    var hash_buffer: [8]u8 = undefined;
    const hash = std.fmt.bufPrint(&hash_buffer, "{x}", .{digest.rollup[0..4]}) catch "";
    inline for (.{ .{ "med", Stat.med }, .{ "min", Stat.min }, .{ "max", Stat.max } }) |row| {
        const bindgen = statisticMs(times, count, .bindgen, row[1]);
        const codegen = statisticMs(times, count, .codegen, row[1]);
        std.debug.print("{s:<4} {d:>11.1} {d:>11.1} {d:>11.1} {d:>8} {d:>12} {d:>10} {s:>10}\n", .{
            row[0],
            bindgen,
            codegen,
            bindgen + codegen,
            digest.files,
            digest.bytes,
            digest.lines,
            hash,
        });
    }
}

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
            try argv.append(arena, try std.fmt.allocPrint(arena, "--interface-import={s}", .{options.interface_import}));
            try argv.append(arena, try std.fmt.allocPrint(arena, "--output-dir={s}", .{output_root}));
        },
        .codegen => {
            try argv.append(arena, try std.fmt.allocPrint(arena, "--bindings-module={s}", .{options.bindings_module}));
            try argv.append(
                arena,
                try std.fmt.allocPrint(arena, "--interface-json={s}", .{options.interface_json}),
            );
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

/// Compares or records deterministic budgets in `baseline_path`. A fingerprint
/// mismatch (different generator options or run mode) replaces the baseline:
/// budgets are only meaningful for one identity.
fn reportBaseline(
    io: Io,
    arena: Allocator,
    baseline_path: []const u8,
    fingerprint: []const u8,
    update: bool,
    digest: TreeDigest,
    median_wall_ms: f64,
) !void {
    const existing = Io.Dir.cwd().readFileAlloc(io, baseline_path, arena, .limited(64 * 1024)) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };

    if (existing) |text| {
        const baseline = try parseBaseline(text);
        if (baseline.fingerprint.len != 0 and !std.mem.eql(u8, baseline.fingerprint, fingerprint)) {
            try writeBaseline(io, arena, baseline_path, fingerprint, digest, median_wall_ms);
            std.debug.print("baseline: options changed ({s} -> {s}); baseline replaced\n", .{
                baseline.fingerprint, fingerprint,
            });
            return;
        }
        if (!update) {
            if (baseline.files != digest.files or baseline.bytes != digest.bytes or baseline.lines != digest.lines) {
                std.debug.print(
                    "baseline: FAILED deterministic budgets\n  expected files={d} bytes={d} lines={d}\n  actual   files={d} bytes={d} lines={d}\n",
                    .{ baseline.files, baseline.bytes, baseline.lines, digest.files, digest.bytes, digest.lines },
                );
                std.debug.print("  rerun with -- --update-baseline to accept an intended change\n", .{});
                return error.BenchmarkBudgetExceeded;
            }
            if (baseline.tree_sha256) |expected| {
                if (!std.mem.eql(u8, &expected, &digest.rollup)) {
                    std.debug.print(
                        "baseline: FAILED tree content hash\n  expected {x}\n  actual   {x}\n",
                        .{ expected, digest.rollup },
                    );
                    std.debug.print("  rerun with -- --update-baseline to accept an intended change\n", .{});
                    return error.BenchmarkBudgetExceeded;
                }
            } else {
                std.debug.print("baseline: legacy baseline has no tree hash; counts only\n", .{});
            }
            std.debug.print("baseline: deterministic budgets match (files/bytes/lines/tree hash)\n", .{});
            std.debug.print("baseline: timing advisory, recorded median {d:.1} ms, current {d:.1} ms\n", .{
                baseline.median_wall_ms, median_wall_ms,
            });
            return;
        }
    }

    try writeBaseline(io, arena, baseline_path, fingerprint, digest, median_wall_ms);
    std.debug.print("baseline: written to {s}\n", .{baseline_path});
}

fn writeBaseline(
    io: Io,
    arena: Allocator,
    baseline_path: []const u8,
    fingerprint: []const u8,
    digest: TreeDigest,
    median_wall_ms: f64,
) !void {
    const text = try std.fmt.allocPrint(
        arena,
        "# generated by zig build benchmark-generator; deterministic budgets only\nfingerprint={s}\nfiles={d}\nbytes={d}\nlines={d}\ntree_sha256={x}\nmedian_ms={d:.1}\n",
        .{
            fingerprint,
            digest.files,
            digest.bytes,
            digest.lines,
            digest.rollup,
            median_wall_ms,
        },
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
    tree_sha256: ?[sha256_len]u8 = null,
    median_wall_ms: f64 = 0,
};

fn parseBaseline(text: []const u8) !Baseline {
    var baseline: Baseline = .{};
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse {
            std.debug.print("benchmark-generator: ignoring malformed baseline line `{s}`\n", .{line});
            continue;
        };
        const key = line[0..eq];
        const value = std.mem.trimEnd(u8, line[eq + 1 ..], "\r");
        if (std.mem.eql(u8, key, "fingerprint")) {
            baseline.fingerprint = value;
        } else if (std.mem.eql(u8, key, "files")) {
            baseline.files = std.fmt.parseInt(u64, value, 10) catch return error.InvalidBaseline;
        } else if (std.mem.eql(u8, key, "bytes")) {
            baseline.bytes = std.fmt.parseInt(u64, value, 10) catch return error.InvalidBaseline;
        } else if (std.mem.eql(u8, key, "lines")) {
            baseline.lines = std.fmt.parseInt(u64, value, 10) catch return error.InvalidBaseline;
        } else if (std.mem.eql(u8, key, "tree_sha256")) {
            baseline.tree_sha256 = parseHexHash(value) orelse return error.InvalidBaseline;
        } else if (std.mem.eql(u8, key, "median_ms")) {
            baseline.median_wall_ms = std.fmt.parseFloat(f64, value) catch return error.InvalidBaseline;
        }
    }
    return baseline;
}

fn parseHexHash(text: []const u8) ?[sha256_len]u8 {
    if (text.len != sha256_len * 2) return null;
    var hash: [sha256_len]u8 = undefined;
    for (&hash, 0..) |*byte, index| {
        byte.* = std.fmt.parseInt(u8, text[index * 2 ..][0..2], 16) catch return null;
    }
    return hash;
}

const TimeField = enum { bindgen, codegen };

const Stat = enum { min, med, max };

/// One statistic of a per-backend wall-time series, in milliseconds. The median
/// of an even count is the mean of the two middle values.
fn statisticMs(walls: []const RunTimes, count: usize, field: TimeField, stat: Stat) f64 {
    var sorted: [max_iterations]u64 = undefined;
    for (walls[0..count], 0..) |value, index| {
        sorted[index] = switch (field) {
            .bindgen => value.bindgen_ns,
            .codegen => value.codegen_ns,
        };
    }
    std.mem.sort(u64, sorted[0..count], {}, std.sort.asc(u64));
    switch (stat) {
        .min => return nsToMs(sorted[0]),
        .max => return nsToMs(sorted[count - 1]),
        .med => {},
    }
    if (count % 2 == 1) return nsToMs(sorted[count / 2]);
    const lower: f64 = @floatFromInt(sorted[count / 2 - 1]);
    const upper: f64 = @floatFromInt(sorted[count / 2]);
    return (lower + upper) / 2 / std.time.ns_per_ms;
}

fn medianTotalMs(walls: []const RunTimes, count: usize) f64 {
    var sorted: [max_iterations]u64 = undefined;
    for (walls[0..count], 0..) |value, index| sorted[index] = value.totalNs();
    std.mem.sort(u64, sorted[0..count], {}, std.sort.asc(u64));
    if (count % 2 == 1) return nsToMs(sorted[count / 2]);
    const lower: f64 = @floatFromInt(sorted[count / 2 - 1]);
    const upper: f64 = @floatFromInt(sorted[count / 2]);
    return (lower + upper) / 2 / std.time.ns_per_ms;
}

fn nsToMs(ns: u64) f64 {
    return @as(f64, @floatFromInt(ns)) / std.time.ns_per_ms;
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

/// Takes the harness-wide lock under the cache root. The lock file stays in
/// place for later runs to re-lock; it is cache state, never project output.
fn acquireLock(arena: Allocator, io: Io, cache_root: []const u8) !Io.File {
    const lock_path = try path.join(arena, &.{ cache_root, "generator", "benchmark.lock" });
    const lock_dir = std.fs.path.dirname(lock_path) orelse ".";
    try Io.Dir.cwd().createDirPath(io, lock_dir);
    return Io.Dir.cwd().createFile(io, lock_path, .{
        .read = true,
        .truncate = false,
        .lock = .exclusive,
        .lock_nonblocking = true,
    }) catch |err| switch (err) {
        error.WouldBlock => {
            std.debug.print("benchmark-generator: another benchmark run holds `{s}`\n", .{lock_path});
            return error.BenchmarkBusy;
        },
        else => return err,
    };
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
