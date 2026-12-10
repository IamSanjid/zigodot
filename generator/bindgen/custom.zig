pub const default_root = "generator/bindgen/custom";

pub const ExtensionSection = shared.ExtensionSection;
pub const Sections = shared.Sections;
pub const Cache = shared.Reader;
pub const declaresAny = shared.declaresAny;
pub const writeRaw = text.writeRaw;
pub const writeIndented = text.writeIndented;

pub fn readForOutput(
    arena: Allocator,
    io: Io,
    root: []const u8,
    relative_path: []const u8,
    cache: ?*Cache,
) !?Sections {
    if (cache) |reader| return reader.read(root, relative_path);
    return shared.read(arena, io, root, relative_path);
}

pub fn loadClassSections(
    arena: Allocator,
    io: Io,
    root: []const u8,
    cache: ?*Cache,
    planned: *const plan.Class,
    report_conflicts: bool,
) !Sections {
    const own = (try readForOutput(arena, io, root, planned.custom_path, cache)) orelse Sections{};
    var extensions: std.ArrayList(ExtensionSection) = .empty;
    for (own.extensions) |section| try extensions.append(arena, section);

    for (planned.ancestor_custom_paths, 0..) |base_path, ancestor_index| {
        const base_name = planned.ancestors[ancestor_index];
        const base_sections = (try readForOutput(arena, io, root, base_path, cache)) orelse Sections{};
        for (base_sections.extensions) |section| {
            if (!section.propagate) continue;
            if (std.mem.eql(u8, section.target, base_name) and
                customConflictsWithClass(planned.api_method_names, section.declared_names))
            {
                if (report_conflicts) {
                    diagnostics.warn(
                        .inherited_custom_conflict,
                        .{
                            .input = .generator,
                            .path = base_path,
                            .declaration = .{ .kind = .class, .name = planned.name },
                            .spelling = section.target,
                        },
                        "Skipping inherited custom member for {s}: {s} already declares it",
                        .{ planned.name, section.target },
                    );
                }
                continue;
            }
            try extensions.append(arena, .{
                .target = if (std.mem.eql(u8, section.target, base_name))
                    planned.name
                else
                    section.target,
                .code = section.code,
            });
        }
    }

    return .{
        .imports = own.imports,
        .extensions = extensions.items,
        .methods = own.methods,
        .replacements = own.replacements,
    };
}

fn customConflictsWithClass(
    api_method_names: []const []const u8,
    declared_names: []const []const u8,
) bool {
    return declaresAny(declared_names, api_method_names);
}

test "inherited extend conflict compares parsed declared names" {
    const api_method_names = [_][]const u8{ "set_mode", "get_mode" };
    try std.testing.expect(customConflictsWithClass(&api_method_names, &.{"get_mode"}));
    try std.testing.expect(customConflictsWithClass(
        &api_method_names,
        &.{ "helper", "set_mode" },
    ));
    try std.testing.expect(!customConflictsWithClass(&api_method_names, &.{"helper"}));
    try std.testing.expect(!customConflictsWithClass(&api_method_names, &.{}));
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const diagnostics = @import("../diagnostics.zig");
const text = @import("../emit/text.zig");
const shared = @import("../overlay/custom.zig");
const plan = @import("plan.zig");
