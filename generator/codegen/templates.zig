pub const Artifact = shared.Artifact;
pub const Kind = shared.Kind;
pub const TargetModifier = shared.TargetModifier;
pub const Target = shared.Target;
pub const Template = shared.Template;
pub const TemplateMatch = shared.TemplateMatch;
pub const RenderInputs = shared.RenderInputs;
pub const Set = shared.Set;
pub const render = shared.render;

pub fn load(arena: Allocator, io: Io, custom_root: []const u8) !Set {
    const templates_root = try std.fs.path.join(arena, &.{ custom_root, "templates" });
    const set = try shared.Set.load(arena, io, templates_root);

    for (set.classes) |template| {
        if (template.kind != .artifact) return error.UnsupportedTemplateKind;
    }
    for (set.builtins) |template| {
        if (template.kind != .artifact) return error.UnsupportedTemplateKind;
    }
    return set;
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const overlay = @import("../overlay.zig");
const shared = overlay.templates;
