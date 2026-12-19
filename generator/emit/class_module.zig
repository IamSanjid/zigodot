pub const ClassRef = struct {
    name: []const u8,
    api_type: ?[]const u8,
};

pub const ExtraImport = struct {
    api_type: ?[]const u8,
    text: []const u8,
};

pub const Spec = struct {
    header: []const u8,
    api_create_label: []const u8,
    api_flush_label: []const u8,
    root_create_label: []const u8,
    root_flush_label: []const u8,
    extra_imports: []const ExtraImport = &.{},
};

/// Creates `<output_dir>/classes` and returns its arena-allocated path.
pub fn prepare(arena: Allocator, io: Io, output_dir: []const u8, label: []const u8) ![]const u8 {
    const classes_dir = try std.fs.path.join(arena, &.{ output_dir, "classes" });
    Io.Dir.cwd().createDirPath(io, classes_dir) catch |err| {
        std.log.err("Failed to create {s} directory `{s}`: {}", .{ label, classes_dir, err });
        return err;
    };
    return classes_dir;
}

pub fn prepareApiDir(
    arena: Allocator,
    io: Io,
    classes_dir: []const u8,
    api_type: ?[]const u8,
    label: []const u8,
) !void {
    const resolved_api_type = api_type orelse return;
    const dir = try std.fs.path.join(arena, &.{ classes_dir, resolved_api_type });
    Io.Dir.cwd().createDirPath(io, dir) catch |err| {
        std.log.err("Failed to create {s} directory `{s}`: {}", .{ label, dir, err });
        return err;
    };
}

pub fn finish(
    arena: Allocator,
    io: Io,
    output_dir: []const u8,
    classes: []const ClassRef,
    spec: Spec,
) !void {
    var seen_api_types: std.ArrayList([]const u8) = .empty;
    for (classes) |planned_class| {
        const api_type = planned_class.api_type orelse continue;
        if (names.containsName(seen_api_types.items, api_type)) continue;
        try seen_api_types.append(arena, api_type);
        try writeApiAggregator(arena, io, output_dir, classes, api_type, spec);
    }
    try writeRootAggregator(arena, io, output_dir, classes, spec);
}

fn writeApiAggregator(
    arena: Allocator,
    io: Io,
    output_dir: []const u8,
    classes: []const ClassRef,
    api_type: []const u8,
    spec: Spec,
) !void {
    var entries: std.ArrayList(aggregator.Entry) = .empty;
    for (classes) |planned_class| {
        const class_api = planned_class.api_type orelse continue;
        if (!std.mem.eql(u8, class_api, api_type)) continue;
        try aggregator.addEntry(arena, &entries, planned_class.name);
    }
    aggregator.sortEntries(entries.items);

    const path = try std.fs.path.join(arena, &.{ output_dir, try class_path.apiAggregatorFile(arena, api_type) });
    const file = try createAggregatorFile(io, path, spec.api_create_label);
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(path, spec.api_flush_label);

    const writer = stream.writer();
    try aggregator.writePerApiTypeModule(writer, spec.header, entries.items);
    try text_mod.writeRaw(writer, extraImportText(spec, api_type));
}

fn writeRootAggregator(
    arena: Allocator,
    io: Io,
    output_dir: []const u8,
    classes: []const ClassRef,
    spec: Spec,
) !void {
    var api_types: std.ArrayList([]const u8) = .empty;
    var outside: std.ArrayList(aggregator.Entry) = .empty;

    for (classes) |planned_class| {
        if (planned_class.api_type) |api_type| {
            if (names.containsName(api_types.items, api_type)) continue;
            try api_types.append(arena, api_type);
        } else {
            try aggregator.addEntry(arena, &outside, planned_class.name);
        }
    }
    aggregator.sortNames(api_types.items);
    aggregator.sortEntries(outside.items);

    const path = try std.fs.path.join(arena, &.{ output_dir, class_path.classesAggregatorFile });
    const file = try createAggregatorFile(io, path, spec.root_create_label);
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(path, spec.root_flush_label);

    const writer = stream.writer();
    try aggregator.writeRootClassModule(writer, spec.header, api_types.items, outside.items);
    try text_mod.writeRaw(writer, extraImportText(spec, null));
}

fn extraImportText(spec: Spec, api_type: ?[]const u8) []const u8 {
    for (spec.extra_imports) |extra| {
        const extra_api_type = extra.api_type orelse {
            if (api_type == null) return extra.text;
            continue;
        };
        if (api_type) |api| {
            if (std.mem.eql(u8, extra_api_type, api)) return extra.text;
        }
    }
    return "";
}

fn createAggregatorFile(io: Io, path: []const u8, label: []const u8) !Io.File {
    return Io.Dir.cwd().createFile(io, path, .{}) catch |err| {
        std.log.err("Failed to create {s} `{s}`: {}", .{ label, path, err });
        return err;
    };
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const model = @import("../model.zig");
const class_path = model.class_path;
const names = model.names;
const aggregator = @import("aggregator.zig");
const stream_mod = @import("stream.zig");
const text_mod = @import("text.zig");
