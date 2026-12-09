pub const buffer_size = 64 * 1024;

pub const Stream = struct {
    buffer: [buffer_size]u8 = undefined,
    file_writer: Io.File.Writer = undefined,

    pub fn init(self: *Stream, io: Io, file: Io.File) void {
        self.file_writer = file.writerStreaming(io, &self.buffer);
    }

    pub fn writer(self: *Stream) *Io.Writer {
        return &self.file_writer.interface;
    }

    pub fn flush(self: *Stream) !void {
        return self.file_writer.flush();
    }

    pub fn flushAndLog(self: *Stream, path: []const u8, label: []const u8) void {
        self.file_writer.flush() catch |err| {
            std.log.err("Failed to flush {s} `{s}`: {}", .{ label, path, err });
        };
    }
};

test "stream writer buffers writes and flushes them to the file" {
    const io = std.testing.io;
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const file = try tmp.dir.createFile(io, "streamed.zig", .{});
    var stream: Stream = .{};
    stream.init(io, file);
    try stream.writer().writeAll("pub const generated = true;\n");
    try stream.flush();
    file.close(io);

    const contents = try tmp.dir.readFileAlloc(io, "streamed.zig", arena_state.allocator(), .unlimited);
    try std.testing.expectEqualStrings("pub const generated = true;\n", contents);
}

const std = @import("std");
const Io = std.Io;
