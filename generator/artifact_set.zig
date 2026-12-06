fn report(comptime fmt: []const u8, args: anytype) void {
    if (builtin.is_test) return;
    std.log.err(fmt, args);
}

pub const Set = struct {
    arena: Allocator,
    paths: std.ArrayList([]const u8) = .empty,
    sealed: bool = false,

    pub fn init(arena: Allocator) Set {
        return .{ .arena = arena };
    }

    pub fn add(self: *Set, path: []const u8) !void {
        std.debug.assert(!self.sealed);
        try self.paths.append(self.arena, try self.arena.dupe(u8, path));
    }

    pub fn seal(self: *Set) !void {
        std.mem.sort([]const u8, self.paths.items, {}, lessThan);
        for (self.paths.items[1..], 1..) |path, index| {
            if (std.mem.eql(u8, self.paths.items[index - 1], path)) {
                report("Artifact `{s}` is planned more than once", .{path});
                return error.DuplicateArtifact;
            }
        }
        self.sealed = true;
    }

    pub fn count(self: *const Set) usize {
        return self.paths.items.len;
    }

    pub fn contains(self: *const Set, path: []const u8) bool {
        std.debug.assert(self.sealed);
        var low: usize = 0;
        var high: usize = self.paths.items.len;
        while (low < high) {
            const mid = low + (high - low) / 2;
            switch (std.mem.order(u8, path, self.paths.items[mid])) {
                .lt => high = mid,
                .gt => low = mid + 1,
                .eq => return true,
            }
        }
        return false;
    }
};

const max_reported = 12;

pub fn verifyStaged(
    arena: Allocator,
    io: Io,
    staged_root: []const u8,
    planned: *const Set,
) !void {
    std.debug.assert(planned.sealed);
    const cwd = Io.Dir.cwd();
    var dir = cwd.openDir(io, staged_root, .{ .iterate = true }) catch |err| {
        std.log.err("Failed to open staging directory `{s}`: {}", .{ staged_root, err });
        return err;
    };
    defer dir.close(io);

    var found: std.ArrayList([]const u8) = .empty;
    var empty: std.ArrayList([]const u8) = .empty;

    var walker = try dir.walk(arena);
    defer walker.deinit(io);
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file) continue;
        const path = try normalizePath(arena, entry.path);
        try found.append(arena, path);
        const stat = try entry.dir.statFile(io, entry.basename, .{});
        if (stat.size == 0) try empty.append(arena, path);
    }

    std.mem.sort([]const u8, empty.items, {}, lessThan);
    for (empty.items[0..@min(empty.items.len, max_reported)]) |path| {
        report("Staged artifact is empty: {s}", .{path});
    }
    if (empty.items.len > max_reported) {
        report("... and {d} more empty staged artifacts", .{empty.items.len - max_reported});
    }

    try verifyPaths(planned, found.items);
    if (empty.items.len != 0) return error.EmptyArtifact;
}

pub fn verifyPaths(
    planned: *const Set,
    staged_paths: [][]const u8,
) !void {
    std.debug.assert(planned.sealed);
    std.mem.sort([]const u8, staged_paths, {}, lessThan);

    var missing: usize = 0;
    var extra: usize = 0;
    {
        var planned_index: usize = 0;
        var staged_index: usize = 0;
        while (planned_index < planned.paths.items.len or staged_index < staged_paths.len) {
            const order: std.math.Order = if (planned_index == planned.paths.items.len)
                .gt
            else if (staged_index == staged_paths.len)
                .lt
            else
                std.mem.order(u8, planned.paths.items[planned_index], staged_paths[staged_index]);
            switch (order) {
                .lt => {
                    if (missing < max_reported) {
                        report("Missing planned artifact: {s}", .{planned.paths.items[planned_index]});
                    }
                    missing += 1;
                    planned_index += 1;
                },
                .gt => {
                    if (extra < max_reported) {
                        report("Unplanned staged artifact: {s}", .{staged_paths[staged_index]});
                    }
                    extra += 1;
                    staged_index += 1;
                },
                .eq => {
                    planned_index += 1;
                    staged_index += 1;
                },
            }
        }
    }
    if (missing > max_reported) report("... and {d} more missing artifacts", .{missing - max_reported});
    if (extra > max_reported) report("... and {d} more unplanned artifacts", .{extra - max_reported});
    if (missing != 0) {
        report("Artifact set mismatch: {d} planned, {d} staged, {d} missing", .{
            planned.paths.items.len, staged_paths.len, missing,
        });
        return error.MissingArtifact;
    }
    if (extra != 0) {
        report("Artifact set mismatch: {d} planned, {d} staged, {d} unplanned", .{
            planned.paths.items.len, staged_paths.len, extra,
        });
        return error.UnplannedArtifact;
    }
}

fn normalizePath(arena: Allocator, path: []const u8) ![]const u8 {
    const copy = try arena.dupe(u8, path);
    for (copy) |*byte| {
        if (byte.* == std.fs.path.sep) byte.* = '/';
    }
    return copy;
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

test "sealed sets sort, search and reject duplicates" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var set: Set = .init(arena);
    try set.add("classes/classes.zig");
    try set.add("constants.zig");
    try set.add("classes/core/object.zig");
    try set.seal();

    try std.testing.expectEqual(@as(usize, 3), set.count());
    try std.testing.expect(set.contains("constants.zig"));
    try std.testing.expect(set.contains("classes/core/object.zig"));
    try std.testing.expect(!set.contains("classes/core/node.zig"));

    var duplicate: Set = .init(arena);
    try duplicate.add("enums.zig");
    try duplicate.add("enums.zig");
    try std.testing.expectError(error.DuplicateArtifact, duplicate.seal());
}

test "verifyPaths reports missing and unplanned artifacts" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var planned: Set = .init(arena);
    try planned.add("a.zig");
    try planned.add("nested/b.zig");
    try planned.seal();

    var exact = [_][]const u8{ "nested/b.zig", "a.zig" };
    try verifyPaths(&planned, &exact);

    var extra = [_][]const u8{ "a.zig", "nested/b.zig", "nested/c.zig" };
    try std.testing.expectError(error.UnplannedArtifact, verifyPaths(&planned, &extra));

    var missing = [_][]const u8{"a.zig"};
    try std.testing.expectError(error.MissingArtifact, verifyPaths(&planned, &missing));
}

const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const Io = std.Io;
