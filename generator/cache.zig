pub const default_root = ".zig-cache";

pub const state_dir = "generator";

pub const locks_dir = "generator/locks";

pub const manifests_dir = "generator/manifests";

pub fn resolveRoot(arena: Allocator, io: Io, root: []const u8) ![]const u8 {
    return absolutePath(arena, io, root);
}

pub fn lockPath(
    arena: Allocator,
    io: Io,
    state_root: []const u8,
    output_dir: []const u8,
) ![]const u8 {
    const dir = try std.fs.path.join(arena, &.{ state_root, locks_dir });
    const name = try std.fmt.allocPrint(arena, "{x}.lock", .{
        try outputRootHash(arena, io, output_dir),
    });
    return std.fs.path.join(arena, &.{ dir, name });
}

pub fn manifestPath(
    arena: Allocator,
    io: Io,
    state_root: []const u8,
    output_dir: []const u8,
) ![]const u8 {
    const dir = try std.fs.path.join(arena, &.{ state_root, manifests_dir });
    const name = try std.fmt.allocPrint(arena, "{x}.manifest", .{
        try outputRootHash(arena, io, output_dir),
    });
    return std.fs.path.join(arena, &.{ dir, name });
}

pub fn resolveOutputRoot(arena: Allocator, io: Io, output_dir: []const u8) ![]const u8 {
    return absolutePath(arena, io, output_dir);
}

pub fn outputRootHash(arena: Allocator, io: Io, output_dir: []const u8) !u64 {
    return std.hash.Wyhash.hash(0, try resolveOutputRoot(arena, io, output_dir));
}

fn absolutePath(arena: Allocator, io: Io, path: []const u8) ![]const u8 {
    if (std.fs.path.isAbsolute(path)) return std.fs.path.resolve(arena, &.{path});
    const cwd = try std.process.currentPathAlloc(io, arena);
    return std.fs.path.resolve(arena, &.{ cwd, path });
}

test "state root resolves once into an absolute path" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    const resolved_default = try resolveRoot(arena, io, default_root);
    try std.testing.expect(std.fs.path.isAbsolute(resolved_default));
    try std.testing.expect(std.mem.endsWith(u8, resolved_default, default_root));

    const spelled = try resolveRoot(arena, io, ".zig-cache/../.zig-cache");
    try std.testing.expectEqualStrings(resolved_default, spelled);
}

test "lock and manifest share the state-root layout and one output-root identity" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    const state_root = try resolveRoot(arena, io, ".zig-cache");
    const lock_path = try lockPath(arena, io, state_root, "out");
    const manifest_path = try manifestPath(arena, io, state_root, "out");

    try std.testing.expect(std.mem.startsWith(
        u8,
        lock_path,
        try std.fs.path.join(arena, &.{ state_root, locks_dir }),
    ));
    try std.testing.expect(std.mem.endsWith(u8, lock_path, ".lock"));
    try std.testing.expect(std.mem.startsWith(
        u8,
        manifest_path,
        try std.fs.path.join(arena, &.{ state_root, manifests_dir }),
    ));
    try std.testing.expect(std.mem.endsWith(u8, manifest_path, ".manifest"));

    try std.testing.expectEqualStrings(lock_path, try lockPath(arena, io, state_root, "out/."));
    try std.testing.expectEqualStrings(manifest_path, try manifestPath(arena, io, state_root, "out/."));

    try std.testing.expect(!std.mem.eql(u8, lock_path, try lockPath(arena, io, state_root, "other")));
    try std.testing.expect(!std.mem.eql(u8, manifest_path, try manifestPath(arena, io, state_root, "other")));
    const other_root = try resolveRoot(arena, io, ".zig-cache-alt");
    try std.testing.expect(!std.mem.eql(u8, lock_path, try lockPath(arena, io, other_root, "out")));
    try std.testing.expect(!std.mem.eql(u8, manifest_path, try manifestPath(arena, io, other_root, "out")));
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
