pub fn generate(
    arena: Allocator,
    io: Io,
    planned: *const plan.Plan,
    options: Options,
) !void {
    try emit_utility.generate(
        @This(),
        Options,
        arena,
        io,
        &planned.types,
        planned.utility_functions,
        options,
        "codegen utility",
    );
}

pub fn writeCategory(
    arena: Allocator,
    io: Io,
    types: *const TypePool,
    utility_functions: []const plan.UtilityFunction,
    options: Options,
    category: plan.UtilityCategory,
) !void {
    const relative_path = try class_path.utilityFile(arena, category.file_name);
    const custom = (try custom_code.read(arena, io, options.custom_root, relative_path, options.custom_cache)) orelse custom_code.Sections{};
    const full_path = try std.fs.path.join(arena, &.{ options.output_dir, relative_path });
    const file = Io.Dir.cwd().createFile(io, full_path, .{}) catch |err| {
        std.log.err("Failed to create codegen utility file `{s}`: {}", .{ full_path, err });
        return err;
    };
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(full_path, "codegen utility file");
    const writer = stream.writer();

    try writer.writeAll(stream_mod.codegen_generated_header);

    var has_varargs = false;
    for (utility_functions) |function| {
        if (!std.mem.eql(u8, function.category, category.name)) continue;
        const generated_name = try names.camel(arena, function.name);
        if (custom.replacementIndex(generated_name)) |index| {
            try custom_code.writeRaw(writer, custom.replacements[index].code);
            try writer.writeAll("\n");
        } else {
            try writeFunction(writer, arena, types, function);
            if (function.is_vararg) has_varargs = true;
        }
    }

    for (custom.methods) |section| {
        try custom_code.writeRaw(writer, section.code);
        try writer.writeAll("\n");
    }

    try writer.print("const bindings = @import(\"{s}\");\n", .{options.bindings_module});
    try writer.writeAll("const dispatcher = @import(\"../dispatcher.zig\");\n");
    try writer.writeAll("const builtins = @import(\"../builtins/builtins.zig\");\n");
    try writer.writeAll("const classes = @import(\"../classes/classes.zig\");\n");
    try writer.writeAll("const enums = @import(\"../enums.zig\");\n");
    try writer.writeAll("const native = @import(\"../native.zig\");\n");
    try writer.writeAll("const std = @import(\"std\");\n");
    if (has_varargs) try writer.writeAll("const variant_args = @import(\"../variant_args.zig\");\n");
    try custom_code.writeRaw(writer, custom.imports);
}

pub fn writeAggregator(
    arena: Allocator,
    io: Io,
    options: Options,
    categories: []const plan.UtilityCategory,
) !void {
    try emit_utility.writeAggregator(arena, io, options.output_dir, categories, .{
        .header = stream_mod.codegen_generated_header,
        .create_label = "codegen utility aggregator",
        .flush_label = "codegen utility aggregator",
    }, "");
}

fn writeFunction(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    function: plan.UtilityFunction,
) !void {
    try docs.write(writer, arena, function.description, 0, "///");
    try writer.writeAll("pub inline fn ");
    try names.writeFunc(writer, function.name);
    try writer.writeAll("(");
    for (function.arguments, 0..) |argument, index| {
        if (index != 0) try writer.writeAll(", ");
        try names.writeArgName(writer, argument.name, index);
        try writer.writeAll(": ");
        try writePublicType(writer, types, argument.type_use);
    }
    if (function.is_vararg) {
        if (function.arguments.len != 0) try writer.writeAll(", ");
        try writer.writeAll("vargs: anytype");
    }
    try writer.writeAll(") ");

    const resolved_return = types.resolved(function.returns.type_id);
    try writePublicType(writer, types, function.returns);
    try writer.writeAll(" {\n");

    if (function.is_vararg) {
        try writer.writeAll("    var encoded_vargs = variant_args.varArgs(vargs);\n");
        try writer.writeAll("    defer encoded_vargs.deinit();\n\n");
        try writer.writeAll("    var binding_vargs: [vargs.len]bindings.builtins.Variant = undefined;\n");
        try writer.writeAll("    inline for (encoded_vargs.get(), 0..) |value, i| {\n");
        try writer.writeAll("        binding_vargs[i] = value.toBinding();\n");
        try writer.writeAll("    }\n");
    }

    if (resolved_return.ref.isVoid()) {
        try writer.writeAll("    ");
    } else {
        try writer.writeAll("    const result = ");
    }
    try writer.writeAll("bindings.utility.");
    try names.writeFile(writer, function.category);
    try writer.writeAll(".");
    try names.writeFunc(writer, function.name);
    try writer.writeAll("(dispatcher.default()");
    for (function.arguments, 0..) |argument, index| {
        try writer.writeAll(", ");
        try type_mapping.writeArg(
            writer,
            types.resolved(argument.type_use.type_id),
            try names.argName(arena, argument.name, index),
        );
    }
    if (function.is_vararg) try writer.writeAll(", binding_vargs");
    try writer.writeAll(");\n");

    if (!resolved_return.ref.isVoid()) {
        try writer.writeAll("    return ");
        try type_mapping.writeReturn(writer, resolved_return, "result");
        try writer.writeAll(";\n");
    }
    try writer.writeAll("}\n\n");
}

fn writePublicType(writer: *Io.Writer, types: *const TypePool, type_use: plan.TypeUse) !void {
    if (type_use.scalar) |scalar_value| return writer.writeAll(scalar_value.public_type);
    try writer.writeAll(types.resolved(type_use.type_id).zig);
}

test "planned utility functions render without schema access" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var types: TypePool = .init(arena);

    const float_type: plan.TypeUse = .{
        .type_id = try types.intern(.{ .ref = .floatValue, .zig = "f64" }),
        .scalar = .{ .slot = .float64, .public_type = "f64" },
    };
    const arguments = [_]plan.UtilityArgument{.{
        .name = "p_angle_rad",
        .type_use = float_type,
    }};
    const function: plan.UtilityFunction = .{
        .name = "sin",
        .category = "math",
        .hash = 2140049587,
        .arguments = &arguments,
        .returns = float_type,
    };

    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeFunction(&aw.writer, arena, &types, function);
    try std.testing.expectEqualStrings(
        "pub inline fn sin(p_angle_rad: f64) f64 {\n" ++
            "    const result = bindings.utility.math.sin(dispatcher.default(), p_angle_rad);\n" ++
            "    return result;\n" ++
            "}\n\n",
        aw.writer.buffered(),
    );
}

test "planned vararg utility functions encode through variant_args" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var types: TypePool = .init(arena);

    const void_id = try types.intern(.{ .ref = .void, .zig = "void" });
    const function: plan.UtilityFunction = .{
        .name = "print",
        .category = "general",
        .is_vararg = true,
        .arguments = &.{},
        .returns = .{ .type_id = void_id },
    };

    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeFunction(&aw.writer, arena, &types, function);
    try std.testing.expectEqualStrings(
        "pub inline fn print(vargs: anytype) void {\n" ++
            "    var encoded_vargs = variant_args.varArgs(vargs);\n" ++
            "    defer encoded_vargs.deinit();\n\n" ++
            "    var binding_vargs: [vargs.len]bindings.builtins.Variant = undefined;\n" ++
            "    inline for (encoded_vargs.get(), 0..) |value, i| {\n" ++
            "        binding_vargs[i] = value.toBinding();\n" ++
            "    }\n" ++
            "    bindings.utility.general.print(dispatcher.default(), binding_vargs);\n" ++
            "}\n\n",
        aw.writer.buffered(),
    );
}

test "utility files import variant_args only when a vararg function renders" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;

    var types: TypePool = .init(arena);
    const void_id = try types.intern(.{ .ref = .void, .zig = "void" });
    const functions = [_]plan.UtilityFunction{
        .{
            .name = "print",
            .category = "test_vararg_category",
            .category_file = "test_vararg_category",
            .is_vararg = true,
            .arguments = &.{},
            .returns = .{ .type_id = void_id },
        },
        .{
            .name = "now",
            .category = "test_plain_category",
            .category_file = "test_plain_category",
            .arguments = &.{},
            .returns = .{ .type_id = void_id },
        },
    };
    const planned: plan.Plan = .{
        .types = types,
        .declarations = &.{},
        .builtins = &.{},
        .classes = &.{},
        .globals = .{ .constants = &.{}, .enums = &.{} },
        .native_structures = &.{},
        .singletons = &.{},
        .utility_functions = &functions,
    };

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const output_dir = try std.fmt.allocPrint(arena, ".zig-cache/tmp/{s}/out", .{&tmp.sub_path});
    const options: Options = .{
        .api = .{ .extension_api_json = "extension_api.json" },
        .output_dir = output_dir,
    };

    try Io.Dir.cwd().createDirPath(io, try std.fs.path.join(arena, &.{ output_dir, "utility" }));
    try writeCategory(arena, io, &planned.types, planned.utility_functions, options, .{
        .name = "test_vararg_category",
        .file_name = "test_vararg_category",
    });
    try writeCategory(arena, io, &planned.types, planned.utility_functions, options, .{
        .name = "test_plain_category",
        .file_name = "test_plain_category",
    });

    const vararg_output = try readRendered(arena, io, output_dir, "utility/test_vararg_category.zig");
    try std.testing.expect(std.mem.indexOf(
        u8,
        vararg_output,
        "const variant_args = @import(\"../variant_args.zig\");\n",
    ) != null);
    try std.testing.expect(std.mem.indexOf(
        u8,
        vararg_output,
        "    var encoded_vargs = variant_args.varArgs(vargs);\n",
    ) != null);

    const plain_output = try readRendered(arena, io, output_dir, "utility/test_plain_category.zig");
    try std.testing.expect(std.mem.indexOf(u8, plain_output, "variant_args") == null);
}

fn readRendered(arena: Allocator, io: Io, dir_path: []const u8, file_path: []const u8) ![]const u8 {
    const path = try std.fs.path.join(arena, &.{ dir_path, file_path });
    return Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited);
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const docs = @import("../emit/docs.zig");
const stream_mod = @import("../emit/stream.zig");
const emit_utility = @import("../emit/utility.zig");
const class_path = @import("../model/class_path.zig");
const names = @import("../model/names.zig");
const type_pool = @import("../model/types/pool.zig");
const TypePool = type_pool.TypePool;
const Options = @import("Options.zig");
const custom_code = @import("custom.zig");
const plan = @import("plan.zig");
const type_mapping = @import("type_mapping.zig");
