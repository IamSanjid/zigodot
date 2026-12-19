pub fn generateGlobals(
    arena: Allocator,
    io: Io,
    globals: plan.Globals,
    options: Options,
) !void {
    try writeConstants(arena, io, globals.constants, options);
    try writeEnums(arena, io, globals.enums, options);
}

pub fn generateNative(
    arena: Allocator,
    io: Io,
    native_structures: []const plan.NativeStructure,
    options: Options,
) !void {
    const path = try std.fs.path.join(arena, &.{ options.output_dir, "native.zig" });
    const file = try createFile(io, path);
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(path, "codegen native file");
    const writer = stream.writer();

    try writer.writeAll(stream_mod.codegen_generated_header);
    for (native_structures) |structure| {
        try writer.writeAll("pub const ");
        try names.writeRawIdent(writer, structure.name);
        try writer.writeAll(" = bindings.native.");
        try names.writeRawIdent(writer, structure.name);
        try writer.writeAll(";\n");
    }
    try writer.writeByte('\n');
    try imports_mod.writeBindingsImport(writer, options.bindings_module);
}

pub fn generateSingletons(
    arena: Allocator,
    io: Io,
    singletons: []const plan.Singleton,
    options: Options,
) !void {
    const path = try std.fs.path.join(arena, &.{ options.output_dir, "singletons.zig" });
    const file = try createFile(io, path);
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(path, "codegen singletons file");
    const writer = stream.writer();

    try writer.writeAll(stream_mod.codegen_generated_header);
    for (singletons) |singleton| {
        try writeSingletonAccessor(writer, singleton);
    }

    try imports_mod.writeBindingsImport(writer, options.bindings_module);
    try imports_mod.writeRelativeImport(writer, "dispatcher", "", .dispatcher);
    try imports_mod.writeRelativeImport(writer, "classes", "", .classes);
}

fn writeSingletonAccessor(
    writer: *Io.Writer,
    singleton: plan.Singleton,
) !void {
    try writer.writeAll("pub const ");
    try names.writeRawIdent(writer, singleton.name);
    try writer.writeAll(" = struct {\n    pub inline fn get() *classes.");
    try writer.writeAll(singleton.class_path);
    try writer.writeAll(" {\n        return @ptrCast(bindings.singletons.");
    try names.writeRawIdent(writer, singleton.name);
    try writer.writeAll(".get(dispatcher.default()));\n    }\n};\n\n");
}

fn writeConstants(arena: Allocator, io: Io, constants: []const plan.GlobalConstant, options: Options) !void {
    const path = try std.fs.path.join(arena, &.{ options.output_dir, "constants.zig" });
    const file = try createFile(io, path);
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(path, "codegen constants file");
    const writer = stream.writer();

    try writer.writeAll(stream_mod.codegen_generated_header);
    for (constants) |constant| {
        try docs.write(writer, arena, constant.description, 0, "///");
        try writer.writeAll("pub const ");
        try names.writeConstant(writer, constant.name);
        try writer.print(" = {d};\n", .{constant.value});
    }
}

fn writeEnums(arena: Allocator, io: Io, enums: []const plan.GlobalEnum, options: Options) !void {
    const path = try std.fs.path.join(arena, &.{ options.output_dir, "enums.zig" });
    const file = try createFile(io, path);
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(path, "codegen enums file");
    const writer = stream.writer();

    try writer.writeAll(stream_mod.codegen_generated_header);
    for (enums) |global_enum| {
        try writer.writeAll("pub const ");
        try names.writeTypeName(writer, global_enum.name);
        try writer.writeAll(" = bindings.enums.");
        try names.writeTypeName(writer, global_enum.name);
        try writer.writeAll(";\n");
    }
    try writer.writeByte('\n');
    try imports_mod.writeBindingsImport(writer, options.bindings_module);
}

fn createFile(io: Io, path: []const u8) !Io.File {
    return Io.Dir.cwd().createFile(io, path, .{}) catch |err| {
        std.log.err("Failed to create codegen file `{s}`: {}", .{ path, err });
        return err;
    };
}

test "codegen artifact renderers compile" {
    _ = &generateGlobals;
    _ = &generateNative;
    _ = &generateSingletons;
}

test "singleton accessors delegate to the bindings lazy cache" {
    var core_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer core_aw.deinit();
    try writeSingletonAccessor(
        &core_aw.writer,
        .{ .name = "Engine", .class_path = "core.Engine" },
    );
    try std.testing.expectEqualStrings(
        "pub const Engine = struct {\n" ++
            "    pub inline fn get() *classes.core.Engine {\n" ++
            "        return @ptrCast(bindings.singletons.Engine.get(dispatcher.default()));\n" ++
            "    }\n" ++
            "};\n\n",
        core_aw.writer.buffered(),
    );
    try std.testing.expect(std.mem.indexOf(u8, core_aw.writer.buffered(), "instance") == null);

    var root_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer root_aw.deinit();
    try writeSingletonAccessor(
        &root_aw.writer,
        .{ .name = "Performance", .class_path = "Performance" },
    );
    try std.testing.expectEqualStrings(
        "pub const Performance = struct {\n" ++
            "    pub inline fn get() *classes.Performance {\n" ++
            "        return @ptrCast(bindings.singletons.Performance.get(dispatcher.default()));\n" ++
            "    }\n" ++
            "};\n\n",
        root_aw.writer.buffered(),
    );
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const docs = @import("../emit/docs.zig");
const imports_mod = @import("../emit/imports.zig");
const stream_mod = @import("../emit/stream.zig");
const Api = @import("../model/Api.zig");
const names = @import("../model/names.zig");
const Options = @import("Options.zig");
const plan = @import("../model/plan.zig");
