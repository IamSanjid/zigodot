pub const AggregatorSpec = struct {
    header: []const u8,

    create_label: []const u8,

    flush_label: []const u8,
};

pub fn generate(
    comptime Options: type,
    comptime WriteCategory: type,
    comptime WriteAggregator: type,
    arena: Allocator,
    io: Io,
    types: *const TypePool,
    utility_functions: []const UtilityFunction,
    output_dir: []const u8,
    options: Options,
    label: []const u8,
    write_category: WriteCategory,
    write_aggregator: WriteAggregator,
) !void {
    comptime {
        guards.requireFnShape(WriteCategory, "write_category", void, .{
            Allocator, Io, *const TypePool, []const UtilityFunction, Options, UtilityCategory,
        });
        guards.requireFnShape(WriteAggregator, "write_aggregator", void, .{
            Allocator, Io, Options, []const UtilityCategory,
        });
    }

    const utility_dir = try std.fs.path.join(arena, &.{ output_dir, "utility" });
    Io.Dir.cwd().createDirPath(io, utility_dir) catch |err| {
        std.log.err("Failed to create {s} directory `{s}`: {}", .{ label, utility_dir, err });
        return err;
    };

    var categories: std.ArrayList(UtilityCategory) = .empty;
    for (utility_functions) |function| {
        var seen = false;
        for (categories.items) |category| {
            if (std.mem.eql(u8, category.name, function.category)) {
                seen = true;
                break;
            }
        }
        if (seen) continue;
        try categories.append(arena, .{ .name = function.category, .file_name = function.category_file });
    }
    std.mem.sort(UtilityCategory, categories.items, {}, struct {
        fn lessThan(_: void, a: UtilityCategory, b: UtilityCategory) bool {
            return std.mem.order(u8, a.name, b.name) == .lt;
        }
    }.lessThan);

    for (categories.items) |category| {
        try write_category(arena, io, types, utility_functions, options, category);
    }
    try write_aggregator(arena, io, options, categories.items);
}

pub fn writeAggregator(
    arena: Allocator,
    io: Io,
    output_dir: []const u8,
    categories: []const UtilityCategory,
    spec: AggregatorSpec,
    extra_imports: []const u8,
) !void {
    const path = try std.fs.path.join(arena, &.{ output_dir, "utility", "utility.zig" });
    const file = Io.Dir.cwd().createFile(io, path, .{}) catch |err| {
        std.log.err("Failed to create {s} `{s}`: {}", .{ spec.create_label, path, err });
        return err;
    };
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(path, spec.flush_label);
    const writer = stream.writer();

    try aggregator.writeCategoryModule(writer, spec.header, categories);
    try text_mod.writeRaw(writer, extra_imports);
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const model_plan = @import("../model/plan.zig");
const UtilityCategory = model_plan.UtilityCategory;
const UtilityFunction = model_plan.UtilityFunction;
const type_pool = @import("../model/types/pool.zig");
const TypePool = type_pool.TypePool;
const aggregator = @import("aggregator.zig");
const guards = @import("guards.zig");
const stream_mod = @import("stream.zig");
const text_mod = @import("text.zig");
