pub fn render(
    arena: Allocator,
    io: Io,
    planned: *const plan.Plan,
    options: Options,
    templates: *const template_mod.Set,
) !void {
    const hooks = .{
        .prepare = prepare,
        .render_builtin = builtin_gen.render,
        .render_class = class_gen.render,
        .finish = finish,
        .render_category = renderCategory,
    };
    try emit_dispatch.render(*const plan.Plan, Options, @TypeOf(hooks), arena, io, planned, options, templates, hooks);
}

fn prepare(arena: Allocator, io: Io, options: Options) !emit_dispatch.Dirs {
    return .{
        .builtins = try builtin_gen.prepare(arena, io, options),
        .classes = try class_gen.prepare(arena, io, options),
    };
}

fn finish(
    arena: Allocator,
    io: Io,
    planned: *const plan.Plan,
    options: Options,
    dirs: emit_dispatch.Dirs,
) !void {
    _ = dirs;
    try class_gen.finish(arena, io, options, planned.classes);
}

fn renderCategory(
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

const emit_dispatch = @import("../emit/dispatch.zig");
const Options = @import("Options.zig");
const artifacts = @import("artifacts.zig");
const builtin_gen = @import("builtin.zig");
const class_gen = @import("class.zig");
const plan = @import("plan.zig");
const template_mod = @import("templates.zig");
const utility_gen = @import("utility.zig");
