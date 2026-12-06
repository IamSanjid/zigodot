pub const Artifact = shared.Artifact;
pub const Kind = shared.Kind;
pub const TargetModifier = shared.TargetModifier;
pub const Target = shared.Target;
pub const Template = shared.Template;
pub const TemplateMatch = shared.TemplateMatch;
pub const RenderInputs = shared.RenderInputs;
pub const Set = shared.Set;
pub const render = shared.render;

pub fn load(arena: Allocator, io: Io) !Set {
    return shared.Set.load(arena, io, "generator/codegen/custom/templates");
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const shared = @import("../overlay/templates.zig");
