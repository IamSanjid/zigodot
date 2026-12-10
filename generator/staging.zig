fn reportErr(comptime fmt: []const u8, args: anytype) void {
    if (builtin.is_test) {
        std.debug.print(fmt ++ "\n", args);
        return;
    }
    std.log.err(fmt, args);
}

fn reportWarn(comptime fmt: []const u8, args: anytype) void {
    if (builtin.is_test) {
        std.debug.print(fmt ++ "\n", args);
        return;
    }
    std.log.warn(fmt, args);
}

pub const Staging = struct {
    arena: Allocator,
    io: Io,

    output_dir: []const u8,

    root: []const u8,

    committed: bool = false,

    preserve: bool = false,

    lock_file: ?Io.File = null,

    fail_commit_unit: ?usize = null,

    pub fn begin(
        arena: Allocator,
        io: Io,
        state_root: []const u8,
        output_dir: []const u8,
    ) !Staging {
        const parent = std.fs.path.dirname(output_dir) orelse ".";
        const lock_file = try acquireLock(arena, io, state_root, output_dir);
        errdefer if (lock_file) |file| file.close(io);
        var random_bytes: [8]u8 = undefined;
        io.random(&random_bytes);
        const name = try std.fmt.allocPrint(arena, ".generator-staging-{x}", .{
            std.mem.readInt(u64, &random_bytes, .little),
        });
        const root = try std.fs.path.join(arena, &.{ parent, name });
        Io.Dir.cwd().createDirPath(io, root) catch |err| {
            std.log.err("Failed to create staging directory `{s}`: {}", .{ root, err });
            return err;
        };
        return .{
            .arena = arena,
            .io = io,
            .output_dir = output_dir,
            .root = root,
            .lock_file = lock_file,
        };
    }

    pub fn deinit(self: *Staging) void {
        if (self.lock_file) |file| {
            file.close(self.io);
            self.lock_file = null;
        }
        if (self.preserve) {
            reportErr("Preserving staging directory `{s}` because commit failed", .{self.root});
            return;
        }
        Io.Dir.cwd().deleteTree(self.io, self.root) catch |err| {
            reportWarn("Failed to remove staging directory `{s}`: {}", .{ self.root, err });
        };
    }

    const Kind = enum { subtree, file };

    const Unit = struct {
        kind: Kind,

        path: []const u8,
        staged_path: []const u8,
        final_path: []const u8,

        previous_path: []const u8 = "",
        moved_aside: bool = false,
        committed: bool = false,
    };

    pub fn commit(
        self: *Staging,
        subtrees: []const []const u8,
        files: []const []const u8,
    ) !void {
        const cwd = Io.Dir.cwd();
        const units = try self.planUnits(subtrees, files);

        for (units) |unit| {
            cwd.access(self.io, unit.staged_path, .{}) catch |err| switch (err) {
                error.FileNotFound => {
                    reportErr("Staged unit `{s}` is missing; nothing committed", .{unit.path});
                    self.preserve = true;
                    return error.MissingArtifact;
                },
                else => return err,
            };
        }
        try self.writeJournal(cwd, "prepare", units);

        self.moveAside(cwd, units) catch |err| {
            reportErr("Commit failed while moving the previous output aside: {}", .{err});
            self.rollback(cwd, units);
            return err;
        };
        self.writeJournal(cwd, "moved", units) catch |err| {
            reportErr("Commit failed while journaling the moved phase: {}", .{err});
            self.rollback(cwd, units);
            return err;
        };

        self.publish(cwd, units) catch |err| {
            reportErr("Commit failed while publishing the staged output: {}", .{err});
            self.rollback(cwd, units);
            return err;
        };

        self.writeJournal(cwd, "committed", units) catch |err| {
            reportWarn("Failed to journal the committed phase: {}", .{err});
        };
        self.committed = true;
    }

    fn planUnits(
        self: *Staging,
        subtrees: []const []const u8,
        files: []const []const u8,
    ) ![]Unit {
        const units = try self.arena.alloc(Unit, subtrees.len + files.len);
        var index: usize = 0;
        for (subtrees) |subtree| {
            units[index] = try self.initUnit(.subtree, subtree);
            index += 1;
        }
        for (files) |file| {
            units[index] = try self.initUnit(.file, file);
            index += 1;
        }
        return units;
    }

    fn initUnit(self: *Staging, kind: Kind, path: []const u8) !Unit {
        return .{
            .kind = kind,
            .path = path,
            .staged_path = try std.fs.path.join(self.arena, &.{ self.root, path }),
            .final_path = try std.fs.path.join(self.arena, &.{ self.output_dir, path }),
        };
    }

    fn moveAside(self: *Staging, cwd: Io.Dir, units: []Unit) !void {
        for (units) |*unit| {
            if (std.fs.path.dirname(unit.final_path)) |final_parent| {
                try cwd.createDirPath(self.io, final_parent);
            }
            if (!pathExists(cwd, self.io, unit.final_path)) continue;
            const previous = try self.previousPath(cwd, unit.path);
            cwd.rename(unit.final_path, cwd, previous, self.io) catch |err| {
                reportErr("Failed to move aside previous unit `{s}`: {}", .{ unit.final_path, err });
                return err;
            };
            unit.previous_path = previous;
            unit.moved_aside = true;
        }
    }

    fn publish(self: *Staging, cwd: Io.Dir, units: []Unit) !void {
        for (units, 0..) |*unit, index| {
            if (self.fail_commit_unit) |failed_index| {
                if (index == failed_index) return error.TestInjectedCommitFailure;
            }
            cwd.rename(unit.staged_path, cwd, unit.final_path, self.io) catch |err| {
                reportErr("Failed to rename staged unit `{s}` into place: {}", .{ unit.path, err });
                return err;
            };
            unit.committed = true;
        }
    }

    fn rollback(self: *Staging, cwd: Io.Dir, units: []Unit) void {
        var complete = true;
        var index = units.len;
        while (index > 0) {
            index -= 1;
            const unit = &units[index];
            if (unit.committed) {
                cwd.rename(unit.final_path, cwd, unit.staged_path, self.io) catch |err| {
                    reportWarn("Failed to move the new `{s}` back into staging: {}", .{ unit.path, err });
                    self.removePath(cwd, unit) catch |remove_err| {
                        reportErr("Failed to remove `{s}` during rollback: {}", .{ unit.final_path, remove_err });
                        complete = false;
                        continue;
                    };
                };
                unit.committed = false;
            }
            if (!unit.moved_aside) continue;
            cwd.rename(unit.previous_path, cwd, unit.final_path, self.io) catch |err| {
                reportErr("Failed to restore previous `{s}`: {}; recover it from `{s}`", .{
                    unit.final_path, err, unit.previous_path,
                });
                complete = false;
                continue;
            };
            unit.moved_aside = false;
        }
        self.preserve = true;
        const phase: []const u8 = if (complete) "rolled-back" else "rollback-incomplete";
        self.writeJournal(cwd, phase, units) catch |err| {
            reportWarn("Failed to journal the rollback phase: {}", .{err});
        };
    }

    fn removePath(self: *Staging, cwd: Io.Dir, unit: *const Unit) !void {
        switch (unit.kind) {
            .subtree => try cwd.deleteTree(self.io, unit.final_path),
            .file => try cwd.deleteFile(self.io, unit.final_path),
        }
    }

    fn writeJournal(self: *Staging, cwd: Io.Dir, phase: []const u8, units: []const Unit) !void {
        var contents: std.ArrayList(u8) = .empty;
        try contents.appendSlice(self.arena, "generator commit journal\nphase=");
        try contents.appendSlice(self.arena, phase);
        try contents.append(self.arena, '\n');
        for (units) |unit| {
            try contents.appendSlice(self.arena, try std.fmt.allocPrint(
                self.arena,
                "unit={s} {s}\n",
                .{ @tagName(unit.kind), unit.path },
            ));
        }
        const path = try std.fs.path.join(self.arena, &.{ self.root, "journal" });
        const file = try cwd.createFile(self.io, path, .{});
        defer file.close(self.io);
        try file.writeStreamingAll(self.io, contents.items);
    }

    fn previousPath(self: *Staging, cwd: Io.Dir, path: []const u8) ![]const u8 {
        const flat = try self.arena.dupe(u8, path);
        for (flat) |*byte| {
            if (byte.* == '/') byte.* = '-';
        }
        const previous_dir = try std.fs.path.join(self.arena, &.{ self.root, "previous" });
        try cwd.createDirPath(self.io, previous_dir);
        return std.fs.path.join(self.arena, &.{ previous_dir, flat });
    }
};

fn acquireLock(
    arena: Allocator,
    io: Io,
    state_root: []const u8,
    output_dir: []const u8,
) !?Io.File {
    const lock_path = try cache.lockPath(arena, io, state_root, output_dir);
    const lock_dir = std.fs.path.dirname(lock_path) orelse cache.locks_dir;
    Io.Dir.cwd().createDirPath(io, lock_dir) catch |err| {
        reportWarn("Failed to create generator lock directory `{s}`: {}", .{ lock_dir, err });
        return null;
    };
    return Io.Dir.cwd().createFile(io, lock_path, .{
        .read = true,
        .truncate = false,
        .lock = .exclusive,
        .lock_nonblocking = true,
    }) catch |err| switch (err) {
        error.WouldBlock => {
            reportErr("Another generation run is writing `{s}` (lock `{s}` is held)", .{
                output_dir, lock_path,
            });
            return error.OutputBusy;
        },
        error.FileLocksUnsupported => {
            reportWarn("File locks are unsupported on this host; `{s}` is unguarded", .{output_dir});
            return null;
        },
        else => {
            reportWarn("Failed to lock `{s}`: {}; generation is unguarded", .{ output_dir, err });
            return null;
        },
    };
}

fn pathExists(cwd: Io.Dir, io: Io, path: []const u8) bool {
    cwd.access(io, path, .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return false,
    };
    return true;
}

test "lock path is under the explicit state root, keyed by the resolved output root" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    const state_root = try cache.resolveRoot(arena, io, ".zig-cache");
    const lock_path = try cache.lockPath(arena, io, state_root, "out");
    const lock_dir = std.fs.path.dirname(lock_path).?;

    try std.testing.expect(std.mem.endsWith(u8, lock_path, ".lock"));

    try std.testing.expect(std.mem.startsWith(
        u8,
        lock_dir,
        try std.fs.path.join(arena, &.{ state_root, "generator" }),
    ));
    try std.testing.expect(std.mem.endsWith(u8, lock_dir, "locks"));
    try std.testing.expect(!std.mem.startsWith(u8, lock_path, try cache.resolveOutputRoot(arena, io, "out")));

    try std.testing.expectEqualStrings(lock_path, try cache.lockPath(arena, io, state_root, "./out"));
    const resolved_root = try cache.resolveOutputRoot(arena, io, "out");
    try std.testing.expectEqualStrings(lock_path, try cache.lockPath(arena, io, state_root, resolved_root));
    try std.testing.expect(!std.mem.eql(u8, lock_path, try cache.lockPath(arena, io, state_root, "other")));

    const other_root = try cache.resolveRoot(arena, io, ".zig-cache-alt");
    try std.testing.expect(!std.mem.eql(u8, lock_path, try cache.lockPath(arena, io, other_root, "out")));
}

const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const cache = @import("cache.zig");
