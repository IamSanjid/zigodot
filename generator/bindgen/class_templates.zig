pub fn writeConstruct(
    writer: *Io.Writer,
    class_name: []const u8,
    is_refcounted: bool,
    strip_deprecation: bool,
) !void {
    if (!strip_deprecation) try writeLegacyConstruct(writer, class_name, is_refcounted);
    try writeNonPostInitializingConstruct(writer, class_name);
}

fn writeLegacyConstruct(writer: *Io.Writer, class_name: []const u8, is_refcounted: bool) !void {
    try writer.writeAll("    /// Legacy constructor.\n");
    try writer.writeAll("    ///\n");
    try writer.writeAll("    /// Uses `classdb_construct_object`, which sends `NOTIFICATION_POSTINITIALIZE`\n");
    try writer.writeAll("    /// internally. For RefCounted, this additionally calls `init_ref`; that is\n");
    try writer.writeAll("    /// not needed for objects created through `construct`.\n");
    try writer.writeAll("    pub fn constructLegacy(dispatcher: anytype) ?*");
    try names.writeRawIdent(writer, class_name);
    try writer.writeAll(" {\n");
    try writer.writeAll("        var class_name = StringName.fromComptimeLatin1(dispatcher, \"");
    try names.writeEscaped(writer, class_name);
    try writer.writeAll("\");\n");
    try writer.writeAll("        const self: ?*");
    try names.writeRawIdent(writer, class_name);
    try writer.writeAll(" = @ptrCast(dispatcher.dispatch(.classdb_construct_object, .{@ptrCast(&class_name)}));\n");
    if (is_refcounted) {
        try writer.writeAll("        if (self) |instance| {\n");
        try writer.writeAll("            _ = instance.initRef(dispatcher);\n");
        try writer.writeAll("        }\n");
    }
    try writer.writeAll("        return self;\n    }\n\n");
}

fn writeNonPostInitializingConstruct(writer: *Io.Writer, class_name: []const u8) !void {
    try writer.writeAll("    /// Primary constructor.\n");
    try writer.writeAll("    ///\n");
    try writer.writeAll("    /// Does **not** send `NOTIFICATION_POSTINITIALIZE`; send it explicitly if the\n");
    try writer.writeAll("    /// object must be fully initialized. `init_ref` is not needed: for RefCounted\n");
    try writer.writeAll("    /// `classdb_construct_object3` returns with refcount 1.\n");
    try writer.writeAll("    /// The caller owns that reference for RefCounted classes.\n");
    try writer.writeAll("    pub fn construct(dispatcher: anytype) ?*");
    try names.writeRawIdent(writer, class_name);
    try writer.writeAll(" {\n");
    try writer.writeAll("        var class_name = StringName.fromComptimeLatin1(dispatcher, \"");
    try names.writeEscaped(writer, class_name);
    try writer.writeAll("\");\n");
    try writer.writeAll("        return @ptrCast(dispatcher.dispatch(.classdb_construct_object3, .{@ptrCast(&class_name)}));\n");
    try writer.writeAll("    }\n\n");
}

test "construct and constructLegacy output" {
    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();

    try writeConstruct(&aw.writer, "Example", true, false);
    const output = aw.writer.buffered();

    try std.testing.expect(std.mem.indexOf(u8, output, "pub fn constructLegacy(dispatcher: anytype) ?*Example {") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, ".classdb_construct_object, ") != null);
    try std.testing.expect(std.mem.indexOf(u8, output, "_ = instance.initRef(dispatcher);") != null);

    const extension_start = std.mem.indexOf(u8, output, "pub fn construct(dispatcher: anytype) ?*Example {") orelse
        return error.MissingConstruct;
    try std.testing.expect(std.mem.indexOf(u8, output, ".classdb_construct_object3, ") != null);
    const extension = output[extension_start..];
    try std.testing.expect(std.mem.indexOf(u8, extension, "POSTINITIALIZE") == null);
    try std.testing.expect(std.mem.indexOf(u8, extension, "initRef") == null);
    try std.testing.expect(std.mem.indexOf(u8, extension, "classdb_construct_object, ") == null);

    var stripped: Io.Writer.Allocating = .init(std.testing.allocator);
    defer stripped.deinit();
    try writeConstruct(&stripped.writer, "Example", true, true);
    try std.testing.expect(std.mem.indexOf(u8, stripped.writer.buffered(), "constructLegacy") == null);
}

const std = @import("std");
const Io = std.Io;

const model = @import("../model.zig");
const names = model.names;
