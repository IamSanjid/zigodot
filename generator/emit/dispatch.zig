pub const Category = enum { globals, native, singletons, utility };

pub const Dirs = struct {
    builtins: []const u8,

    classes: []const u8,
};

pub const Categories = struct {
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

pub fn render(
    comptime Backend: type,
    comptime Options: type,
    arena: Allocator,
    io: Io,
    planned: *const plan.Plan,
    options: Options,
    templates: *const overlay.Set,
) !void {
    const dirs = try Backend.prepare(arena, io, options);

    var categories: Categories = .{};
    for (planned.declarations) |entry| {
        switch (entry) {
            .builtin => |builtin| try Backend.renderBuiltin(
                arena,
                io,
                options,
                builtin,
                planned,
                templates,
                dirs.builtins,
            ),
            .class => |planned_class| try Backend.renderClass(
                arena,
                io,
                options,
                planned_class,
                planned.classes,
                &planned.types,
                templates,
                dirs.classes,
            ),
            .global_constant, .global_enum => try dispatchCategory(
                Backend,
                Options,
                &categories,
                .globals,
                arena,
                io,
                planned,
                options,
            ),
            .native_structure => try dispatchCategory(
                Backend,
                Options,
                &categories,
                .native,
                arena,
                io,
                planned,
                options,
            ),
            .singleton => try dispatchCategory(
                Backend,
                Options,
                &categories,
                .singletons,
                arena,
                io,
                planned,
                options,
            ),
            .utility_function => try dispatchCategory(
                Backend,
                Options,
                &categories,
                .utility,
                arena,
                io,
                planned,
                options,
            ),
        }

        try faults.afterRenderUnit();
    }

    try Backend.finish(arena, io, planned, options, dirs);

    for (std.enums.values(Category)) |category| {
        try dispatchCategory(Backend, Options, &categories, category, arena, io, planned, options);
    }
    categories.expectComplete();
}

fn dispatchCategory(
    comptime Backend: type,
    comptime Options: type,
    categories: *Categories,
    category: Category,
    arena: Allocator,
    io: Io,
    planned: *const plan.Plan,
    options: Options,
) !void {
    if (!categories.claim(category)) return;
    try Backend.renderCategory(arena, io, planned, options, category);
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
const model = @import("../model.zig");
const plan = model.plan;
const overlay_mod = @import("../overlay.zig");
const overlay = overlay_mod.templates;
