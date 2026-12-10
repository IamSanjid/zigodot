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
    try builtin_gen.finish(arena, io, planned, options, dirs.builtins);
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
        .globals => try global_gen.generate(arena, io, planned.globals, options),
        .native => try native_gen.generate(arena, io, planned, options),
        .singletons => try singleton_gen.generate(arena, io, planned, options),
        .utility => try utility_gen.generate(arena, io, planned, options),
    }
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const emit_dispatch = @import("../emit/dispatch.zig");
const Options = @import("Options.zig");
const builtin_gen = @import("builtin.zig");
const class_gen = @import("class.zig");
const global_gen = @import("global.zig");
const native_gen = @import("native.zig");
const plan = @import("plan.zig");
const singleton_gen = @import("singleton.zig");
const template_mod = @import("templates.zig");
const utility_gen = @import("utility.zig");
