pub fn run(
    arena: Allocator,
    io: Io,
    interface_json: InterfaceJson,
    api: *const Api,
    options: Options,
) !void {
    const cache_root = try cache_mod.resolveRoot(arena, io, options.cache_root);

    const templates = try template_mod.load(arena, io, options.custom_root);
    try templates.validate(api.schema);

    const planned = try plan_build.build(arena, io, api.*, options, &templates);
    benchmark.mark("plan verify");
    try bindgen_plan_verify.verify(&planned, api, io, options, &templates);

    try validate.validate(arena, io, &planned, &templates, options, &api.resolver);

    const planned_interface = try buildInterfacePlan(arena, io, interface_json, options);

    const artifacts = try output.plannedArtifacts(arena, &planned);
    const planned_manifest = try output.plannedManifest(arena, &artifacts, options);

    var staging = try staging_mod.Staging.begin(arena, io, cache_root, options.output_dir);
    defer staging.deinit();

    const previous_manifest = try manifest_mod.loadPrevious(arena, io, cache_root, options.output_dir);
    const previous: ?*const manifest_mod.Manifest = if (previous_manifest) |*prev| prev else null;

    var staged_options = options;
    staged_options.output_dir = staging.root;
    benchmark.mark("render/stage");

    const interface_wrapper = try openInterfaceWrapper(arena, io, staged_options.output_dir);
    var wrapper_open = true;
    errdefer if (wrapper_open) interface_wrapper.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, interface_wrapper);
    const writer = stream.writer();

    try writeInterface(arena, writer, &planned_interface, options.api.member_initialization);
    try writeExtensionApi(arena, io, &planned, staged_options, &templates);

    try writer.print("const gdi = @import(\"{s}\");\n", .{options.interface_import});

    stream.flush() catch |err| {
        std.log.err("Failed to flush interface wrapper file: {}", .{err});
        return err;
    };
    interface_wrapper.close(io);
    wrapper_open = false;

    benchmark.mark("stage verify");
    try artifact_set.verifyStaged(arena, io, staging.root, &artifacts);
    benchmark.mark("commit");
    try staging.commit(&output.owned_subtrees, &output.owned_files);

    try manifest_mod.reconcile(arena, io, cache_root, options.output_dir, previous, &planned_manifest);
}

fn buildInterfacePlan(
    arena: Allocator,
    io: Io,
    interface_json: InterfaceJson,
    options: Options,
) !interface_plan.Plan {
    const planned = try interface_plan.build(arena, io, interface_json, options);
    try interface_plan.verify(arena, io, &planned, interface_json, options.api.strip_deprecation, options.custom_root);
    return planned;
}

fn openInterfaceWrapper(arena: Allocator, io: Io, output_dir: []const u8) !Io.File {
    Io.Dir.cwd().createDirPath(io, output_dir) catch |err| {
        std.log.err("Failed to create output directory `{s}`: {}", .{ output_dir, err });
        return err;
    };

    const interface_wrapper_path = try std.fs.path.join(arena, &.{ output_dir, "interface.zig" });
    return Io.Dir.cwd().createFile(io, interface_wrapper_path, .{}) catch |err| {
        std.log.err("Failed to create interface wrapper file `{s}`: {}", .{ interface_wrapper_path, err });
        return err;
    };
}

fn writeInterface(
    arena: Allocator,
    writer: *Io.Writer,
    planned: *const interface_plan.Plan,
    member_initialization: Options.MemberInitialization,
) !void {
    try writeHeader(writer, planned.copyright);

    for (planned.enum_handle_aliases) |entry| switch (entry) {
        .@"enum" => |t| {
            try enum_emit.writeWithExtra(writer, arena, try enum_emit.fromInterface(arena, t), 0, planned.custom.extensionCode(t.zig_name));
            try writer.writeAll("\n");
        },
        .handle => |t| {
            try handle_gen.emit(writer, t);
            try writer.writeAll("\n");
        },
        .alias => |t| {
            try alias_gen.emit(writer, t);
            try writer.writeAll("\n");
        },
        .@"struct", .function => unreachable,
    };

    for (planned.struct_functions) |entry| switch (entry) {
        .@"struct" => |t| {
            try structure_gen.emit(writer, member_initialization, t);
            try writer.writeAll("\n");
        },
        .function => |t| {
            try function_gen.emit(writer, t);
            try writer.writeAll("\n");
        },
        .@"enum", .handle, .alias => unreachable,
    };

    try interface_gen.emit(writer, planned.interface_functions);
    try writer.writeAll("\n");
    try custom_code.writeRaw(writer, planned.custom.imports);
    try writer.writeAll("\n");
}

fn writeExtensionApi(
    arena: Allocator,
    io: Io,
    planned: *const plan.Plan,
    options: Options,
    templates: *const template_mod.Set,
) !void {
    try dispatch.render(arena, io, planned, options, templates);
}

fn writeHeader(writer: *Io.Writer, copyright: InterfaceJson.Description) !void {
    try writer.writeAll(stream_mod.bindgen_generated_header);
    for (copyright) |line| {
        try writer.print("// {s}\n", .{line});
    }
    try writer.writeAll("\n");
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const artifact_set = @import("../artifact_set.zig");
const benchmark = @import("../benchmark.zig");
const cache_mod = @import("../cache.zig");
const stream_mod = @import("../emit/stream.zig");
const InterfaceJson = @import("../input/InterfaceJson.zig");
const Api = @import("../model/Api.zig").Api;
const manifest_mod = @import("../manifest.zig");
const staging_mod = @import("../staging.zig");
const Options = @import("Options.zig");
const alias_gen = @import("alias.zig");
const custom_code = @import("custom.zig");
const dispatch = @import("dispatch.zig");
const enum_emit = @import("enum_emit.zig");
const function_gen = @import("function.zig");
const handle_gen = @import("handle.zig");
const interface_gen = @import("interface.zig");
const interface_plan = @import("interface_plan.zig");
const output = @import("output.zig");
const plan = @import("plan.zig");
const plan_build = @import("plan/build.zig");
const bindgen_plan_verify = @import("plan/verify.zig");
const structure_gen = @import("structure.zig");
const template_mod = @import("templates.zig");
const validate = @import("validate.zig");
