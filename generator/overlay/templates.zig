pub const Artifact = enum { class, builtin };

pub const Kind = enum { replace, artifact };

pub const TargetModifier = enum { exact, derived };

pub const Target = struct {
    name: []const u8,
    modifier: TargetModifier = .exact,
};

pub const Template = struct {
    kind: Kind = .replace,
    method: []const u8,
    code: []const u8,

    source: []const u8 = "",

    targets: ?[]const Target = null,
};

pub const TemplateMatch = struct {
    artifact: Artifact,
    method: []const u8,
};

pub const RenderInputs = struct {
    artifact: Artifact,
    method: []const u8,
    class_name: ?[]const u8 = null,
    builtin_name: ?[]const u8 = null,
    binding_class: ?[]const u8 = null,
    binding_builtin: ?[]const u8 = null,
    api_type: ?[]const u8 = null,
    dispatcher: []const u8 = "dispatcher.default()",
};

pub const Set = struct {
    classes: []const Template = &.{},
    builtins: []const Template = &.{},

    pub fn load(arena: Allocator, io: Io, root: []const u8) !Set {
        var classes: std.ArrayList(Template) = .empty;
        var builtins: std.ArrayList(Template) = .empty;
        const classes_path = try std.fs.path.join(arena, &.{ root, "classes" });
        const builtins_path = try std.fs.path.join(arena, &.{ root, "builtins" });
        try loadDirectory(arena, io, classes_path, .class, &classes);
        try loadDirectory(arena, io, builtins_path, .builtin, &builtins);
        return .{
            .classes = classes.items,
            .builtins = builtins.items,
        };
    }

    pub fn list(self: Set, artifact: Artifact) []const Template {
        return switch (artifact) {
            .class => self.classes,
            .builtin => self.builtins,
        };
    }

    pub fn filtered(
        self: Set,
        arena: Allocator,
        artifact: Artifact,
        type_name: []const u8,
        ancestors: []const []const u8,
    ) !Set {
        var items: std.ArrayList(Template) = .empty;
        for (self.list(artifact)) |template| {
            if (!matchesTarget(template, artifact, type_name, ancestors)) continue;
            try items.append(arena, template);
        }
        return switch (artifact) {
            .class => .{ .classes = items.items },
            .builtin => .{ .builtins = items.items },
        };
    }

    pub fn validate(self: Set, api: *const Api) !void {
        for (self.classes) |template| {
            const targets = template.targets orelse continue;
            for (targets) |target| {
                if (!api.schema.hasClass(target.name)) {
                    diagnostics.reportWith(
                        .unknown_template_target,
                        .{
                            .input = .generator,
                            .path = template.source,
                            .declaration = .{ .kind = .class, .name = target.name },
                        },
                        .err,
                        "Unknown @templates_for class target `{s}` in {s}",
                        .{ target.name, template.source },
                    );
                    return error.UnknownTemplateTarget;
                }
            }
        }
        for (self.builtins) |template| {
            const targets = template.targets orelse continue;
            for (targets) |target| {
                var planned = false;
                for (api.catalog) |entry| {
                    if (std.mem.eql(u8, entry.name, target.name)) {
                        planned = true;
                        break;
                    }
                }
                if (!planned or type_rules.isTypePrimitiveName(target.name)) {
                    diagnostics.reportWith(
                        .unknown_template_target,
                        .{
                            .input = .generator,
                            .path = template.source,
                            .declaration = .{ .kind = .builtin, .name = target.name },
                        },
                        .err,
                        "Unknown or non-generated @templates_for builtin target `{s}` in {s}",
                        .{ target.name, template.source },
                    );
                    return error.UnknownTemplateTarget;
                }
            }
        }
    }

    pub fn find(self: Set, match: TemplateMatch) ?Template {
        for (self.list(match.artifact)) |template| {
            if (template.kind != .replace) continue;
            if (std.mem.eql(u8, template.method, match.method)) return template;
        }
        return null;
    }
};

fn matchesTarget(
    template: Template,
    artifact: Artifact,
    type_name: []const u8,
    ancestors: []const []const u8,
) bool {
    const targets = template.targets orelse return true;
    for (targets) |target| {
        if (std.mem.eql(u8, type_name, target.name)) return true;
        if (artifact == .class and target.modifier == .derived) {
            for (ancestors) |ancestor| {
                if (std.mem.eql(u8, ancestor, target.name)) return true;
            }
        }
    }
    return false;
}

fn loadDirectory(
    arena: Allocator,
    io: Io,
    path: []const u8,
    artifact: Artifact,
    out: *std.ArrayList(Template),
) !void {
    var dir = Io.Dir.cwd().openDir(io, path, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer dir.close(io);

    var names: [128][]const u8 = undefined;
    var count: usize = 0;
    var iterator = dir.iterate();
    while (try iterator.next(io)) |entry| {
        if (entry.kind != .file) continue;
        if (!std.mem.endsWith(u8, entry.name, ".zig.tpl")) continue;
        if (count == names.len) return error.TooManyTemplateFiles;
        names[count] = try arena.dupe(u8, entry.name);
        count += 1;
    }
    std.mem.sort([]const u8, names[0..count], {}, struct {
        fn lessThan(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.order(u8, a, b) == .lt;
        }
    }.lessThan);

    for (names[0..count]) |name| {
        const file_path = try std.fs.path.join(arena, &.{ path, name });
        const raw_input = try Io.Dir.cwd().readFileAlloc(io, file_path, arena, .unlimited);
        const raw = if (std.mem.startsWith(u8, raw_input, "\xEF\xBB\xBF")) raw_input[3..] else raw_input;
        try parseFile(arena, raw, file_path, artifact, out);
    }
}

fn parseFile(
    arena: Allocator,
    raw: []const u8,
    source: []const u8,
    artifact: Artifact,
    out: *std.ArrayList(Template),
) !void {
    const directives = try custom.scan(arena, raw);
    const targets_text = try templateTargets(directives);
    const targets = if (targets_text) |text| try parseTargets(arena, artifact, text) else null;
    const sections = custom.parseSections(arena, directives) catch |err| switch (err) {
        error.DuplicateCustomSection => return error.DuplicateTemplate,
        else => return err,
    };
    for (sections) |section| {
        const kind: Kind = switch (section.placement) {
            .replace => .replace,
            .artifact => .artifact,
            else => return error.InvalidTemplateSection,
        };
        for (out.items) |existing| {
            if (std.mem.eql(u8, existing.method, section.name)) return error.DuplicateTemplate;
        }
        try out.append(arena, .{
            .kind = kind,
            .method = section.name,
            .code = section.code,
            .source = source,
            .targets = targets,
        });
    }
}

fn templateTargets(directives: []const custom.Directive) !?[]const u8 {
    var targets_text: ?[]const u8 = null;
    var saw_section = false;
    var inside_section = false;
    for (directives) |directive| switch (directive.kind) {
        .section => {
            saw_section = true;
            inside_section = true;
        },
        .section_end => inside_section = false,
        .templates_for => {
            if (inside_section) return error.TemplatesForInsideTemplate;
            if (saw_section) return error.TemplatesForAfterTemplate;
            if (targets_text != null) return error.DuplicateTemplatesFor;
            const line = std.mem.trim(u8, directive.line, " \r");
            targets_text = std.mem.trim(u8, line["// @templates_for".len..], " \t");
        },
        .text => {},
    };
    return targets_text;
}

fn parseTargets(
    arena: Allocator,
    artifact: Artifact,
    text: []const u8,
) !?[]const Target {
    if (text.len == 0) return error.InvalidTemplateTarget;
    if (std.mem.eql(u8, text, "*")) return null;

    var targets: std.ArrayList(Target) = .empty;
    var selectors = std.mem.splitScalar(u8, text, ',');
    while (selectors.next()) |raw_selector| {
        const selector = std.mem.trim(u8, raw_selector, " \t");
        if (selector.len == 0) return error.InvalidTemplateTarget;

        var type_name = selector;
        var modifier: TargetModifier = .exact;
        if (std.mem.indexOfScalar(u8, selector, ':')) |colon| {
            type_name = std.mem.trim(u8, selector[0..colon], " \t");
            const modifier_text = std.mem.trim(u8, selector[colon + 1 ..], " \t");
            if (std.mem.eql(u8, modifier_text, "exact")) {
                modifier = .exact;
            } else if (std.mem.eql(u8, modifier_text, "derived")) {
                modifier = .derived;
            } else {
                return error.InvalidTemplateModifier;
            }
        }
        if (type_name.len == 0 or !std.zig.isValidId(type_name)) return error.InvalidTemplateTarget;
        if (artifact == .builtin and modifier != .exact) return error.DerivedTargetOnBuiltin;

        var duplicate = false;
        for (targets.items) |existing| {
            if (std.mem.eql(u8, existing.name, type_name) and existing.modifier == modifier) {
                duplicate = true;
                break;
            }
        }
        if (!duplicate) {
            try targets.append(arena, .{ .name = try arena.dupe(u8, type_name), .modifier = modifier });
        }
    }
    if (targets.items.len == 0) return error.InvalidTemplateTarget;
    return targets.items;
}

pub fn render(arena: Allocator, template: Template, context: RenderInputs) ![]const u8 {
    var aw: Io.Writer.Allocating = .init(arena);
    var index: usize = 0;
    while (index < template.code.len) {
        if (std.mem.startsWith(u8, template.code[index..], "{{")) {
            const close = std.mem.indexOf(u8, template.code[index + 2 ..], "}}") orelse
                return error.UnclosedTemplatePlaceholder;
            const end = index + 2 + close;
            const placeholder = template.code[index + 2 .. end];
            const replacement = try placeholderValue(placeholder, context);
            try aw.writer.writeAll(replacement);
            index = end + 2;
            continue;
        }
        try aw.writer.writeByte(template.code[index]);
        index += 1;
    }
    return aw.writer.buffered();
}

fn placeholderValue(placeholder: []const u8, context: RenderInputs) ![]const u8 {
    if (std.mem.eql(u8, placeholder, "dispatcher")) return context.dispatcher;
    if (std.mem.eql(u8, placeholder, "method")) return context.method;
    if (std.mem.eql(u8, placeholder, "Class")) {
        return context.class_name orelse error.InvalidTemplatePlaceholder;
    }
    if (std.mem.eql(u8, placeholder, "Builtin")) {
        return context.builtin_name orelse error.InvalidTemplatePlaceholder;
    }
    if (std.mem.eql(u8, placeholder, "binding_class")) {
        return context.binding_class orelse error.InvalidTemplatePlaceholder;
    }
    if (std.mem.eql(u8, placeholder, "binding_builtin")) {
        return context.binding_builtin orelse error.InvalidTemplatePlaceholder;
    }
    if (std.mem.eql(u8, placeholder, "api_type")) {
        return context.api_type orelse "";
    }
    return error.InvalidTemplatePlaceholder;
}

test "template files parse and render placeholders" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var list: std.ArrayList(Template) = .empty;
    try parseFile(arena,
        \\// @section replace doThing
        \\pub inline fn doThing(self: *{{Class}}) void {
        \\    bindings.{{binding_class}}.doThing(@ptrCast(self), {{dispatcher}});
        \\}
        \\// @section_end replace doThing
        \\// @section artifact extra
        \\pub inline fn extra(self: *{{Class}}) void {
        \\    _ = self;
        \\}
        \\// @section_end artifact extra
    , "<test>", .class, &list);
    try std.testing.expectEqual(@as(usize, 2), list.items.len);
    try std.testing.expectEqual(Kind.replace, list.items[0].kind);
    try std.testing.expectEqual(Kind.artifact, list.items[1].kind);
    const rendered = try render(arena, list.items[0], .{
        .artifact = .class,
        .method = "do_thing",
        .class_name = "Node",
        .binding_class = "classes.core.Node",
        .api_type = "core",
    });
    try std.testing.expect(std.mem.indexOf(u8, rendered, "*Node") != null);
    try std.testing.expect(std.mem.indexOf(u8, rendered, "bindings.classes.core.Node.doThing") != null);
}

test "template duplicate methods are rejected" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var list: std.ArrayList(Template) = .empty;
    try std.testing.expectError(error.DuplicateTemplate, parseFile(arena,
        \\// @section replace process
        \\// @section_end replace process
        \\// @section replace process
        \\// @section_end replace process
    , "<test>", .class, &list));
}

test "templates_for placement errors come before section errors" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var list: std.ArrayList(Template) = .empty;
    try std.testing.expectError(error.TemplatesForInsideTemplate, parseFile(arena,
        \\// @section artifact extra
        \\// @templates_for *
    , "<test>", .class, &list));
    try std.testing.expectError(error.TemplatesForAfterTemplate, parseFile(arena,
        \\// @section artifact extra
        \\// @section_end artifact extra
        \\// @templates_for *
        \\// @section_end bogus
    , "<test>", .class, &list));
    try std.testing.expectError(error.DuplicateTemplatesFor, parseFile(arena,
        \\// @templates_for *
        \\// @templates_for *
        \\// @section_end bogus
    , "<test>", .class, &list));
}

test "target errors come before section errors" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var list: std.ArrayList(Template) = .empty;
    try std.testing.expectError(error.InvalidTemplateTarget, parseFile(arena,
        \\// @templates_for
        \\// @section artifact extra
    , "<test>", .class, &list));
}

test "templates_for selects exact and derived classes" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var list: std.ArrayList(Template) = .empty;
    try parseFile(arena,
        \\// @templates_for Control, Node:derived
        \\// @section replace process
        \\// @section_end replace process
    , "<test>", .class, &list);
    try std.testing.expectEqual(@as(usize, 1), list.items.len);
    try std.testing.expectEqual(@as(usize, 2), list.items[0].targets.?.len);

    const set = Set{ .classes = list.items };
    const control = try set.filtered(arena, .class, "Control", &.{ "Control", "Node", "Object" });
    try std.testing.expectEqual(@as(usize, 1), control.classes.len);

    const label = try set.filtered(arena, .class, "Label", &.{ "Label", "Control", "Node", "Object" });
    try std.testing.expectEqual(@as(usize, 1), label.classes.len);

    const object = try set.filtered(arena, .class, "Object", &.{"Object"});
    try std.testing.expectEqual(@as(usize, 0), object.classes.len);
}

test "templates_for * selects every class" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var list: std.ArrayList(Template) = .empty;
    try parseFile(arena,
        \\// @templates_for *
        \\// @section artifact extra
        \\// @section_end artifact extra
    , "<test>", .class, &list);
    try std.testing.expect(list.items[0].targets == null);

    const set = Set{ .classes = list.items };
    const filtered = try set.filtered(arena, .class, "Anything", &.{"Anything"});
    try std.testing.expectEqual(@as(usize, 1), filtered.classes.len);
}

test "templates_for rejects derived builtins" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var list: std.ArrayList(Template) = .empty;
    try std.testing.expectError(error.DerivedTargetOnBuiltin, parseFile(arena,
        \\// @templates_for PackedByteArray:derived
        \\// @section artifact extra
        \\// @section_end artifact extra
    , "<test>", .builtin, &list));
}

test "keyword method names are accepted" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var list: std.ArrayList(Template) = .empty;
    try parseFile(arena,
        \\// @section replace align
        \\// @section_end replace align
    , "<test>", .class, &list);
    try std.testing.expectEqualStrings("align", list.items[0].method);
}

test "templates_for validates builtins against the planned catalog" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const parsed = try model.Schema.parse(arena,
        \\{
        \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
        \\  "builtin_class_sizes": [
        \\    { "build_configuration": "float_64", "sizes": [{ "name": "Variant", "size": 24 }] }
        \\  ],
        \\  "builtin_classes": [],
        \\  "classes": [{ "name": "Node" }]
        \\}
    );
    const catalog = [_]builtin_catalog.Entry{.{ .name = "Variant", .size = 24 }};
    const api = try Api.init(arena, parsed.value, .float_64, &catalog);

    var accepted: std.ArrayList(Template) = .empty;
    try parseFile(arena,
        \\// @templates_for Variant
        \\// @section artifact extra
        \\// @section_end artifact extra
    , "<variant-target>", .builtin, &accepted);
    const accepted_set = Set{ .builtins = accepted.items };
    try accepted_set.validate(&api);

    var rejected: std.ArrayList(Template) = .empty;
    try parseFile(arena,
        \\// @templates_for Missing
        \\// @section artifact extra
        \\// @section_end artifact extra
    , "<unknown-target>", .builtin, &rejected);
    const rejected_set = Set{ .builtins = rejected.items };
    try std.testing.expectError(error.UnknownTemplateTarget, rejected_set.validate(&api));
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const diagnostics = @import("../diagnostics.zig");
const model = @import("../model/Api.zig");
const Api = model.Api;
const builtin_catalog = @import("../model/builtin_catalog.zig");
const type_rules = @import("../model/types/rules.zig");
const custom = @import("custom.zig");
