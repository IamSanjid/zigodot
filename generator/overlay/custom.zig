const max_sections = 64;

pub const Placement = enum { file, artifact, extend, replace };

pub const Section = struct {
    placement: Placement,

    name: []const u8 = "",

    propagate: bool = false,

    declared_names: []const []const u8 = &.{},
    code: []const u8,
};

pub const ExtensionSection = struct {
    target: []const u8,
    propagate: bool = false,

    declared_names: []const []const u8 = &.{},
    code: []const u8,
};

pub const Sections = struct {
    imports: []const u8 = "",
    methods: []const Section = &.{},
    replacements: []const Section = &.{},
    extensions: []const ExtensionSection = &.{},

    pub fn extensionCode(self: Sections, target: []const u8) []const u8 {
        for (self.extensions) |section| {
            if (std.mem.eql(u8, section.target, target)) return section.code;
        }
        return "";
    }

    pub fn replacementIndex(self: Sections, name: []const u8) ?usize {
        for (self.replacements, 0..) |section, index| {
            if (std.mem.eql(u8, section.name, name)) return index;
        }
        return null;
    }
};

pub const DirectiveKind = enum { section, section_end, templates_for, text };

pub const Directive = struct {
    kind: DirectiveKind,
    line: []const u8,
};

pub fn scan(arena: Allocator, raw: []const u8) ![]const Directive {
    var directives: std.ArrayList(Directive) = .empty;
    var lines = std.mem.splitScalar(u8, raw, '\n');
    while (lines.next()) |line| {
        try directives.append(arena, .{ .kind = classify(line), .line = line });
    }
    return directives.items;
}

fn classify(line: []const u8) DirectiveKind {
    const trimmed = std.mem.trim(u8, line, " \r");
    if (std.mem.startsWith(u8, trimmed, "// @section_end")) return .section_end;
    if (std.mem.startsWith(u8, trimmed, "// @section ")) return .section;
    if (std.mem.startsWith(u8, trimmed, "// @templates_for")) return .templates_for;
    return .text;
}

pub fn read(
    arena: Allocator,
    io: Io,
    root: []const u8,
    relative_path: []const u8,
) !?Sections {
    return readFile(arena, io, root, relative_path);
}

fn readFile(
    arena: Allocator,
    io: Io,
    root: []const u8,
    relative_path: []const u8,
) !?Sections {
    const path = try std.fs.path.join(arena, &.{ root, relative_path });
    const raw_input = Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    const raw = if (std.mem.startsWith(u8, raw_input, "\xEF\xBB\xBF")) raw_input[3..] else raw_input;
    return try parse(arena, raw);
}

/// Run-scoped memo over custom file reads. The custom tree is static for a
/// run, so each path is read and parsed at most once; a missing file is cached
/// too, since most class paths have no custom overlay.
pub const Reader = struct {
    arena: Allocator,
    io: Io,
    files: std.StringHashMapUnmanaged(?Sections) = .empty,

    pub fn init(arena: Allocator, io: Io) Reader {
        return .{ .arena = arena, .io = io };
    }

    pub fn read(self: *Reader, root: []const u8, relative_path: []const u8) !?Sections {
        const key = try std.fs.path.join(self.arena, &.{ root, relative_path });
        const entry = try self.files.getOrPut(self.arena, key);
        if (!entry.found_existing) {
            entry.value_ptr.* = try readFile(self.arena, self.io, root, relative_path);
        }
        return entry.value_ptr.*;
    }
};

pub fn readWithCache(
    arena: Allocator,
    io: Io,
    root: []const u8,
    relative_path: []const u8,
    cache: ?*Reader,
) !?Sections {
    if (cache) |reader| return reader.read(root, relative_path);
    return read(arena, io, root, relative_path);
}

pub fn parse(arena: Allocator, raw: []const u8) !Sections {
    return fromSections(arena, try parseSections(arena, try scan(arena, raw)));
}

pub fn parseSections(arena: Allocator, directives: []const Directive) ![]const Section {
    var sections: std.ArrayList(Section) = .empty;
    var active: ?Header = null;
    var active_writer: Io.Writer.Allocating = .init(arena);
    var active_declared: std.ArrayList([]const u8) = .empty;

    for (directives) |directive| {
        const trimmed = std.mem.trim(u8, directive.line, " \r");
        switch (directive.kind) {
            .section_end => {
                const current = active orelse return error.UnexpectedSectionEnd;
                const end = try parseHeader(std.mem.trim(u8, trimmed["// @section_end".len..], " "));
                if (end.placement != current.placement or !std.mem.eql(u8, end.name, current.name)) {
                    return error.MismatchedSectionEnd;
                }
                if (sections.items.len == max_sections) return error.TooManyCustomSections;
                try sections.append(arena, .{
                    .placement = current.placement,
                    .name = try arena.dupe(u8, current.name),
                    .propagate = current.propagate,
                    .declared_names = active_declared.items,
                    .code = try arena.dupe(u8, active_writer.writer.buffered()),
                });
                active = null;
                active_writer = .init(arena);
                active_declared = .empty;
            },
            .section => {
                if (active != null) return error.UnclosedCustomSection;
                const header = try parseHeader(std.mem.trim(u8, trimmed["// @section ".len..], " "));
                for (sections.items) |existing| {
                    if (!std.mem.eql(u8, existing.name, header.name)) continue;

                    if (header.placement == .extend and existing.placement == .extend) {
                        return error.DuplicateCustomSection;
                    }
                    if (header.placement != .extend and existing.placement != .extend) {
                        return error.DuplicateCustomSection;
                    }
                }
                active = header;
                active_writer = .init(arena);
                active_declared = .empty;
            },
            .templates_for, .text => {
                if (active != null) {
                    try active_writer.writer.print("{s}\n", .{directive.line});
                    if (declarationName(directive.line)) |name| try active_declared.append(arena, name);
                }
            },
        }
    }

    if (active != null) return error.UnclosedCustomSection;
    return sections.items;
}

fn declarationName(line: []const u8) ?[]const u8 {
    const trimmed = std.mem.trim(u8, line, " \r");
    const rest = if (std.mem.startsWith(u8, trimmed, "pub inline fn "))
        trimmed["pub inline fn ".len..]
    else if (std.mem.startsWith(u8, trimmed, "pub fn "))
        trimmed["pub fn ".len..]
    else if (std.mem.startsWith(u8, trimmed, "inline fn "))
        trimmed["inline fn ".len..]
    else
        return null;
    const open = std.mem.indexOfScalar(u8, rest, '(') orelse return null;
    return std.mem.trim(u8, rest[0..open], " ");
}

pub fn declaresAny(declared_names: []const []const u8, candidates: []const []const u8) bool {
    for (candidates) |candidate| {
        for (declared_names) |declared| {
            if (std.mem.eql(u8, declared, candidate)) return true;
        }
    }
    return false;
}

fn fromSections(arena: Allocator, blocks: []const Section) !Sections {
    var imports: []const u8 = "";
    var methods: std.ArrayList(Section) = .empty;
    var replacements: std.ArrayList(Section) = .empty;
    var extensions: std.ArrayList(ExtensionSection) = .empty;

    for (blocks) |block| switch (block.placement) {
        .file => imports = block.code,
        .artifact => try methods.append(arena, block),
        .replace => try replacements.append(arena, block),
        .extend => try extensions.append(arena, .{
            .target = block.name,
            .propagate = block.propagate,
            .declared_names = block.declared_names,
            .code = block.code,
        }),
    };

    return .{
        .imports = imports,
        .methods = methods.items,
        .replacements = replacements.items,
        .extensions = extensions.items,
    };
}

const Header = struct {
    placement: Placement,
    name: []const u8 = "",
    propagate: bool = false,
};

fn parseHeader(spec: []const u8) !Header {
    const space = std.mem.indexOfScalar(u8, spec, ' ');
    const placement_text = if (space) |index| spec[0..index] else spec;
    const rest = if (space) |index| std.mem.trim(u8, spec[index + 1 ..], " ") else "";
    const placement = std.meta.stringToEnum(Placement, placement_text) orelse
        return error.InvalidCustomPlacement;

    if (placement == .file) {
        if (rest.len != 0) return error.InvalidCustomPlacement;
        return .{ .placement = .file };
    }
    if (rest.len == 0) return error.InvalidCustomPlacement;

    var name = rest;
    var propagate = false;
    if (placement == .extend) {
        if (std.mem.indexOfScalar(u8, rest, ',')) |comma| {
            name = std.mem.trim(u8, rest[0..comma], " ");
            propagate = std.mem.eql(u8, std.mem.trim(u8, rest[comma + 1 ..], " "), "true");
        }
    }
    if (!names.isValidMemberName(name)) return error.InvalidCustomName;
    return .{ .placement = placement, .name = name, .propagate = propagate };
}

test "shared custom sections" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const sections = try parse(arena,
        \\// @section file
        \\const a = 1;
        \\// @section_end file
        \\// @section extend Object,true
        \\const b = 2;
        \\// @section_end extend Object
        \\// @section artifact extra
        \\const c = 3;
        \\// @section_end artifact extra
        \\// @section replace process
        \\const d = 4;
        \\// @section_end replace process
    );
    try std.testing.expectEqualStrings("const a = 1;\n", sections.imports);
    try std.testing.expectEqualStrings("const b = 2;\n", sections.extensionCode("Object"));
    try std.testing.expectEqualStrings("", sections.extensionCode("Missing"));
    try std.testing.expectEqualStrings("extra", sections.methods[0].name);
    try std.testing.expectEqualStrings("const c = 3;\n", sections.methods[0].code);
    try std.testing.expectEqualStrings("process", sections.replacements[0].name);
    try std.testing.expectEqualStrings("const d = 4;\n", sections.replacements[0].code);
}

test "shared custom extensions without propagation" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const sections = try parse(arena,
        \\// @section extend Required
        \\const a = 1;
        \\// @section_end extend Required
    );
    try std.testing.expectEqualStrings("const a = 1;\n", sections.extensionCode("Required"));
}

test "shared custom extensions reject duplicate targets" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try std.testing.expectError(error.DuplicateCustomSection, parse(arena,
        \\// @section extend Object
        \\const a = 1;
        \\// @section_end extend Object
        \\// @section extend Object,true
        \\const b = 2;
        \\// @section_end extend Object
    ));

    const sections = try parse(arena,
        \\// @section extend Object
        \\const a = 1;
        \\// @section_end extend Object
        \\// @section artifact Object
        \\const b = 2;
        \\// @section_end artifact Object
    );
    try std.testing.expectEqualStrings("const a = 1;\n", sections.extensionCode("Object"));
    try std.testing.expectEqualStrings("Object", sections.methods[0].name);
}

test "shared custom markers reject mismatches" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try std.testing.expectError(error.MismatchedSectionEnd, parse(arena,
        \\// @section artifact one
        \\// @section_end artifact two
    ));
    try std.testing.expectError(error.DuplicateCustomSection, parse(arena,
        \\// @section artifact one
        \\// @section_end artifact one
        \\// @section artifact one
        \\// @section_end artifact one
    ));
    try std.testing.expectError(error.InvalidCustomPlacement, parse(arena,
        \\// @section unknown one
        \\// @section_end unknown one
    ));

    try std.testing.expectError(error.InvalidCustomPlacement, parse(arena,
        \\// @section nested Object
        \\// @section_end nested Object
    ));
}

test "shared scanner classifies ordered directives" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const directives = try scan(arena,
        \\// @templates_for *
        \\// @section artifact extra
        \\const a = 1;
        \\// @section_end artifact extra
    );
    try std.testing.expectEqual(@as(usize, 4), directives.len);
    try std.testing.expectEqual(DirectiveKind.templates_for, directives[0].kind);
    try std.testing.expectEqual(DirectiveKind.section, directives[1].kind);
    try std.testing.expectEqual(DirectiveKind.text, directives[2].kind);
    try std.testing.expectEqualStrings("const a = 1;", directives[2].line);
    try std.testing.expectEqual(DirectiveKind.section_end, directives[3].kind);
}

test "template selectors inside blocks stay in custom code" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const sections = try parse(arena,
        \\// @section artifact extra
        \\// @templates_for *
        \\const a = 1;
        \\// @section_end artifact extra
    );
    try std.testing.expectEqualStrings("// @templates_for *\nconst a = 1;\n", sections.methods[0].code);
}

test "shared custom sections report declared function names" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const sections = try parse(arena,
        \\// @section extend Object,true
        \\pub fn set_mode(mode: i64) void {
        \\}
        \\pub inline fn get_mode(self: Object) i64 {
        \\}
        \\inline fn helper() void {}
        \\const not_a_function = 1;
        \\    pub fn indented_decl() void {}
        \\// @section_end extend Object
    );
    const declared = sections.extensions[0].declared_names;
    try std.testing.expectEqual(@as(usize, 4), declared.len);
    try std.testing.expectEqualStrings("set_mode", declared[0]);
    try std.testing.expectEqualStrings("get_mode", declared[1]);
    try std.testing.expectEqualStrings("helper", declared[2]);

    try std.testing.expectEqualStrings("indented_decl", declared[3]);
    try std.testing.expect(sections.extensions[0].propagate);
}

test "inherited extend conflict reads declared-name metadata, not section code" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const sections = try parse(arena,
        \\// @section extend Object,true
        \\pub fn process() void {}
        \\// @section_end extend Object
    );
    const section = sections.extensions[0];
    try std.testing.expect(section.propagate);
    try std.testing.expect(declaresAny(section.declared_names, &.{"process"}));
    try std.testing.expect(!declaresAny(section.declared_names, &.{"translate"}));

    const metadata_free = Section{
        .placement = .extend,
        .name = "Object",
        .propagate = true,
        .code = "pub fn process() void {}\n",
    };
    try std.testing.expect(!declaresAny(metadata_free.declared_names, &.{"process"}));
}

test "declared names match a section-code scan over shipped custom files" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    const files = [_]struct { root: []const u8, path: []const u8 }{
        .{ .root = "generator/bindgen/custom", .path = "enums.zig" },
        .{ .root = "generator/bindgen/custom", .path = "builtins/node_path.zig" },
        .{ .root = "generator/bindgen/custom", .path = "builtins/string.zig" },
        .{ .root = "generator/bindgen/custom", .path = "builtins/string_name.zig" },
        .{ .root = "generator/bindgen/custom", .path = "builtins/variant.zig" },
        .{ .root = "generator/bindgen/custom", .path = "classes/core/object.zig" },
        .{ .root = "generator/codegen/custom", .path = "builtins/array.zig" },
        .{ .root = "generator/codegen/custom", .path = "builtins/callable.zig" },
        .{ .root = "generator/codegen/custom", .path = "builtins/dictionary.zig" },
        .{ .root = "generator/codegen/custom", .path = "builtins/node_path.zig" },
        .{ .root = "generator/codegen/custom", .path = "builtins/packed_byte_array.zig" },
        .{ .root = "generator/codegen/custom", .path = "builtins/packed_color_array.zig" },
        .{ .root = "generator/codegen/custom", .path = "builtins/packed_float32_array.zig" },
        .{ .root = "generator/codegen/custom", .path = "builtins/packed_float64_array.zig" },
        .{ .root = "generator/codegen/custom", .path = "builtins/packed_int32_array.zig" },
        .{ .root = "generator/codegen/custom", .path = "builtins/packed_int64_array.zig" },
        .{ .root = "generator/codegen/custom", .path = "builtins/packed_string_array.zig" },
        .{ .root = "generator/codegen/custom", .path = "builtins/packed_vector2_array.zig" },
        .{ .root = "generator/codegen/custom", .path = "builtins/packed_vector3_array.zig" },
        .{ .root = "generator/codegen/custom", .path = "builtins/packed_vector4_array.zig" },
        .{ .root = "generator/codegen/custom", .path = "builtins/string.zig" },
        .{ .root = "generator/codegen/custom", .path = "builtins/string_name.zig" },
        .{ .root = "generator/codegen/custom", .path = "classes/core/object.zig" },
    };
    for (files) |file| {
        const sections = (try read(arena, io, file.root, file.path)) orelse return error.MissingCustomFile;
        for (sections.methods) |section| try expectScanParity(arena, section.declared_names, section.code);
        for (sections.replacements) |section| try expectScanParity(arena, section.declared_names, section.code);
        for (sections.extensions) |section| try expectScanParity(arena, section.declared_names, section.code);
    }
}

fn legacyDeclaredNames(arena: Allocator, code: []const u8) ![]const []const u8 {
    var found: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, code, '\n');
    while (lines.next()) |line| {
        const trimmed = std.mem.trim(u8, line, " \r");
        const rest = if (std.mem.startsWith(u8, trimmed, "pub inline fn "))
            trimmed["pub inline fn ".len..]
        else if (std.mem.startsWith(u8, trimmed, "pub fn "))
            trimmed["pub fn ".len..]
        else if (std.mem.startsWith(u8, trimmed, "inline fn "))
            trimmed["inline fn ".len..]
        else
            continue;
        const open = std.mem.indexOfScalar(u8, rest, '(') orelse continue;
        try found.append(arena, std.mem.trim(u8, rest[0..open], " "));
    }
    return found.items;
}

fn expectScanParity(arena: Allocator, declared_names: []const []const u8, code: []const u8) !void {
    const legacy = try legacyDeclaredNames(arena, code);
    try std.testing.expectEqual(legacy.len, declared_names.len);
    for (legacy, declared_names) |expected, actual| {
        try std.testing.expectEqualStrings(expected, actual);
    }
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const model = @import("../model.zig");
const names = model.names;
