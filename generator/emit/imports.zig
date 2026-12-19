pub const Target = enum {
    dispatcher,
    reflect,
    builtins,
    classes,
    constants,
    enums,
    native,
    interface,
    lazy,
    signal,
    construct,
    ownership,
    variant_args,

    pub fn path(self: Target) []const u8 {
        return switch (self) {
            .dispatcher => "dispatcher.zig",
            .reflect => "reflect/reflect.zig",
            .builtins => "builtins/builtins.zig",
            .classes => class_path.classesAggregatorFile,
            .constants => "constants.zig",
            .enums => "enums.zig",
            .native => "native.zig",
            .interface => "interface.zig",
            .lazy => "lazy.zig",
            .signal => "signal.zig",
            .construct => "construct.zig",
            .ownership => "ownership.zig",
            .variant_args => "variant_args.zig",
        };
    }
};

pub fn writeBindingsImport(writer: *Io.Writer, module_name: []const u8) !void {
    try writeModuleImport(writer, "bindings", module_name);
}

pub fn writeStdImport(writer: *Io.Writer) !void {
    try writeModuleImport(writer, "std", "std");
}

pub fn writeRootImport(
    writer: *Io.Writer,
    alias: []const u8,
    root_prefix: []const u8,
    target: Target,
) !void {
    try writer.print("const {s} = @import(\"{s}{s}\");\n", .{ alias, root_prefix, target.path() });
}

pub fn writeRelativeImport(
    writer: *Io.Writer,
    alias: []const u8,
    from_dir: []const u8,
    target: Target,
) !void {
    const target_path = target.path();
    const common = commonComponentCount(from_dir, target_path);
    const ups = componentCount(from_dir) - common;
    try writer.print("const {s} = @import(\"", .{alias});
    for (0..ups) |_| try writer.writeAll("../");
    var skipped: usize = 0;
    var wrote = false;
    var components = PathComponents{ .rest = target_path };
    while (components.next()) |component| {
        if (skipped < common) {
            skipped += 1;
            continue;
        }
        if (wrote) try writer.writeByte('/');
        try writer.writeAll(component);
        wrote = true;
    }
    std.debug.assert(wrote);
    try writer.writeAll("\");\n");
}

pub fn writeTypeImport(
    writer: *Io.Writer,
    alias: []const u8,
    path: []const u8,
    type_name: []const u8,
) !void {
    try writer.print("const {s} = @import(\"{s}\").{s};\n", .{ alias, path, type_name });
}

pub fn writeSiblingTypeImport(
    writer: *Io.Writer,
    type_name: []const u8,
    file_stem: []const u8,
) !void {
    try writer.print("const {s} = @import(\"{s}.zig\").{s};\n", .{ type_name, file_stem, type_name });
}

pub fn writeClassImportsTail(writer: *Io.Writer, planned: *const Class) !void {
    if (!std.mem.eql(u8, planned.zig_class_name, planned.name)) {
        try writer.print("const {s} = {s};\n", .{ planned.zig_class_name, planned.name });
    }

    for (planned.imports.entries) |entry| {
        if (std.mem.eql(u8, entry.name, planned.name)) continue;
        try writeTypeImport(writer, entry.zig_name, entry.path, entry.name);
    }
}

fn writeModuleImport(writer: *Io.Writer, alias: []const u8, module_name: []const u8) !void {
    try writer.print("const {s} = @import(\"{s}\");\n", .{ alias, module_name });
}

const PathComponents = struct {
    rest: []const u8,

    fn next(self: *PathComponents) ?[]const u8 {
        while (self.rest.len != 0 and self.rest[0] == '/') self.rest = self.rest[1..];
        if (self.rest.len == 0) return null;
        const end = std.mem.indexOfScalar(u8, self.rest, '/') orelse self.rest.len;
        const component = self.rest[0..end];
        self.rest = self.rest[end..];
        return component;
    }
};

fn commonComponentCount(from_dir: []const u8, target_path: []const u8) usize {
    var from = PathComponents{ .rest = from_dir };
    var to = PathComponents{ .rest = target_path };
    var common: usize = 0;
    while (from.next()) |left| {
        const right = to.next() orelse break;
        if (!std.mem.eql(u8, left, right)) break;
        common += 1;
    }
    return common;
}

fn componentCount(path: []const u8) usize {
    var components = PathComponents{ .rest = path };
    var count: usize = 0;
    while (components.next() != null) count += 1;
    return count;
}

test "relative imports resolve from the emitter directory" {
    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();

    try writeRelativeImport(&aw.writer, "builtins", "builtins/generated", .builtins);
    try writeRelativeImport(&aw.writer, "classes", "utility", .classes);
    try writeRootImport(&aw.writer, "enums", "../../", .enums);
    try writeTypeImport(&aw.writer, "Node", "core/node.zig", "Node");
    try writeSiblingTypeImport(&aw.writer, "Vector3", "vector3");
    try std.testing.expectEqualStrings(
        "const builtins = @import(\"../builtins.zig\");\n" ++
            "const classes = @import(\"../classes/classes.zig\");\n" ++
            "const enums = @import(\"../../enums.zig\");\n" ++
            "const Node = @import(\"core/node.zig\").Node;\n" ++
            "const Vector3 = @import(\"vector3.zig\").Vector3;\n",
        aw.writer.buffered(),
    );
}

const std = @import("std");
const Io = std.Io;

const model = @import("../model.zig");
const class_path = model.class_path;
const plan = model.plan;
const Class = plan.Class;
