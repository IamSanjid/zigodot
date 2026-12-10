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
        "utility",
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
    const full_path = try std.fs.path.join(arena, &.{ options.output_dir, relative_path });
    const file = Io.Dir.cwd().createFile(io, full_path, .{}) catch |err| {
        std.log.err("Failed to create utility file `{s}`: {}", .{ full_path, err });
        return err;
    };
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(full_path, "utility file");
    const writer = stream.writer();

    try writer.writeAll(stream_mod.bindgen_generated_header);
    for (utility_functions) |function| {
        if (!std.mem.eql(u8, function.category, category.name)) continue;
        try writeFunction(writer, arena, types, function);
    }

    const sections = (try custom_code.read(arena, io, options.custom_root, relative_path, options.custom_cache)) orelse custom_code.Sections{};
    try custom_code.writeRaw(writer, sections.imports);
    try writer.writeAll("\nconst builtins = @import(\"../builtins/builtins.zig\");\n");
    try writer.writeAll("const classes = @import(\"../classes/classes.zig\");\n");
    try writer.writeAll("const interface = @import(\"../interface.zig\");\n");
    try writer.writeAll("const lazy = @import(\"../lazy.zig\");\n");
    try writer.writeAll("const enums = @import(\"../enums.zig\");\n");
}

pub fn writeAggregator(
    arena: Allocator,
    io: Io,
    options: Options,
    categories: []const plan.UtilityCategory,
) !void {
    const sections = (try custom_code.read(arena, io, options.custom_root, class_path.utilityAggregatorFile, options.custom_cache)) orelse custom_code.Sections{};
    try emit_utility.writeAggregator(arena, io, options.output_dir, categories, .{
        .header = stream_mod.bindgen_generated_header,
        .create_label = "utility aggregator",
        .flush_label = "utility aggregator",
    }, sections.imports);
}

fn writeFunction(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    function: plan.UtilityFunction,
) !void {
    try docs.write(writer, arena, function.description, 0, "///");
    try writer.writeAll("pub fn ");
    try common.writeFunc(writer, function.name);
    try writer.writeAll("(dispatcher: anytype");
    for (function.arguments) |argument| {
        try writer.writeAll(", ");
        try names.writeArgName(writer, argument.name, 0);
        try writer.writeAll(": ");
        try writePublicType(writer, types, argument.type_use);
    }
    if (function.is_vararg) try writer.writeAll(", vargs: anytype");
    try writer.writeAll(") ");
    try writePublicType(writer, types, function.returns);
    try writer.writeAll(" {\n");

    try writer.print("    var args: [{d}", .{function.arguments.len});
    if (function.is_vararg) try writer.writeAll(" + vargs.len");
    try writer.writeAll("]interface.ConstTypePtr = undefined;\n");

    for (function.arguments, 0..) |argument, index| {
        const source = try names.argName(arena, argument.name, 0);
        if (argument.type_use.is_enum) {
            if (argument.type_use.is_bitfield) {
                try abi_emit.writeBitfieldArgSlot(writer, argument.type_use.bitfield_bits, index, "    ", source);
            } else {
                try writer.print("    const arg{d}_slot: i64 = @backingInt({s});\n", .{ index, source });
            }
            try writer.print("    args[{d}] = @ptrCast(&arg{d}_slot);\n", .{ index, index });
        } else if (argument.type_use.scalar) |scalar_value| {
            try abi_emit.writeArgSlot(writer, scalar_value, index, "    ", source);
        } else {
            try writer.print("    args[{d}] = @ptrCast(&{s});\n", .{ index, source });
        }
    }

    if (function.is_vararg) {
        try writer.writeAll("    inline for (0..vargs.len) |i| {\n");
        try writer.writeAll("        if (@TypeOf(vargs[i]) != builtins.Variant) @compileError(\"vargs: should only contain 'Variant' types.\");\n");
        try writer.print("        args[{d} + i] = @ptrCast(&vargs[i]);\n", .{function.arguments.len});
        try writer.writeAll("    }\n");
    }

    const resolved_return = types.resolved(function.returns.type_id);
    if (!resolved_return.ref.isVoid()) {
        if (function.returns.is_enum) {
            if (function.returns.is_bitfield) {
                try abi_emit.writeBitfieldResultSlot(writer, function.returns.bitfield_bits, "    ");
            } else {
                try writer.writeAll("    var result: i64 = undefined;\n");
            }
        } else if (function.returns.scalar) |scalar_value| {
            try abi_emit.writeResultSlot(writer, scalar_value, "    ");
        } else {
            try writer.writeAll("    var result: ");
            try writer.writeAll(resolved_return.zig);
            try writer.writeAll(" = ");
            try result_init.writeResultInitializer(
                writer,
                function.returns.result_init,
                resolved_return.zig,
                "dispatcher",
            );
            try writer.writeAll(";\n");
        }
    }

    try writer.writeAll("    const utility_bind = lazy.UtilityFunction(\"");
    try names.writeEscaped(writer, function.name);
    try writer.print("\", {d}, &.{{", .{function.hash});
    for (function.hash_compatibility, 0..) |hash, index| {
        if (index != 0) try writer.writeAll(", ");
        try writer.print("{d}", .{hash});
    }
    try writer.writeAll("}).get(dispatcher);\n");

    try writer.writeAll("    utility_bind(");
    if (resolved_return.ref.isVoid()) {
        try writer.writeAll("null");
    } else {
        try writer.writeAll("@ptrCast(&result)");
    }
    try writer.writeAll(", @ptrCast(&args), @intCast(args.len));\n");

    if (function.returns.scalar) |scalar_value| {
        try abi_emit.writeReturnSlot(writer, scalar_value, "    ");
    } else switch (resolved_return.ref) {
        .void => {},
        .enum_ref => |info| {
            if (info.bitfield) {
                try abi_emit.writeBitfieldReturnSlot(writer, info.bitfield_bits, "    ");
            } else {
                try writer.writeAll("    return @fromBackingInt(@intCast(result));\n");
            }
        },
        else => try writer.writeAll("    return result;\n"),
    }
    try writer.writeAll("}\n");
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
        .name = "p_angle",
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
        "pub fn sin(dispatcher: anytype, p_angle: f64) f64 {\n" ++
            "    var args: [1]interface.ConstTypePtr = undefined;\n" ++
            "    args[0] = @ptrCast(&p_angle);\n" ++
            "    var result: f64 = undefined;\n" ++
            "    const utility_bind = lazy.UtilityFunction(\"sin\", 2140049587, &.{}).get(dispatcher);\n" ++
            "    utility_bind(@ptrCast(&result), @ptrCast(&args), @intCast(args.len));\n" ++
            "    return result;\n" ++
            "}\n",
        aw.writer.buffered(),
    );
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
const abi_emit = @import("abi_emit.zig");
const common = @import("common.zig");
const custom_code = @import("custom.zig");
const plan = @import("plan.zig");
const result_init = @import("result_init.zig");
