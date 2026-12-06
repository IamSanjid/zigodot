pub fn render(
    arena: Allocator,
    io: Io,
    planned: *const plan.Plan,
    options: Options,
    templates: *const template_mod.Set,
) !void {
    const builtins_dir = try builtin_gen.prepare(arena, io, options);
    const classes_dir = try class_gen.prepare(arena, io, options);

    var categories: Categories = .{};
    for (planned.declarations) |entry| {
        switch (entry) {
            .builtin => |builtin| try builtin_gen.render(
                arena,
                io,
                builtin,
                planned,
                options,
                templates,
                builtins_dir,
            ),
            .class => |planned_class| try class_gen.render(
                arena,
                io,
                options,
                planned_class,
                planned.classes,
                &planned.types,
                templates,
                classes_dir,
            ),
            .global_constant, .global_enum => try dispatchCategory(&categories, .globals, arena, io, planned, options),
            .native_structure => try dispatchCategory(&categories, .native, arena, io, planned, options),
            .singleton => try dispatchCategory(&categories, .singletons, arena, io, planned, options),
            .utility_function => try dispatchCategory(&categories, .utility, arena, io, planned, options),
        }

        try faults.afterRenderUnit();
    }

    try class_gen.finish(arena, io, options, planned.classes);

    for (std.enums.values(Category)) |category| {
        try dispatchCategory(&categories, category, arena, io, planned, options);
    }
    categories.expectComplete();
}

const Category = enum { globals, native, singletons, utility };

const Categories = struct {
    claimed: [std.enums.values(Category).len]bool = @splat(false),

    fn claim(self: *Categories, category: Category) bool {
        const index = @backingInt(category);
        if (self.claimed[index]) return false;
        self.claimed[index] = true;
        return true;
    }

    fn expectComplete(self: *const Categories) void {
        for (self.claimed) |claimed| std.debug.assert(claimed);
    }
};

fn dispatchCategory(
    categories: *Categories,
    category: Category,
    arena: Allocator,
    io: Io,
    planned: *const plan.Plan,
    options: Options,
) !void {
    if (!categories.claim(category)) return;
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

test "category claims start every whole-file renderer exactly once" {
    var categories: Categories = .{};

    try std.testing.expect(categories.claim(.globals));
    try std.testing.expect(!categories.claim(.globals));
    try std.testing.expect(categories.claim(.native));
    try std.testing.expect(!categories.claim(.native));
    try std.testing.expect(categories.claim(.singletons));
    try std.testing.expect(categories.claim(.utility));
    categories.expectComplete();
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const faults = @import("../faults.zig");
const Options = @import("Options.zig");
const artifacts = @import("artifacts.zig");
const builtin_gen = @import("builtin.zig");
const class_gen = @import("class.zig");
const plan = @import("plan.zig");
const template_mod = @import("templates.zig");
const utility_gen = @import("utility.zig");
