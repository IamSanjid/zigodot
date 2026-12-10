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
    comptime Plan: type,
    comptime Options: type,
    comptime Hooks: type,
    arena: Allocator,
    io: Io,
    planned: Plan,
    options: Options,
    templates: *const overlay.Set,
    hooks: Hooks,
) !void {
    comptime {
        const HeldPlan = guards.HeldType(Plan);
        guards.requireFields(Plan, .{ "declarations", "builtins", "classes", "types" });
        guards.requireFieldType(Options, "output_dir", []const u8);
        guards.requireFields(Hooks, .{
            "prepare", "render_builtin", "render_class", "finish", "render_category",
        });
        guards.requireFnShape(@FieldType(Hooks, "prepare"), "prepare", Dirs, .{
            Allocator, Io, Options,
        });
        guards.requireFnShape(@FieldType(Hooks, "render_builtin"), "render_builtin", void, .{
            Allocator,
            Io,
            Options,
            *const guards.ElementType(@FieldType(HeldPlan, "builtins")),
            Plan,
            *const overlay.Set,
            []const u8,
        });
        guards.requireFnShape(@FieldType(Hooks, "render_class"), "render_class", void, .{
            Allocator,
            Io,
            Options,
            *const guards.ElementType(@FieldType(HeldPlan, "classes")),
            @FieldType(HeldPlan, "classes"),
            *const @FieldType(HeldPlan, "types"),
            *const overlay.Set,
            []const u8,
        });
        guards.requireFnShape(@FieldType(Hooks, "finish"), "finish", void, .{
            Allocator, Io, Plan, Options, Dirs,
        });
        guards.requireFnShape(@FieldType(Hooks, "render_category"), "render_category", void, .{
            Allocator, Io, Plan, Options, Category,
        });
    }

    const dirs = try hooks.prepare(arena, io, options);

    var categories: Categories = .{};
    for (planned.declarations) |entry| {
        switch (entry) {
            .builtin => |builtin| try hooks.render_builtin(arena, io, options, builtin, planned, templates, dirs.builtins),
            .class => |planned_class| try hooks.render_class(
                arena,
                io,
                options,
                planned_class,
                planned.classes,
                &planned.types,
                templates,
                dirs.classes,
            ),
            .global_constant, .global_enum => try dispatchCategory(Plan, Options, Hooks, &categories, .globals, arena, io, planned, options, hooks),
            .native_structure => try dispatchCategory(Plan, Options, Hooks, &categories, .native, arena, io, planned, options, hooks),
            .singleton => try dispatchCategory(Plan, Options, Hooks, &categories, .singletons, arena, io, planned, options, hooks),
            .utility_function => try dispatchCategory(Plan, Options, Hooks, &categories, .utility, arena, io, planned, options, hooks),
        }

        try faults.afterRenderUnit();
    }

    try hooks.finish(arena, io, planned, options, dirs);

    for (std.enums.values(Category)) |category| {
        try dispatchCategory(Plan, Options, Hooks, &categories, category, arena, io, planned, options, hooks);
    }
    categories.expectComplete();
}

fn dispatchCategory(
    comptime Plan: type,
    comptime Options: type,
    comptime Hooks: type,
    categories: *Categories,
    category: Category,
    arena: Allocator,
    io: Io,
    planned: Plan,
    options: Options,
    hooks: Hooks,
) !void {
    if (!categories.claim(category)) return;
    try hooks.render_category(arena, io, planned, options, category);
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
const overlay = @import("../overlay/templates.zig");
const guards = @import("guards.zig");
