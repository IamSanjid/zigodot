pub const max_phases = 24;

pub const Record = struct {
    name: []const u8,
    ns: u64,
};

pub const Bench = struct {
    io: std.Io,

    start: std.Io.Clock.Timestamp,

    phase_start: std.Io.Clock.Timestamp,

    phase: ?[]const u8 = null,
    records: [max_phases]Record = undefined,
    count: usize = 0,
    total_ns: u64 = 0,

    pub fn init(io: std.Io, first_phase: []const u8) Bench {
        const now = std.Io.Clock.Timestamp.now(io, .awake);
        return .{
            .io = io,
            .start = now,
            .phase_start = now,
            .phase = first_phase,
        };
    }

    pub fn mark(self: *Bench, next: []const u8) void {
        const now = std.Io.Clock.Timestamp.now(self.io, .awake);
        if (self.phase) |name| self.record(name, now.raw.nanoseconds - self.phase_start.raw.nanoseconds);
        self.phase = next;
        self.phase_start = now;
    }

    pub fn close(self: *Bench) void {
        const now = std.Io.Clock.Timestamp.now(self.io, .awake);
        if (self.phase) |name| self.record(name, now.raw.nanoseconds - self.phase_start.raw.nanoseconds);
        self.phase = null;
        self.total_ns = @intCast(now.raw.nanoseconds - self.start.raw.nanoseconds);
    }

    pub fn finish(self: *Bench, arena_high_water: usize) void {
        self.close();
        printTable(self, arena_high_water);
    }

    fn record(self: *Bench, name: []const u8, ns: i96) void {
        if (self.count == self.records.len) return;
        self.records[self.count] = .{
            .name = name,
            .ns = @intCast(@max(ns, 0)),
        };
        self.count += 1;
    }
};

pub fn writeTable(bench: *const Bench, arena_high_water: usize, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try writer.writeAll("\nbenchmark: per-phase wall time (monotonic clock)\n");
    try writer.print("{s:<26} {s:>12}\n", .{ "phase", "wall_ms" });
    for (bench.records[0..bench.count]) |entry| {
        try writer.print("{s:<26} {d:>12.3}\n", .{ entry.name, nsToMs(entry.ns) });
    }
    try writer.print("{s:<26} {d:>12.3}\n", .{ "total", nsToMs(bench.total_ns) });
    try writer.print("\narena high-water (queryCapacity): {d} bytes ({d:.1} MiB)\n", .{
        arena_high_water,
        @as(f64, @floatFromInt(arena_high_water)) / (1024.0 * 1024.0),
    });
}

fn nsToMs(ns: u64) f64 {
    return @as(f64, @floatFromInt(ns)) / std.time.ns_per_ms;
}

fn printTable(bench: *const Bench, arena_high_water: usize) void {
    var buffer: [4096]u8 = undefined;
    const stderr = std.debug.lockStderr(&buffer);
    defer std.debug.unlockStderr();
    writeTable(bench, arena_high_water, &stderr.file_writer.interface) catch {};
}

pub fn flagPresent(args: []const [:0]const u8) bool {
    for (args) |arg| {
        if (std.mem.eql(u8, arg, "--benchmark")) return true;
        const eq = std.mem.indexOfScalar(u8, arg, '=') orelse continue;
        if (!std.mem.eql(u8, arg[0..eq], "--benchmark")) continue;
        return !std.mem.eql(u8, arg[eq + 1 ..], "false");
    }
    return false;
}

var active: ?*Bench = null;

pub fn setActive(bench: ?*Bench) void {
    active = bench;
}

pub inline fn mark(name: []const u8) void {
    if (active) |bench| bench.mark(name);
}

test "flag parsing is opt-in and accepts the documented spellings" {
    try std.testing.expect(!flagPresent(&.{"bindgen"}));
    try std.testing.expect(flagPresent(&.{ "codegen", "--benchmark" }));
    try std.testing.expect(flagPresent(&.{ "codegen", "--benchmark=true" }));
    try std.testing.expect(!flagPresent(&.{ "codegen", "--benchmark=false" }));
    try std.testing.expect(!flagPresent(&.{ "codegen", "--benchmarks=true" }));
}

test "phase table is stable and records marked phases" {
    var bench = Bench.init(std.testing.io, "startup");
    bench.mark("input load");
    bench.mark("catalog/Api");
    bench.close();

    var allocating: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer allocating.deinit();
    try writeTable(&bench, 4096, &allocating.writer);

    const table = allocating.writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, table, "input load") != null);
    try std.testing.expect(std.mem.indexOf(u8, table, "catalog/Api") != null);
    try std.testing.expect(std.mem.indexOf(u8, table, "arena high-water") != null);
    try std.testing.expect(std.mem.indexOf(u8, table, "4096 bytes") != null);
}

const std = @import("std");
