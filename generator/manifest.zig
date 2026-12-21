pub const format_version: u32 = 1;

const max_manifest_bytes = 4 * 1024 * 1024;

const max_reported = 12;

const header =
    \\# Generated output ownership manifest. Do not edit.
    \\# Format 1; paths are output-root-relative, sorted, and timestamp-free.
    \\
;

pub const Manifest = struct {
    generator: []const u8,

    identity: []const []const u8,

    subtrees: []const []const u8,

    files: []const []const u8,
};

pub const Source = struct {
    generator: []const u8,
    identity: []const []const u8,
    subtrees: []const []const u8,
    files: []const []const u8,
};

pub fn build(arena: Allocator, source: Source) !Manifest {
    const generator = try validatedName(arena, source.generator);

    var identity: std.ArrayList([]const u8) = .empty;
    for (source.identity) |entry| {
        try identity.append(arena, try validatedEntry(arena, entry));
    }
    var subtrees: std.ArrayList([]const u8) = .empty;
    for (source.subtrees) |subtree| {
        if (!isSafePath(subtree)) return error.UnsafeManifestPath;
        try subtrees.append(arena, try arena.dupe(u8, subtree));
    }
    var files: std.ArrayList([]const u8) = .empty;
    for (source.files) |file| {
        if (!isSafePath(file)) return error.UnsafeManifestPath;
        try files.append(arena, try arena.dupe(u8, file));
    }

    return .{
        .generator = generator,
        .identity = try seal(arena, &identity),
        .subtrees = try seal(arena, &subtrees),
        .files = try seal(arena, &files),
    };
}

pub fn encode(arena: Allocator, manifest: *const Manifest) ![]const u8 {
    var buffer: std.ArrayList(u8) = .empty;
    try buffer.appendSlice(arena, header);
    try appendLine(arena, &buffer, "format", try std.fmt.allocPrint(arena, "{d}", .{format_version}));
    try appendLine(arena, &buffer, "generator", manifest.generator);
    for (manifest.identity) |entry| try appendLine(arena, &buffer, "option", entry);
    for (manifest.subtrees) |subtree| try appendLine(arena, &buffer, "subtree", subtree);
    for (manifest.files) |file| try appendLine(arena, &buffer, "file", file);
    return buffer.toOwnedSlice(arena);
}

fn appendLine(arena: Allocator, buffer: *std.ArrayList(u8), key: []const u8, value: []const u8) !void {
    try buffer.appendSlice(arena, try std.fmt.allocPrint(arena, "{s} {s}\n", .{ key, value }));
}

pub fn parse(arena: Allocator, contents: []const u8) !Manifest {
    var generator: ?[]const u8 = null;
    var format_seen = false;
    var identity: std.ArrayList([]const u8) = .empty;
    var subtrees: std.ArrayList([]const u8) = .empty;
    var files: std.ArrayList([]const u8) = .empty;

    var lines = std.mem.splitScalar(u8, contents, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (line.len == 0) continue;
        if (line[0] == '#') continue;
        const space = std.mem.indexOfScalar(u8, line, ' ') orelse return error.InvalidManifest;
        const key = line[0..space];
        const value = line[space + 1 ..];
        if (value.len == 0 or std.mem.indexOfAny(u8, value, " \t\r") != null) return error.InvalidManifest;

        if (std.mem.eql(u8, key, "format")) {
            if (format_seen) return error.InvalidManifest;
            const version = std.fmt.parseInt(u32, value, 10) catch return error.InvalidManifest;
            if (version != format_version) return error.UnsupportedManifestFormat;
            format_seen = true;
        } else if (std.mem.eql(u8, key, "generator")) {
            if (generator != null) return error.InvalidManifest;
            generator = try validatedName(arena, value);
        } else if (std.mem.eql(u8, key, "option")) {
            try identity.append(arena, try validatedEntry(arena, value));
        } else if (std.mem.eql(u8, key, "subtree")) {
            if (!isSafePath(value)) return error.UnsafeManifestPath;
            try subtrees.append(arena, try arena.dupe(u8, value));
        } else if (std.mem.eql(u8, key, "file")) {
            if (!isSafePath(value)) return error.UnsafeManifestPath;
            try files.append(arena, try arena.dupe(u8, value));
        } else {
            return error.InvalidManifest;
        }
    }
    if (!format_seen) return error.InvalidManifest;

    return .{
        .generator = generator orelse return error.InvalidManifest,
        .identity = try seal(arena, &identity),
        .subtrees = try seal(arena, &subtrees),
        .files = try seal(arena, &files),
    };
}

pub fn manifestPath(
    arena: Allocator,
    io: Io,
    cache_root: []const u8,
    output_dir: []const u8,
) ![]const u8 {
    return cache.manifestPath(arena, io, cache_root, output_dir);
}

pub fn load(
    arena: Allocator,
    io: Io,
    cache_root: []const u8,
    output_dir: []const u8,
) !?Manifest {
    const manifest_path = try manifestPath(arena, io, cache_root, output_dir);
    const contents = Io.Dir.cwd().readFileAlloc(
        io,
        manifest_path,
        arena,
        Io.Limit.limited(max_manifest_bytes),
    ) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    return try parse(arena, contents);
}

pub fn loadPrevious(
    arena: Allocator,
    io: Io,
    cache_root: []const u8,
    output_dir: []const u8,
) !?Manifest {
    return load(arena, io, cache_root, output_dir) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => {
            reportWarn("Ignoring generator manifest `{s}`: {}; stale paths are not deleted", .{
                try manifestPath(arena, io, cache_root, output_dir), err,
            });
            return null;
        },
    };
}

pub fn write(
    arena: Allocator,
    io: Io,
    cache_root: []const u8,
    output_dir: []const u8,
    manifest: *const Manifest,
) !void {
    const contents = try encode(arena, manifest);
    const manifest_path = try manifestPath(arena, io, cache_root, output_dir);
    const parent = std.fs.path.dirname(manifest_path) orelse cache.manifests_dir;
    const cwd = Io.Dir.cwd();
    cwd.createDirPath(io, parent) catch |err| {
        reportErr("Failed to create generator manifest directory `{s}`: {}", .{ parent, err });
        return err;
    };

    var random_bytes: [8]u8 = undefined;
    io.random(&random_bytes);
    const temp_path = try std.fmt.allocPrint(arena, "{s}.{x}.tmp", .{
        manifest_path,
        std.mem.readInt(u64, &random_bytes, .little),
    });
    errdefer cwd.deleteFile(io, temp_path) catch {};

    const file = cwd.createFile(io, temp_path, .{}) catch |err| {
        reportErr("Failed to create temporary generator manifest `{s}`: {}", .{ temp_path, err });
        return err;
    };
    file.writeStreamingAll(io, contents) catch |err| {
        file.close(io);
        reportErr("Failed to write generator manifest `{s}`: {}", .{ temp_path, err });
        return err;
    };
    file.close(io);
    cwd.rename(temp_path, cwd, manifest_path, io) catch |err| {
        reportErr("Failed to publish generator manifest `{s}`: {}", .{ manifest_path, err });
        return err;
    };
}

pub fn reconcile(
    arena: Allocator,
    io: Io,
    cache_root: []const u8,
    output_dir: []const u8,
    previous: ?*const Manifest,
    current: *const Manifest,
) !void {
    if (previous) |prev| {
        if (std.mem.eql(u8, prev.generator, current.generator)) {
            try deleteStale(arena, io, output_dir, prev, current);
        } else {
            reportWarn("Skipping stale-path deletion: manifest `{s}` belongs to generator `{s}`, not `{s}`", .{
                try manifestPath(arena, io, cache_root, output_dir), prev.generator, current.generator,
            });
        }
    }
    try write(arena, io, cache_root, output_dir, current);
}

fn deleteStale(
    arena: Allocator,
    io: Io,
    output_dir: []const u8,
    previous: *const Manifest,
    current: *const Manifest,
) !void {
    const cwd = Io.Dir.cwd();
    var undeletable: usize = 0;

    for (previous.files) |stale| {
        if (containsSorted(current.files, stale)) continue;

        if (isUnderAny(stale, current.subtrees)) continue;

        const final_path = try std.fs.path.join(arena, &.{ output_dir, stale });
        cwd.deleteFile(io, final_path) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => {
                if (undeletable < max_reported) {
                    reportErr("Failed to delete stale owned path `{s}`: {}", .{ final_path, err });
                }
                undeletable += 1;
                continue;
            },
        };
        deleteEmptyParents(arena, io, cwd, output_dir, stale);
    }

    if (undeletable != 0) {
        reportErr(
            "{d} stale owned path(s) could not be deleted; the previous manifest is kept so a retry can finish",
            .{undeletable},
        );
        return error.StalePathUndeletable;
    }
}

fn deleteEmptyParents(
    arena: Allocator,
    io: Io,
    cwd: Io.Dir,
    output_dir: []const u8,
    deleted: []const u8,
) void {
    var relative = std.fs.path.dirname(deleted);
    while (relative) |parent| {
        const full = std.fs.path.join(arena, &.{ output_dir, parent }) catch return;
        cwd.deleteDir(io, full) catch return;
        relative = std.fs.path.dirname(parent);
    }
}

pub fn check(
    arena: Allocator,
    io: Io,
    output_dir: []const u8,
    expected: *const Manifest,
    actual: *const Manifest,
) !void {
    var first_error: ?anyerror = null;

    if (!std.mem.eql(u8, expected.generator, actual.generator)) {
        reportErr("Manifest generator is `{s}` but the plan is `{s}`", .{
            actual.generator, expected.generator,
        });
        if (first_error == null) first_error = error.ForeignManifest;
    }
    if (!equalLists(actual.subtrees, expected.subtrees)) {
        reportListMismatch("owned subtree", expected.subtrees, actual.subtrees);
        if (first_error == null) first_error = error.ManifestSubtreeMismatch;
    }
    if (!equalLists(actual.identity, expected.identity)) {
        reportListMismatch("option", expected.identity, actual.identity);
        if (first_error == null) first_error = error.ManifestIdentityMismatch;
    }

    var missing: usize = 0;
    var stale: usize = 0;
    {
        var expected_index: usize = 0;
        var actual_index: usize = 0;
        while (expected_index < expected.files.len or actual_index < actual.files.len) {
            const order: std.math.Order = if (expected_index == expected.files.len)
                .gt
            else if (actual_index == actual.files.len)
                .lt
            else
                std.mem.order(u8, expected.files[expected_index], actual.files[actual_index]);
            switch (order) {
                .lt => {
                    if (missing < max_reported) {
                        reportErr("Planned path missing from the manifest: {s}", .{expected.files[expected_index]});
                    }
                    missing += 1;
                    expected_index += 1;
                },
                .gt => {
                    if (stale < max_reported) {
                        reportErr("Stale manifest-owned path not in the plan: {s}", .{actual.files[actual_index]});
                    }
                    stale += 1;
                    actual_index += 1;
                },
                .eq => {
                    expected_index += 1;
                    actual_index += 1;
                },
            }
        }
    }
    if (missing > max_reported) reportErr("... and {d} more planned paths missing from the manifest", .{missing - max_reported});
    if (stale > max_reported) reportErr("... and {d} more stale manifest paths", .{stale - max_reported});
    if (missing != 0) {
        if (first_error == null) first_error = error.ManifestMissingPath;
    }
    if (stale != 0) {
        if (first_error == null) first_error = error.ManifestStalePath;
    }

    const cwd = Io.Dir.cwd();
    var absent: usize = 0;
    var empty: usize = 0;
    for (actual.files) |file| {
        const full_path = try std.fs.path.join(arena, &.{ output_dir, file });
        const stat = cwd.statFile(io, full_path, .{}) catch |err| switch (err) {
            error.FileNotFound => {
                if (absent < max_reported) {
                    reportErr("Manifest-owned file is missing from the tree: {s}", .{full_path});
                }
                absent += 1;
                continue;
            },
            else => return err,
        };
        if (stat.size == 0) {
            if (empty < max_reported) reportErr("Manifest-owned file is empty: {s}", .{full_path});
            empty += 1;
        }
    }
    if (absent > max_reported) reportErr("... and {d} more manifest-owned files missing from the tree", .{absent - max_reported});
    if (empty > max_reported) reportErr("... and {d} more empty manifest-owned files", .{empty - max_reported});
    if (absent != 0) {
        if (first_error == null) first_error = error.MissingManifestPath;
    }
    if (empty != 0) {
        if (first_error == null) first_error = error.EmptyManifestPath;
    }

    if (first_error) |err| return err;
}

fn reportListMismatch(
    comptime label: []const u8,
    expected: []const []const u8,
    actual: []const []const u8,
) void {
    var expected_index: usize = 0;
    var actual_index: usize = 0;
    var missing: usize = 0;
    var stale: usize = 0;
    while (expected_index < expected.len or actual_index < actual.len) {
        const order: std.math.Order = if (expected_index == expected.len)
            .gt
        else if (actual_index == actual.len)
            .lt
        else
            std.mem.order(u8, expected[expected_index], actual[actual_index]);
        switch (order) {
            .lt => {
                if (missing < max_reported) {
                    reportErr("Planned {s} missing from the manifest: {s}", .{ label, expected[expected_index] });
                }
                missing += 1;
                expected_index += 1;
            },
            .gt => {
                if (stale < max_reported) {
                    reportErr("Stale manifest {s} not in the plan: {s}", .{ label, actual[actual_index] });
                }
                stale += 1;
                actual_index += 1;
            },
            .eq => {
                expected_index += 1;
                actual_index += 1;
            },
        }
    }
    if (missing > max_reported) reportErr("... and {d} more planned {s}s missing", .{ missing - max_reported, label });
    if (stale > max_reported) reportErr("... and {d} more stale manifest {s}s", .{ stale - max_reported, label });
}

fn equalLists(first: []const []const u8, second: []const []const u8) bool {
    if (first.len != second.len) return false;
    for (first, second) |a, b| {
        if (!std.mem.eql(u8, a, b)) return false;
    }
    return true;
}

fn containsSorted(sorted: []const []const u8, needle: []const u8) bool {
    var low: usize = 0;
    var high: usize = sorted.len;
    while (low < high) {
        const mid = low + (high - low) / 2;
        switch (std.mem.order(u8, needle, sorted[mid])) {
            .lt => high = mid,
            .gt => low = mid + 1,
            .eq => return true,
        }
    }
    return false;
}

fn isUnderAny(path: []const u8, subtrees: []const []const u8) bool {
    for (subtrees) |subtree| {
        if (path.len > subtree.len and
            std.mem.startsWith(u8, path, subtree) and
            path[subtree.len] == '/')
        {
            return true;
        }
    }
    return false;
}

fn seal(arena: Allocator, list: *std.ArrayList([]const u8)) ![]const []const u8 {
    std.mem.sort([]const u8, list.items, {}, lessThan);
    var index: usize = 1;
    while (index < list.items.len) : (index += 1) {
        if (std.mem.eql(u8, list.items[index - 1], list.items[index])) return error.DuplicateManifestEntry;
    }
    return list.toOwnedSlice(arena);
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

fn validatedName(arena: Allocator, name: []const u8) ![]const u8 {
    if (name.len == 0 or std.mem.indexOfAny(u8, name, " \t\r\n") != null) return error.InvalidManifest;
    return arena.dupe(u8, name);
}

fn validatedEntry(arena: Allocator, entry: []const u8) ![]const u8 {
    if (entry.len == 0 or std.mem.indexOfAny(u8, entry, " \t\r\n") != null) return error.InvalidManifest;
    return arena.dupe(u8, entry);
}

fn isSafePath(path: []const u8) bool {
    if (path.len == 0) return false;
    if (std.fs.path.isAbsolute(path)) return false;
    if (path[0] == '/' or path[0] == '\\') return false;
    if (std.mem.indexOfScalar(u8, path, '\\') != null) return false;
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| {
        if (part.len == 0) return false;
        if (std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, "..")) return false;
        if (std.mem.indexOfScalar(u8, part, ':') != null) return false;
    }
    return true;
}

fn reportErr(comptime fmt: []const u8, args: anytype) void {
    if (builtin.is_test) return;
    std.log.err(fmt, args);
}

fn reportWarn(comptime fmt: []const u8, args: anytype) void {
    if (builtin.is_test) return;
    std.log.warn(fmt, args);
}

test "manifest encoding is deterministic and round-trips" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const first = try build(arena, .{
        .generator = "bindgen",
        .identity = &.{ "strip-deprecation=false", "build-configuration=float_64" },
        .subtrees = &.{ "utility", "builtins" },
        .files = &.{ "utility/utility.zig", "builtins/builtins.zig" },
    });
    const second = try build(arena, .{
        .generator = "bindgen",
        .identity = &.{ "build-configuration=float_64", "strip-deprecation=false" },
        .subtrees = &.{ "builtins", "utility" },
        .files = &.{ "builtins/builtins.zig", "utility/utility.zig" },
    });

    const first_bytes = try encode(arena, &first);
    const second_bytes = try encode(arena, &second);
    try std.testing.expectEqualStrings(first_bytes, second_bytes);
    try std.testing.expect(std.mem.indexOf(u8, first_bytes, "\r") == null);
    try std.testing.expect(std.mem.startsWith(u8, first_bytes, "# Generated output ownership manifest"));
    try std.testing.expect(std.mem.indexOf(u8, first_bytes, "format 1\n") != null);

    const parsed = try parse(arena, first_bytes);
    try std.testing.expectEqualStrings("bindgen", parsed.generator);
    try std.testing.expectEqual(@as(usize, 2), parsed.identity.len);
    try std.testing.expectEqualStrings("builtins", parsed.subtrees[0]);
    try std.testing.expectEqualStrings("builtins/builtins.zig", parsed.files[0]);

    const parsed_bytes = try encode(arena, &parsed);
    try std.testing.expectEqualStrings(first_bytes, parsed_bytes);
}

test "manifest parsing rejects foreign, unsupported, duplicate and unsafe entries" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try std.testing.expectError(error.DuplicateManifestEntry, parse(arena, "format 1\ngenerator bindgen\nfile a.zig\nfile a.zig\n"));
    try std.testing.expectError(error.UnsupportedManifestFormat, parse(arena, "format 2\ngenerator bindgen\n"));
    try std.testing.expectError(error.InvalidManifest, parse(arena, "generator bindgen\n"));
    try std.testing.expectError(error.InvalidManifest, parse(arena, "format 1\ngenerator bindgen\nunknown value\n"));
    try std.testing.expectError(error.UnsafeManifestPath, parse(arena, "format 1\ngenerator bindgen\nfile ../escape.zig\n"));
    try std.testing.expectError(error.UnsafeManifestPath, parse(arena, "format 1\ngenerator bindgen\nsubtree /abs\n"));
    try std.testing.expectError(error.InvalidManifest, parse(arena, "format 1\n"));
}

test "manifest identity and planned sets are compared without walking the tree" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmpRoot(arena, &tmp);

    try writeFile(io, tmp.dir, "constants.zig", "// constants\n");
    try writeFile(io, tmp.dir, "classes/classes.zig", "// classes\n");

    const expected = try build(arena, .{
        .generator = "codegen",
        .identity = &.{ "member-initialization=none", "strip-deprecation=false" },
        .subtrees = &.{"classes"},
        .files = &.{ "classes/classes.zig", "constants.zig" },
    });
    const actual = try build(arena, .{
        .generator = "codegen",
        .identity = &.{ "member-initialization=none", "strip-deprecation=false" },
        .subtrees = &.{"classes"},
        .files = &.{ "classes/classes.zig", "constants.zig" },
    });
    try check(arena, io, root, &expected, &actual);

    const changed_identity = try build(arena, .{
        .generator = "codegen",
        .identity = &.{"member-initialization=zero"},
        .subtrees = &.{"classes"},
        .files = &.{ "classes/classes.zig", "constants.zig" },
    });
    try std.testing.expectError(
        error.ManifestIdentityMismatch,
        check(arena, io, root, &expected, &changed_identity),
    );

    const missing = try build(arena, .{
        .generator = "codegen",
        .identity = &.{ "member-initialization=none", "strip-deprecation=false" },
        .subtrees = &.{"classes"},
        .files = &.{ "classes/classes.zig", "constants.zig", "enums.zig" },
    });
    try std.testing.expectError(error.ManifestMissingPath, check(arena, io, root, &missing, &expected));

    const extra = try build(arena, .{
        .generator = "codegen",
        .identity = &.{ "member-initialization=none", "strip-deprecation=false" },
        .subtrees = &.{"classes"},
        .files = &.{ "classes/classes.zig", "constants.zig", "stale.zig" },
    });
    try std.testing.expectError(error.ManifestStalePath, check(arena, io, root, &expected, &extra));

    const absent = try build(arena, .{
        .generator = "codegen",
        .identity = &.{ "member-initialization=none", "strip-deprecation=false" },
        .subtrees = &.{"classes"},
        .files = &.{ "classes/classes.zig", "constants.zig", "enums.zig" },
    });
    try std.testing.expectError(error.MissingManifestPath, check(arena, io, root, &absent, &absent));
    try writeFile(io, tmp.dir, "enums.zig", "");
    try std.testing.expectError(error.EmptyManifestPath, check(arena, io, root, &absent, &absent));
}

test "manifest write is atomic and load reads the previous run from an alternate cache root" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmpRoot(arena, &tmp);
    const cache_root = try tmpCacheRoot(arena, &tmp);
    const manifest_path = try manifestPath(arena, io, cache_root, root);

    try std.testing.expect(std.mem.startsWith(u8, manifest_path, cache_root));
    try std.testing.expect(std.mem.indexOf(u8, manifest_path, cache.manifests_dir) != null);
    try std.testing.expect((try load(arena, io, cache_root, root)) == null);

    const default_cache_root = try cache.resolveRoot(arena, io, cache.default_root);
    try std.testing.expect((try load(arena, io, default_cache_root, root)) == null);

    const first = try build(arena, .{
        .generator = "bindgen",
        .identity = &.{"strip-deprecation=false"},
        .subtrees = &.{"builtins"},
        .files = &.{ "builtins/builtins.zig", "constants.zig" },
    });
    try write(arena, io, cache_root, root, &first);
    const loaded = (try load(arena, io, cache_root, root)).?;
    try std.testing.expectEqualStrings("bindgen", loaded.generator);
    try std.testing.expectEqual(@as(usize, 2), loaded.files.len);

    const second = try build(arena, .{
        .generator = "bindgen",
        .identity = &.{"strip-deprecation=false"},
        .subtrees = &.{"builtins"},
        .files = &.{"builtins/builtins.zig"},
    });
    try write(arena, io, cache_root, root, &second);
    const reloaded = (try load(arena, io, cache_root, root)).?;
    try std.testing.expectEqual(@as(usize, 1), reloaded.files.len);
    var dir = try Io.Dir.cwd().openDir(io, std.fs.path.dirname(manifest_path).?, .{ .iterate = true });
    defer dir.close(io);
    var iterator = dir.iterate();
    while (try iterator.next(io)) |entry| {
        try std.testing.expect(!std.mem.endsWith(u8, entry.name, ".tmp"));
    }
}

test "one output root has one manifest per configured cache root" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const tmp_root = try tmpRoot(arena, &tmp);
    const root = try std.fs.path.join(arena, &.{ tmp_root, "out" });
    const first_cache = try alternateCacheRoot(arena, tmp_root, "cache-a");
    const second_cache = try alternateCacheRoot(arena, tmp_root, "cache-b");

    const first = try build(arena, .{
        .generator = "bindgen",
        .identity = &.{"strip-deprecation=false"},
        .subtrees = &.{"builtins"},
        .files = &.{ "builtins/builtins.zig", "constants.zig" },
    });
    const second = try build(arena, .{
        .generator = "bindgen",
        .identity = &.{"strip-deprecation=true"},
        .subtrees = &.{"builtins"},
        .files = &.{"builtins/builtins.zig"},
    });
    try write(arena, io, first_cache, root, &first);
    try write(arena, io, second_cache, root, &second);

    const first_loaded = (try load(arena, io, first_cache, root)).?;
    const second_loaded = (try load(arena, io, second_cache, root)).?;
    try std.testing.expectEqual(@as(usize, 2), first_loaded.files.len);
    try std.testing.expectEqual(@as(usize, 1), second_loaded.files.len);
    try std.testing.expect(!std.mem.eql(
        u8,
        try manifestPath(arena, io, first_cache, root),
        try manifestPath(arena, io, second_cache, root),
    ));
}

test "reconcile deletes only previous-manifest-owned paths absent from the new plan" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmpRoot(arena, &tmp);
    const cache_root = try tmpCacheRoot(arena, &tmp);
    const cwd = Io.Dir.cwd();

    try writeFile(io, tmp.dir, "hand_written.zig", "// hand written\n");
    try writeFile(io, tmp.dir, "constants.zig", "// old constants\n");
    try writeFile(io, tmp.dir, "legacy/shadow.zig", "// stale\n");

    var previous = try build(arena, .{
        .generator = "codegen",
        .identity = &.{"strip-deprecation=false"},
        .subtrees = &.{"classes"},
        .files = &.{ "classes/classes.zig", "constants.zig", "legacy/shadow.zig" },
    });
    const current = try build(arena, .{
        .generator = "codegen",
        .identity = &.{"strip-deprecation=false"},
        .subtrees = &.{"classes"},
        .files = &.{"classes/classes.zig"},
    });

    try reconcile(arena, io, cache_root, root, &previous, &current);

    try std.testing.expect(!try pathExists(io, cwd, try std.fs.path.join(arena, &.{ root, "constants.zig" })));
    try std.testing.expect(!try pathExists(io, cwd, try std.fs.path.join(arena, &.{ root, "legacy/shadow.zig" })));

    try std.testing.expect(!try pathExists(io, cwd, try std.fs.path.join(arena, &.{ root, "legacy" })));
    try std.testing.expectEqualStrings(
        "// hand written\n",
        try readFileAt(arena, io, root, "hand_written.zig"),
    );
    try std.testing.expect((try load(arena, io, cache_root, root)) != null);
    try std.testing.expectEqual(@as(usize, 1), (try load(arena, io, cache_root, root)).?.files.len);
}

test "reconcile with no previous manifest only records the new manifest" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmpRoot(arena, &tmp);
    const cache_root = try tmpCacheRoot(arena, &tmp);

    const current = try build(arena, .{
        .generator = "bindgen",
        .identity = &.{"strip-deprecation=false"},
        .subtrees = &.{"classes"},
        .files = &.{"classes/classes.zig"},
    });
    try reconcile(arena, io, cache_root, root, null, &current);
    try std.testing.expectEqual(@as(usize, 1), (try load(arena, io, cache_root, root)).?.files.len);
}

fn tmpRoot(arena: std.mem.Allocator, tmp: *const std.testing.TmpDir) ![]const u8 {
    return std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}", .{&tmp.sub_path});
}

fn tmpCacheRoot(arena: std.mem.Allocator, tmp: *const std.testing.TmpDir) ![]const u8 {
    return alternateCacheRoot(arena, try tmpRoot(arena, tmp), "cache");
}

fn alternateCacheRoot(arena: std.mem.Allocator, base: []const u8, name: []const u8) ![]const u8 {
    return std.fs.path.join(arena, &.{ base, name });
}

fn writeFile(io: Io, dir: Io.Dir, path: []const u8, contents: []const u8) !void {
    if (std.fs.path.dirname(path)) |parent| try dir.createDirPath(io, parent);
    const file = try dir.createFile(io, path, .{});
    defer file.close(io);
    try file.writeStreamingAll(io, contents);
}

fn readFileAt(arena: std.mem.Allocator, io: Io, dir: []const u8, file: []const u8) ![]const u8 {
    const full = try std.fs.path.join(arena, &.{ dir, file });
    return Io.Dir.cwd().readFileAlloc(io, full, arena, .unlimited);
}

fn pathExists(io: Io, dir: Io.Dir, path: []const u8) !bool {
    dir.access(io, path, .{}) catch return false;
    return true;
}

const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const cache = @import("cache.zig");
