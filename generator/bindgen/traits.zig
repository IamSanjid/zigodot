pub const Kind = enum {
    plain,
    managed,
    packed_array,
    heap,
};

fn classify(name: []const u8, has_destructor: bool, size: usize, inline_capacity: usize) Kind {
    if (size > inline_capacity) return .heap;
    if (has_destructor and std.mem.startsWith(u8, name, "Packed")) return .packed_array;
    if (has_destructor) return .managed;
    return .plain;
}

pub fn generate(
    arena: Allocator,
    io: Io,
    entries: []const plan.Builtin,
    builtins_dir: []const u8,
) !void {
    const inline_capacity = (variantSize(entries) orelse unreachable) - 8;

    const path = try std.fs.path.join(arena, &.{ builtins_dir, "traits.zig" });
    const file = Io.Dir.cwd().createFile(io, path, .{}) catch |err| {
        std.log.err("Failed to create builtin traits `{s}`: {}", .{ path, err });
        return err;
    };
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(path, "builtin traits");
    const writer = stream.writer();

    try writer.writeAll(stream_mod.bindgen_generated_header);
    try writer.writeAll("pub const Kind = enum { plain, managed, packed_array, heap };\n\n");
    try writer.writeAll("pub const Entry = struct { name: []const u8, kind: Kind };\n\n");
    try writer.writeAll("pub const entries = [_]Entry{\n");
    for (entries) |entry| {
        if (!entry.declared) continue;
        if (type_rules.isBuiltinPrimitiveName(entry.name)) continue;
        try writer.print("    .{{ .name = \"{s}\", .kind = .{s} }},\n", .{
            entry.name,
            @tagName(classify(entry.name, entry.has_destructor, entry.size.?, inline_capacity)),
        });
    }
    try writer.writeAll("};\n\n");
    try writer.writeAll(
        \\pub fn kindOf(comptime T: type) Kind {
        \\    if (@typeInfo(T) != .@"struct" and @typeInfo(T) != .@"opaque") return .plain;
        \\    if (!@hasDecl(T, "GodotClassName")) return .plain;
        \\    inline for (entries) |entry| {
        \\        if (std.mem.eql(u8, T.GodotClassName, entry.name)) return entry.kind;
        \\    }
        \\    return .plain;
        \\}
        \\
        \\pub fn isManagedBuiltin(comptime T: type) bool {
        \\    const kind = kindOf(T);
        \\    return kind == .managed or kind == .packed_array;
        \\}
        \\
        \\pub fn isPackedArray(comptime T: type) bool {
        \\    return kindOf(T) == .packed_array;
        \\}
        \\
        \\pub fn isHeapBuiltin(comptime T: type) bool {
        \\    return kindOf(T) == .heap;
        \\}
        \\
        \\const std = @import("std");
        \\
    );
}

fn variantSize(entries: []const plan.Builtin) ?usize {
    for (entries) |entry| {
        if (std.mem.eql(u8, entry.name, "Variant")) return entry.size;
    }
    return null;
}

test "classify builtins" {
    try std.testing.expectEqual(Kind.plain, classify("Vector2", false, 16, 16));
    try std.testing.expectEqual(Kind.managed, classify("String", true, 8, 16));
    try std.testing.expectEqual(Kind.packed_array, classify("PackedByteArray", true, 16, 16));
    try std.testing.expectEqual(Kind.heap, classify("Transform3D", false, 48, 16));
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const emit = @import("../emit.zig");
const stream_mod = emit.stream;
const model = @import("../model.zig");
const plan = model.plan;
const type_rules = model.types.rules;
