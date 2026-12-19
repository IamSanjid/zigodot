pub const renderBuiltin = builtin_gen.render;

pub const renderClass = class_gen.render;

pub fn render(
    arena: Allocator,
    io: Io,
    planned: *const plan.Plan,
    options: Options,
    templates: *const template_mod.Set,
) !void {
    try emit_dispatch.render(@This(), Options, arena, io, planned, options, templates);
}

pub fn prepare(arena: Allocator, io: Io, options: Options) !emit_dispatch.Dirs {
    return .{
        .builtins = try builtin_gen.prepare(io, try output.spec.builtinDir(arena, options.output_dir)),
        .classes = try class_gen.prepare(arena, io, options),
    };
}

pub fn finish(
    arena: Allocator,
    io: Io,
    planned: *const plan.Plan,
    options: Options,
    dirs: emit_dispatch.Dirs,
) !void {
    _ = dirs;
    try class_gen.finish(arena, io, options, planned.classes);
}

pub fn renderCategory(
    arena: Allocator,
    io: Io,
    planned: *const plan.Plan,
    options: Options,
    category: emit_dispatch.Category,
) !void {
    switch (category) {
        .globals => try artifacts.generateGlobals(arena, io, planned.globals, options),
        .native => try artifacts.generateNative(arena, io, planned.native_structures, options),
        .singletons => try artifacts.generateSingletons(arena, io, planned.singletons, options),
        .utility => try utility_gen.generate(arena, io, planned, options),
    }
}

test "codegen renderer dispatch compiles" {
    _ = &render;
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const emit = @import("../emit.zig");
const emit_dispatch = emit.dispatch;
const Options = @import("Options.zig");
const artifacts = @import("artifacts.zig");
const builtin_gen = @import("builtin.zig");
const class_gen = @import("class.zig");
const output = @import("output.zig");
const model = @import("../model.zig");
const plan = model.plan;
const template_mod = @import("templates.zig");
const utility_gen = @import("utility.zig");
