pub fn generate(
    arena: Allocator,
    io: Io,
    planned: *const plan.Plan,
    options: Options,
) !void {
    const path = try std.fs.path.join(arena, &.{ options.output_dir, "native.zig" });
    const file = Io.Dir.cwd().createFile(io, path, .{}) catch |err| {
        std.log.err("Failed to create native structures file `{s}`: {}", .{ path, err });
        return err;
    };
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(path, "native structures file");
    const writer = stream.writer();

    try writer.writeAll(stream_mod.bindgen_generated_header);
    for (planned.native_structures) |structure| {
        try writeStructure(writer, structure);
    }

    const sections = (try custom_code.read(arena, io, options.custom_root, "native.zig", options.custom_cache)) orelse custom_code.Sections{};
    try custom_code.writeRaw(writer, sections.imports);
    try imports_mod.writeRelativeImport(writer, "builtins", "", .builtins);
    try imports_mod.writeRelativeImport(writer, "classes", "", .classes);
}

fn writeStructure(writer: *Io.Writer, structure: plan.NativeStructure) !void {
    try writer.writeAll("pub const ");
    try names.writeRawIdent(writer, structure.name);
    try writer.writeAll(" = extern struct {\n");
    for (structure.members) |member| {
        try writer.writeAll("    ");
        try names.writeRawIdent(writer, member.name);
        try writer.writeAll(": ");
        if (member.array_len) |length| try writer.print("[{d}]", .{length});
        try writer.writeAll(member.zig);
        try writer.writeAll(",\n");
    }
    try writer.writeAll("};\n\n");
}

test "planned native structures render without schema access" {
    const members = [_]plan.NativeMember{
        .{ .name = "collider", .zig = "*classes.core.Object", .type = .{ .primitive = "*classes.core.Object" } },
        .{ .name = "position", .zig = "builtins.Vector2", .type = .{ .primitive = "builtins.Vector2" } },
        .{ .name = "data", .zig = "u8", .type = .{ .primitive = "u8" }, .array_len = 4 },
    };
    const structure: plan.NativeStructure = .{ .name = "Mixed", .members = &members };

    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeStructure(&aw.writer, structure);
    try std.testing.expectEqualStrings(
        "pub const Mixed = extern struct {\n" ++
            "    collider: *classes.core.Object,\n" ++
            "    position: builtins.Vector2,\n" ++
            "    data: [4]u8,\n" ++
            "};\n\n",
        aw.writer.buffered(),
    );
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const emit = @import("../emit.zig");
const imports_mod = emit.imports;
const stream_mod = emit.stream;
const model = @import("../model.zig");
const names = model.names;
const plan = model.plan;
const Options = @import("Options.zig");
const custom_code = @import("custom.zig");
