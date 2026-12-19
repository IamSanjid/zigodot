pub fn generate(
    arena: Allocator,
    io: Io,
    planned: *const plan.Plan,
    options: Options,
) !void {
    const path = try std.fs.path.join(arena, &.{ options.output_dir, "singletons.zig" });
    const file = Io.Dir.cwd().createFile(io, path, .{}) catch |err| {
        std.log.err("Failed to create singletons file `{s}`: {}", .{ path, err });
        return err;
    };
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(path, "singletons file");
    const writer = stream.writer();

    try writer.writeAll(stream_mod.bindgen_generated_header);
    for (planned.singletons) |singleton| {
        try writeAlias(writer, singleton);
    }

    const sections = (try custom_code.read(arena, io, options.custom_root, "singletons.zig", options.custom_cache)) orelse custom_code.Sections{};
    try custom_code.writeRaw(writer, sections.imports);
    try writeImports(writer);
}

fn writeImports(writer: *Io.Writer) !void {
    try writer.writeByte('\n');
    try imports_mod.writeRelativeImport(writer, "lazy", "", .lazy);
    try imports_mod.writeRelativeImport(writer, "classes", "", .classes);
}

fn writeAlias(writer: *Io.Writer, singleton: plan.Singleton) !void {
    try writer.writeAll("pub const ");
    try names.writeRawIdent(writer, singleton.name);
    try writer.writeAll(" = lazy.Singleton(classes.");
    try writer.writeAll(singleton.class_path);
    try writer.writeAll(", \"");
    try names.writeEscaped(writer, singleton.name);
    try writer.writeAll("\");\n");
}

test "singleton aliases delegate to the lazy cache" {
    var core_alias_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer core_alias_aw.deinit();
    try writeAlias(
        &core_alias_aw.writer,
        .{ .name = "Engine", .class_path = "core.Engine" },
    );
    try std.testing.expectEqualStrings(
        "pub const Engine = lazy.Singleton(classes.core.Engine, \"Engine\");\n",
        core_alias_aw.writer.buffered(),
    );

    var root_alias_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer root_alias_aw.deinit();
    try writeAlias(
        &root_alias_aw.writer,
        .{ .name = "Performance", .class_path = "Performance" },
    );
    try std.testing.expectEqualStrings(
        "pub const Performance = lazy.Singleton(classes.Performance, \"Performance\");\n",
        root_alias_aw.writer.buffered(),
    );

    var imports_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer imports_aw.deinit();
    try writeImports(&imports_aw.writer);
    try std.testing.expectEqualStrings(
        "\nconst lazy = @import(\"lazy.zig\");\n" ++
            "const classes = @import(\"classes/classes.zig\");\n",
        imports_aw.writer.buffered(),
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
