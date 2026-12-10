pub fn prepare(io: Io, builtins_dir: []const u8) ![]const u8 {
    Io.Dir.cwd().createDirPath(io, builtins_dir) catch |err| {
        std.log.err("Failed to create builtins directory `{s}`: {}", .{ builtins_dir, err });
        return err;
    };
    return builtins_dir;
}

pub fn render(
    arena: Allocator,
    io: Io,
    options: Options,
    builtin: *const plan.Builtin,
    planned: *const plan.Plan,
    templates: *const template_mod.Set,
    builtins_dir: []const u8,
) !void {
    try generateClass(arena, io, options, builtin, &planned.types, planned.builtins, templates, builtins_dir);
}

pub fn finish(
    arena: Allocator,
    io: Io,
    planned: *const plan.Plan,
    options: Options,
    builtins_dir: []const u8,
) !void {
    try builtin_traits.generate(arena, io, planned.builtins, builtins_dir);
    try writeAggregator(arena, io, options, planned.builtins, builtins_dir);
}

fn writeAggregator(
    arena: Allocator,
    io: Io,
    options: Options,
    builtins: []const plan.Builtin,
    builtins_dir: []const u8,
) !void {
    var entries: std.ArrayList(aggregator.Entry) = .empty;
    for (builtins) |builtin| {
        try entries.append(arena, .{ .file_name = builtin.file_name, .type_name = builtin.name });
    }
    aggregator.sortEntries(entries.items);

    const path = try std.fs.path.join(arena, &.{ builtins_dir, "builtins.zig" });
    const file = Io.Dir.cwd().createFile(io, path, .{}) catch |err| {
        std.log.err("Failed to create builtins aggregator `{s}`: {}", .{ path, err });
        return err;
    };
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(path, "builtins aggregator");

    const writer = stream.writer();
    try writer.writeAll(stream_mod.bindgen_generated_header);
    try writer.writeAll("pub const traits = @import(\"traits.zig\");\n");
    try aggregator.writeEntryAliases(writer, entries.items);
    const sections = (try custom_code.read(arena, io, options.custom_root, "builtins/builtins.zig", options.custom_cache)) orelse custom_code.Sections{};
    try custom_code.writeRaw(writer, sections.imports);
}

fn generateClass(
    arena: Allocator,
    io: Io,
    options: Options,
    builtin: *const plan.Builtin,
    types: *const type_pool.TypePool,
    builtins: []const plan.Builtin,
    templates: *const template_mod.Set,
    builtins_dir: []const u8,
) !void {
    const path = try class_path.builtinFile(arena, builtins_dir, builtin.file_name);
    const file = Io.Dir.cwd().createFile(io, path, .{}) catch |err| {
        std.log.err("Failed to create builtin file `{s}`: {}", .{ path, err });
        return err;
    };
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(path, "builtin file");

    try emitFile(stream.writer(), arena, io, options, builtin, types, builtins, templates);
}

fn emitFile(
    writer: *Io.Writer,
    arena: Allocator,
    io: Io,
    options: Options,
    builtin: *const plan.Builtin,
    types: *const type_pool.TypePool,
    builtins: []const plan.Builtin,
    templates: *const template_mod.Set,
) !void {
    try writer.writeAll(stream_mod.bindgen_generated_header);
    try docs.write(writer, arena, builtin.docs.brief, 0, "//!");
    try docs.write(writer, arena, builtin.docs.description, 0, "//!");
    if (builtin.docs.brief != null or builtin.docs.description != null) try writer.writeAll("\n");

    const relative_path = try class_path.customBuiltinPath(arena, builtin.file_name);
    const sections = (try custom_code.read(arena, io, options.custom_root, relative_path, options.custom_cache)) orelse custom_code.Sections{};

    try writeLayoutCheck(writer, builtin);
    try writer.writeAll("\n");

    try writeStruct(writer, arena, builtin, types, sections);

    var body_aw: Io.Writer.Allocating = .init(arena);
    const body = &body_aw.writer;
    try body.writeAll("\n");
    for (builtin.methods) |method| {
        if (method.is_vararg) {
            try writeVarargMethod(body, arena, builtin, method, types);
            continue;
        }
        try writeMethod(body, arena, builtin, method, types);
    }
    for (builtin.constructors) |constructor| {
        try writeConstructor(body, arena, builtin, constructor, types);
    }
    for (builtin.operators) |operator| {
        try writeOperator(body, arena, builtin, operator, types);
    }
    if (builtin.has_destructor) {
        try writeDestructor(body, arena, builtin.name);
    }

    try body_aw.writer.writeByte('\n');
    try text.writeIndented(writer, body_aw.writer.buffered(), 4);

    const active_templates = try templates.*.filtered(arena, .builtin, builtin.name, &.{});
    for (active_templates.list(.builtin)) |tmpl| {
        if (tmpl.kind != .artifact) continue;
        const rendered = try template_mod.render(arena, tmpl, .{
            .artifact = .builtin,
            .method = tmpl.method,
            .builtin_name = builtin.name,
            .dispatcher = "dispatcher",
        });
        try custom_code.writeIndented(writer, rendered, 4);
    }

    try custom_code.writeIndented(writer, sections.extensionCode(builtin.name), 4);
    for (sections.methods) |section| {
        try custom_code.writeIndented(writer, section.code, 4);
    }
    try writer.print("}};\n\ncomptime {{\n    checkTypeLayout({s});\n}}\n", .{builtin.name});

    if (sections.imports.len != 0) {
        try writer.writeAll("\n");
        try custom_code.writeRaw(writer, sections.imports);
    }

    try writeImports(writer, builtin, builtins);
}

fn writeLayoutCheck(writer: *Io.Writer, builtin: *const plan.Builtin) !void {
    try writer.writeAll("pub fn checkTypeLayout(comptime T: type) void {\n");
    try writer.print("    if (@sizeOf(T) != {d}) @compileError(std.fmt.comptimePrint(\"{s}: expected size {d}, found {{d}}\", .{{@sizeOf(T)}}));\n", .{ builtin.size.?, builtin.name, builtin.size.? });
    if (builtin.layout == null) {
        try writer.print("    if (@alignOf(T) != {d}) @compileError(std.fmt.comptimePrint(\"{s}: expected alignment {d}, found {{d}}\", .{{@alignOf(T)}}));\n", .{ builtin.alignment, builtin.name, builtin.alignment });
    } else {
        try writer.print("    if (@alignOf(T) != @alignOf({s})) @compileError(std.fmt.comptimePrint(\"{s}: expected alignment {{d}}, found {{d}}\", .{{@alignOf({s}), @alignOf(T)}}));\n", .{ builtin.name, builtin.name, builtin.name });
    }
    if (builtin.layout) |members| {
        for (members) |member| {
            try writer.print("    if (@offsetOf(T, \"{s}\") != {d}) @compileError(std.fmt.comptimePrint(\"{s}.{s}: expected offset {d}, found {{d}}\", .{{@offsetOf(T, \"{s}\")}}));\n", .{ member.name, member.offset, builtin.name, member.name, member.offset, member.name });
        }
    }
    try writer.writeAll("}\n");
}

fn writeStruct(
    writer: *Io.Writer,
    arena: Allocator,
    builtin: *const plan.Builtin,
    types: *const type_pool.TypePool,
    sections: custom_code.Sections,
) !void {
    try writer.print("pub const {s} = extern struct {{\n", .{builtin.name});
    try names.writeGodotClassName(writer, builtin.name);

    if (builtin.layout) |members| {
        for (members) |member| {
            if (member.doc) |doc| {
                try docs.write(writer, arena, doc, 4, "///");
            }
            try writer.writeAll("    ");
            try names.writeRawIdent(writer, member.name);
            try writer.writeAll(": ");
            try writer.writeAll(member.zigType(types));
            try writer.writeAll(",\n");
        }
    } else {
        try writer.print("    _opaque: [{d}]u8 align({d}),\n", .{ builtin.size.?, builtin.alignment });
    }

    for (builtin.enums) |class_enum| {
        try writer.writeAll("\n");
        const target = try enum_emit.zigTypeName(arena, class_enum.name);
        try enum_emit.writeWithExtra(
            writer,
            arena,
            try enum_emit.fromExtension(arena, class_enum.name, class_enum.is_bitfield, class_enum.values),
            4,
            sections.extensionCode(target),
        );
    }
}

fn writeVarargMethod(
    writer: *Io.Writer,
    arena: Allocator,
    builtin: *const plan.Builtin,
    method: plan.Method,
    types: *const type_pool.TypePool,
) !void {
    const fixed_count = method.arguments.len;

    try docs.write(writer, arena, method.description, 0, "///");
    try writer.writeAll("pub fn ");
    try common.writeMethod(writer, method.name);
    try writer.writeAll("(");
    if (!method.is_static) {
        try writer.writeAll("self: ");
        try writer.writeAll(if (method.is_const) "*const " else "*");
        try writer.writeAll(builtin.name);
        try writer.writeAll(", dispatcher: anytype");
    } else {
        try writer.writeAll("dispatcher: anytype");
    }
    for (method.arguments) |argument| {
        try writer.writeAll(", ");
        try names.writeArgName(writer, argument.name, 0);
        try writer.writeAll(": ");
        try writer.writeAll(argument.type_use.publicZig(types));
    }
    try writer.writeAll(", vargs: anytype) ");
    try writer.writeAll(method.returns.publicZig(types));
    try writer.writeAll(" {\n");

    if (!method.is_static) {
        try writer.writeAll("    var self_variant = Variant.borrow(dispatcher, ");
        try writer.writeAll(builtin.name);
        try writer.writeAll(", ");
        try writer.writeAll("self");
        try writer.writeAll(");\n");
    }

    if (fixed_count != 0) {
        try writer.print("    var fixed: [{d}]Variant = undefined;\n", .{fixed_count});
        for (method.arguments, 0..) |argument, index| {
            try writer.print("    fixed[{d}] = Variant.borrow(dispatcher, @TypeOf(", .{index});
            try names.writeArgName(writer, argument.name, 0);
            try writer.writeAll("), &");
            try names.writeArgName(writer, argument.name, 0);
            try writer.writeAll(");\n");
        }
        try writer.print("    var args: [{d} + vargs.len]*Variant = undefined;\n", .{fixed_count});
        for (0..fixed_count) |index| {
            try writer.print("    args[{d}] = &fixed[{d}];\n", .{ index, index });
        }
    } else {
        try writer.writeAll("    var args: [vargs.len]*Variant = undefined;\n");
    }

    try writer.writeAll("    inline for (0..vargs.len) |i| {\n");
    try writer.writeAll("        if (@TypeOf(vargs[i]) != Variant) @compileError(\"vargs: should only contain 'Variant' types.\");\n");
    try writer.print("        args[{d} + i] = @constCast(&vargs[i]);\n", .{fixed_count});
    try writer.writeAll("    }\n");

    if (method.vararg_return.? != .void) {
        try writer.writeAll("    var result: Variant = Variant.nil;\n");
    }
    try writer.writeAll("    var err: interface.CallError = undefined;\n");
    try writer.writeAll("    var method_name = StringName.fromComptimeLatin1(dispatcher, \"");
    try names.writeEscaped(writer, method.name);
    try writer.writeAll("\");\n");
    try writer.writeAll("    dispatcher.dispatch(.variant_call, .{\n");
    if (method.is_static) {
        try writer.writeAll("        null,\n");
    } else {
        try writer.writeAll("        @ptrCast(&self_variant),\n");
    }
    try writer.writeAll("        @ptrCast(&method_name),\n");
    try writer.writeAll("        @ptrCast(&args),\n");
    try writer.writeAll("        @intCast(args.len),\n");
    if (method.vararg_return.? == .void) {
        try writer.writeAll("        null,\n");
    } else {
        try writer.writeAll("        @ptrCast(&result),\n");
    }
    try writer.writeAll("        &err,\n");
    try writer.writeAll("    });\n");

    switch (method.vararg_return.?) {
        .void => {},
        .variant => try writer.writeAll("    return result;\n"),
        .callable => try writer.writeAll("    return result.asCallable();\n"),
    }
    try writer.writeAll("}\n\n");
}

fn writeMethod(
    writer: *Io.Writer,
    arena: Allocator,
    builtin: *const plan.Builtin,
    method: plan.Method,
    types: *const type_pool.TypePool,
) !void {
    const method_pascal = try names.pascal(arena, method.name);

    const has_options = method.has_options;
    if (has_options) {
        try writer.writeAll("pub const ");
        try writer.writeAll(method_pascal);
        try writer.writeAll("Options = struct {\n");
        for (method.arguments) |argument| {
            const default = argument.default orelse continue;
            try writer.writeAll("    ");
            try common.writeArgument(writer, argument.name);
            try writer.writeAll(": ");
            if (!default.inline_default) try writer.writeAll("?");
            try writer.writeAll(argument.type_use.publicZig(types));
            if (default.inline_default) {
                try writer.writeAll(" = ");

                try writer.writeAll(default.inline_zig.?);
            } else {
                try writer.writeAll(" = null");
            }
            try writer.writeAll(",\n");
        }
        try writer.writeAll("};\n\n");
    }

    try docs.write(writer, arena, method.description, 0, "///");
    try writer.writeAll("pub fn ");
    try common.writeMethod(writer, method.name);
    try writer.writeAll("(");
    if (!method.is_static) {
        try writer.writeAll("self: ");
        try writer.writeAll(if (method.is_const) "*const " else "*");
        try writer.writeAll(builtin.name);
        try writer.writeAll(", dispatcher: anytype");
    } else {
        try writer.writeAll("dispatcher: anytype");
    }
    for (method.arguments, 0..) |argument, index| {
        if (argument.default != null) continue;
        try writer.writeAll(", ");
        try names.writeArgName(writer, argument.name, index);
        try writer.writeAll(": ");
        try writer.writeAll(argument.type_use.publicZig(types));
    }
    if (has_options) {
        try writer.writeAll(", opt: ");
        try writer.writeAll(method_pascal);
        try writer.writeAll("Options");
    }
    try writer.writeAll(") ");
    try writer.writeAll(method.returns.publicZig(types));
    try writer.writeAll(" {\n");

    for (method.arguments) |argument| {
        const default = argument.default orelse continue;
        if (default.inline_default) continue;
        try writer.writeAll(if (default.needs_deinit) "    var " else "    const ");
        try names.writePrefixedIdent(writer, "actual_", argument.name);
        try writer.writeAll(" = opt.");
        try names.writeMemberIdent(writer, argument.name);
        try writer.writeAll(" orelse ");
        const parsed_default = try default_emit.writeBuiltinDefault(writer, types, default, argument.type_use);
        try writer.writeAll(";\n");
        if (!parsed_default) {
            diagnostics.warn(
                .default_not_reconstructed,
                .of(.builtin, builtin.name),
                "builtin {s}.{s}({s}): could not reconstruct default value `{s}` of type `{s}`; the generated default is omitted",
                .{ builtin.name, method.name, argument.name, default.value, argument.type },
            );
        }
        if (default.needs_deinit) {
            try writer.writeAll("    defer if (opt.");
            try names.writeMemberIdent(writer, argument.name);
            try writer.writeAll(" == null) ");
            try names.writePrefixedIdent(writer, "actual_", argument.name);
            try writer.writeAll(".deinit(dispatcher);\n");
        }
    }

    try writer.print("    var args: [{d}]interface.ConstTypePtr = undefined;\n", .{method.arguments.len});
    for (method.arguments, 0..) |argument, index| {
        const source = try argSource(arena, argument.name, argument.default, index);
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

    const resolved_return = types.resolved(method.returns.type_id);
    if (!resolved_return.ref.isVoid()) {
        if (method.returns.scalar) |scalar_value| {
            try abi_emit.writeResultSlot(writer, scalar_value, "    ");
        } else if (method.returns.is_enum) {
            if (method.returns.is_bitfield) {
                try abi_emit.writeBitfieldResultSlot(writer, method.returns.bitfield_bits, "    ");
            } else {
                try writer.writeAll("    var result: i64 = undefined;\n");
            }
        } else {
            try writer.writeAll("    var result: ");
            try writer.writeAll(method.returns.publicZig(types));
            try writer.writeAll(" = ");
            try result_init.writeResultInitializer(writer, method.returns.result_init, resolved_return.zig, "dispatcher");
            try writer.writeAll(";\n");
        }
    }

    try writer.print("    const {s}_binding = ", .{method.name});
    try writeLazyBuiltinMethod(
        writer,
        arena,
        builtin.name,
        method.name,
        method.hash,
        method.hash_compatibility,
    );
    try writer.writeAll(";\n");

    try writer.print("    {s}_binding(", .{method.name});
    if (method.is_static) {
        try writer.writeAll("null");
    } else {
        try writer.writeAll(if (method.is_const) "@as(interface.TypePtr, @ptrCast(@constCast(self)))" else "@as(interface.TypePtr, @ptrCast(self))");
    }
    try writer.writeAll(", @as([*c]const interface.ConstTypePtr, @ptrCast(&args)), ");
    if (resolved_return.ref.isVoid()) {
        try writer.writeAll("null");
    } else {
        try writer.writeAll("@as(interface.TypePtr, @ptrCast(&result))");
    }
    try writer.writeAll(", args.len);\n");
    if (!resolved_return.ref.isVoid()) {
        if (method.returns.scalar) |scalar_value| {
            try abi_emit.writeReturnSlot(writer, scalar_value, "    ");
        } else if (method.returns.is_enum) {
            if (method.returns.is_bitfield) {
                try abi_emit.writeBitfieldReturnSlot(writer, method.returns.bitfield_bits, "    ");
            } else {
                try writer.writeAll("    return @fromBackingInt(@intCast(result));\n");
            }
        } else {
            try writer.writeAll("    return result;\n");
        }
    }
    try writer.writeAll("}\n");
}

fn writeLazyBuiltinMethod(
    writer: *Io.Writer,
    arena: Allocator,
    builtin: []const u8,
    method_name: []const u8,
    method_hash: u32,
    hash_compatibility: []const u32,
) !void {
    try writer.writeAll("lazy.BuiltinMethod(.");
    try writer.writeAll(try names.variantTypeName(arena, builtin));
    try writer.writeAll(", \"");
    try names.writeEscaped(writer, method_name);
    try writer.print("\", {d}", .{method_hash});
    try writer.writeAll(", ");
    try writeCompatHashes(writer, hash_compatibility);
    try writer.writeAll(").get(dispatcher)");
}

fn writeCompatHashes(writer: *Io.Writer, hashes: []const u32) !void {
    try writer.writeAll("&.{");
    for (hashes, 0..) |hash, index| {
        if (index != 0) try writer.writeAll(", ");
        try writer.print("{d}", .{hash});
    }
    try writer.writeAll("}");
}

fn writeLazyConstructor(
    writer: *Io.Writer,
    arena: Allocator,
    builtin: []const u8,
    index: usize,
) !void {
    try writer.writeAll("lazy.Constructor(.");
    try writer.writeAll(try names.variantTypeName(arena, builtin));
    try writer.print(", {d}).get(dispatcher)", .{index});
}

fn writeLazyOperator(
    writer: *Io.Writer,
    arena: Allocator,
    builtin: []const u8,
    operator_name: []const u8,
    right_type: ?[]const u8,
) !void {
    try writer.writeAll("lazy.Operator(.");
    try writer.writeAll(try names.variantTypeName(arena, builtin));
    try writer.print(", .{s}, .", .{names.operatorTag(.{
        .name = operator_name,
        .right_type = right_type,
    })});
    if (right_type) |raw_right| {
        try writer.writeAll(try names.variantTypeName(arena, raw_right));
    } else {
        try writer.writeAll("nil");
    }
    try writer.writeAll(").get(dispatcher)");
}

fn writeLazyDestructor(writer: *Io.Writer, arena: Allocator, builtin: []const u8) !void {
    try writer.writeAll("lazy.Destructor(.");
    try writer.writeAll(try names.variantTypeName(arena, builtin));
    try writer.writeAll(").get(dispatcher)");
}

fn writeConstructor(
    writer: *Io.Writer,
    arena: Allocator,
    builtin: *const plan.Builtin,
    constructor: plan.Constructor,
    types: *const type_pool.TypePool,
) !void {
    const name = try names.constructorName(arena, constructor);
    try docs.write(writer, arena, constructor.description, 0, "///");
    try writer.writeAll("pub fn ");
    try writer.writeAll(name);
    try writer.writeAll("(dispatcher: anytype");
    for (constructor.arguments, 0..) |argument, index| {
        try writer.writeAll(", ");
        try names.writeArgName(writer, argument.name, index);
        try writer.writeAll(": ");
        try writer.writeAll(argument.type_use.publicZig(types));
    }
    try writer.print(") {s} {{\n", .{builtin.name});
    try writer.print("    var args: [{d}]interface.ConstTypePtr = undefined;\n", .{constructor.arguments.len});
    for (constructor.arguments, 0..) |argument, index| {
        const source = try argSource(arena, argument.name, null, index);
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
    try writer.print("    var result: {s} = undefined;\n", .{builtin.name});
    try writer.print("    const {s}_ptr = ", .{name});
    try writeLazyConstructor(writer, arena, builtin.name, constructor.index);
    try writer.writeAll(";\n");
    try writer.print("    {s}_ptr(@as(interface.UninitializedTypePtr, @ptrCast(&result)), @as([*c]const interface.ConstTypePtr, @ptrCast(&args)));\n", .{name});
    try writer.writeAll("    return result;\n}\n");
}

fn writeOperator(
    writer: *Io.Writer,
    arena: Allocator,
    builtin: *const plan.Builtin,
    operator: plan.Operator,
    types: *const type_pool.TypePool,
) !void {
    const name = try names.operatorName(arena, operator);
    try docs.write(writer, arena, operator.description, 0, "///");
    try writer.writeAll("pub fn ");
    try writer.writeAll(name);
    try writer.writeAll("(self: *const ");
    try writer.writeAll(builtin.name);
    try writer.writeAll(", dispatcher: anytype");
    const right_scalar = if (operator.right) |right| right.scalar else null;
    if (operator.right) |right| {
        try writer.writeAll(", rhs: *const ");
        try writer.writeAll(right.publicZig(types));
    }
    try writer.writeAll(") ");
    try writer.writeAll(operator.returns.publicZig(types));
    try writer.writeAll(" {\n");
    var has_rhs_slot = false;
    if (right_scalar) |scalar_value| {
        has_rhs_slot = try abi_emit.writeConvertedSlot(writer, scalar_value, "rhs_slot", "    ", "rhs.*");
    }
    if (operator.returns.scalar) |scalar_value| {
        try abi_emit.writeResultSlot(writer, scalar_value, "    ");
    } else {
        try writer.writeAll("    var result: ");
        try writer.writeAll(operator.returns.publicZig(types));
        try writer.writeAll(" = ");
        try result_init.writeResultInitializer(
            writer,
            operator.returns.result_init,
            types.resolved(operator.returns.type_id).zig,
            "dispatcher",
        );
        try writer.writeAll(";\n");
    }
    try writer.print("    const {s}_ptr = ", .{name});
    try writeLazyOperator(writer, arena, builtin.name, operator.name, operator.right_type);
    try writer.writeAll(";\n");
    try writer.print("    {s}_ptr(@as(interface.ConstTypePtr, @ptrCast(self)), ", .{name});
    if (operator.right != null) {
        if (has_rhs_slot) {
            try writer.writeAll("@as(interface.ConstTypePtr, @ptrCast(&rhs_slot))");
        } else {
            try writer.writeAll("@as(interface.ConstTypePtr, @ptrCast(rhs))");
        }
    } else {
        try writer.writeAll("null");
    }
    try writer.writeAll(", @as(interface.TypePtr, @ptrCast(&result)));\n");
    if (operator.returns.scalar) |scalar_value| {
        try abi_emit.writeReturnSlot(writer, scalar_value, "    ");
    } else {
        try writer.writeAll("    return result;\n");
    }
    try writer.writeAll("}\n");
}

fn argSource(
    arena: Allocator,
    argument: []const u8,
    default: ?plan.Default,
    index: usize,
) ![]const u8 {
    var buf: [200]u8 = undefined;
    var fixed: Io.Writer = .fixed(&buf);
    if (default) |decision| {
        if (decision.inline_default) {
            try fixed.writeAll("opt.");
            try names.writeMemberIdent(&fixed, argument);
        } else {
            try names.writePrefixedIdent(&fixed, "actual_", argument);
        }
    } else {
        try names.writeArgName(&fixed, argument, index);
    }
    return arena.dupe(u8, fixed.buffered());
}

fn writeDestructor(writer: *Io.Writer, arena: Allocator, class_name: []const u8) !void {
    try writer.writeAll("pub fn deinit(self: *");
    try writer.writeAll(class_name);
    try writer.writeAll(", dispatcher: anytype) void {\n");
    try writer.writeAll("    const deinit_ptr = ");
    try writeLazyDestructor(writer, arena, class_name);
    try writer.writeAll(";\n");
    try writer.writeAll("    deinit_ptr(@as(interface.TypePtr, @ptrCast(self)));\n");
    try writer.writeAll("}\n");
}

fn writeImports(
    writer: *Io.Writer,
    builtin: *const plan.Builtin,
    builtins: []const plan.Builtin,
) !void {
    try writer.writeAll("const std = @import(\"std\");\n");
    try writer.writeAll("const interface = @import(\"../interface.zig\");\n");
    if (builtin.imports.lazy) try writer.writeAll("const lazy = @import(\"../lazy.zig\");\n");
    if (builtin.imports.classes) try writer.writeAll("const classes = @import(\"../classes/classes.zig\");\n");
    if (builtin.imports.enums) try writer.writeAll("const enums = @import(\"../enums.zig\");\n");
    if (builtin.imports.native) try writer.writeAll("const native = @import(\"../native.zig\");\n");
    for (builtins) |other| {
        if (std.mem.eql(u8, other.name, builtin.name)) continue;
        try writer.print("const {s} = @import(\"{s}.zig\").{s};\n", .{ other.name, other.file_name, other.name });
    }
}

test "lazy builtin lookups keep probe arguments and compatibility hashes" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var method_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer method_aw.deinit();
    try writeLazyBuiltinMethod(&method_aw.writer, arena, "AABB", "abs", 1576868580, &.{ 3380005890, 41 });
    try std.testing.expectEqualStrings(
        "lazy.BuiltinMethod(.aabb, \"abs\", 1576868580, &.{3380005890, 41}).get(dispatcher)",
        method_aw.writer.buffered(),
    );

    var plain_method_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer plain_method_aw.deinit();
    try writeLazyBuiltinMethod(&plain_method_aw.writer, arena, "AABB", "get_center", 7, &.{});
    try std.testing.expectEqualStrings(
        "lazy.BuiltinMethod(.aabb, \"get_center\", 7, &.{}).get(dispatcher)",
        plain_method_aw.writer.buffered(),
    );

    var constructor_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer constructor_aw.deinit();
    try writeLazyConstructor(&constructor_aw.writer, arena, "AABB", 2);
    try std.testing.expectEqualStrings("lazy.Constructor(.aabb, 2).get(dispatcher)", constructor_aw.writer.buffered());

    var operator_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer operator_aw.deinit();
    try writeLazyOperator(&operator_aw.writer, arena, "AABB", "==", "AABB");
    try std.testing.expectEqualStrings("lazy.Operator(.aabb, .equal, .aabb).get(dispatcher)", operator_aw.writer.buffered());

    var unary_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer unary_aw.deinit();
    try writeLazyOperator(&unary_aw.writer, arena, "AABB", "not", null);
    try std.testing.expectEqualStrings("lazy.Operator(.aabb, .not, .nil).get(dispatcher)", unary_aw.writer.buffered());

    var variant_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer variant_aw.deinit();
    try writeLazyOperator(&variant_aw.writer, arena, "AABB", "==", "Variant");
    try std.testing.expectEqualStrings("lazy.Operator(.aabb, .equal, .variant_max).get(dispatcher)", variant_aw.writer.buffered());

    var destructor_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer destructor_aw.deinit();
    try writeLazyDestructor(&destructor_aw.writer, arena, "Array");
    try std.testing.expectEqualStrings("lazy.Destructor(.array).get(dispatcher)", destructor_aw.writer.buffered());
}

test "lazy import is emitted only for builtins that probe" {
    const no_probes = testBuiltin("Variant");
    try std.testing.expect(!plan_imports.builtinUsesLazy(
        no_probes.has_destructor,
        no_probes.constructors.len,
        no_probes.operators.len,
        no_probes.methods,
    ));

    var vararg_only = testBuiltin("Callable");
    vararg_only.methods = &.{testMethod(.{ .name = "call", .is_vararg = true })};
    try std.testing.expect(!plan_imports.builtinUsesLazy(
        vararg_only.has_destructor,
        vararg_only.constructors.len,
        vararg_only.operators.len,
        vararg_only.methods,
    ));

    var with_method = testBuiltin("AABB");
    with_method.methods = &.{testMethod(.{ .name = "abs" })};
    try std.testing.expect(plan_imports.builtinUsesLazy(
        with_method.has_destructor,
        with_method.constructors.len,
        with_method.operators.len,
        with_method.methods,
    ));

    var managed = testBuiltin("Array");
    managed.has_destructor = true;
    try std.testing.expect(plan_imports.builtinUsesLazy(
        managed.has_destructor,
        managed.constructors.len,
        managed.operators.len,
        managed.methods,
    ));

    var with_constructor = testBuiltin("Vector2");
    with_constructor.constructors = &.{.{ .index = 0, .arguments = &.{} }};
    try std.testing.expect(plan_imports.builtinUsesLazy(
        with_constructor.has_destructor,
        with_constructor.constructors.len,
        with_constructor.operators.len,
        with_constructor.methods,
    ));

    var with_operator = testBuiltin("String");
    with_operator.operators = &.{.{
        .name = "==",
        .right_type = "String",
        .returns = .{ .type_id = @fromBackingInt(0) },
    }};
    try std.testing.expect(plan_imports.builtinUsesLazy(
        with_operator.has_destructor,
        with_operator.constructors.len,
        with_operator.operators.len,
        with_operator.methods,
    ));

    const no_siblings: []const plan.Builtin = &.{};

    var with_lazy_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer with_lazy_aw.deinit();
    var with_lazy = testBuiltin("AABB");
    with_lazy.imports.lazy = true;
    try writeImports(&with_lazy_aw.writer, &with_lazy, no_siblings);
    try std.testing.expect(std.mem.indexOf(
        u8,
        with_lazy_aw.writer.buffered(),
        "const lazy = @import(\"../lazy.zig\");\n",
    ) != null);

    var no_lazy_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer no_lazy_aw.deinit();
    const no_lazy = testBuiltin("Variant");
    try writeImports(&no_lazy_aw.writer, &no_lazy, no_siblings);
    try std.testing.expect(std.mem.indexOf(u8, no_lazy_aw.writer.buffered(), "const lazy =") == null);
}

test "planned import facts select the generated imports" {
    var builtin = testBuiltin("AABB");
    builtin.imports = .{ .classes = true, .enums = true, .native = true };

    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeImports(&aw.writer, &builtin, &.{});
    try std.testing.expect(std.mem.indexOf(
        u8,
        aw.writer.buffered(),
        "const classes = @import(\"../classes/classes.zig\");\n",
    ) != null);
    try std.testing.expect(std.mem.indexOf(
        u8,
        aw.writer.buffered(),
        "const enums = @import(\"../enums.zig\");\n",
    ) != null);
    try std.testing.expect(std.mem.indexOf(
        u8,
        aw.writer.buffered(),
        "const native = @import(\"../native.zig\");\n",
    ) != null);
}

test "sibling imports skip the file's own type" {
    const self = testBuiltin("AABB");
    var vector_three = testBuiltin("Vector3");
    vector_three.file_name = "vector3";
    const siblings = [_]plan.Builtin{
        testBuiltin("AABB"),
        vector_three,
    };

    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeImports(&aw.writer, &self, &siblings);
    try std.testing.expect(std.mem.indexOf(
        u8,
        aw.writer.buffered(),
        "const Vector3 = @import(\"vector3.zig\").Vector3;\n",
    ) != null);
    try std.testing.expect(std.mem.indexOf(
        u8,
        aw.writer.buffered(),
        "const AABB = @import(\"aabb.zig\").AABB;\n",
    ) == null);
}

fn testBuiltin(name: []const u8) plan.Builtin {
    return .{
        .name = name,
        .size = 0,
        .alignment = 0,
    };
}

fn testMethod(fields: struct {
    name: []const u8,
    is_vararg: bool = false,
}) plan.Method {
    return .{
        .name = fields.name,
        .is_vararg = fields.is_vararg,
        .arguments = &.{},
        .returns = .{ .type_id = @fromBackingInt(0) },
        .has_options = false,
    };
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const diagnostics = @import("../diagnostics.zig");
const aggregator = @import("../emit/aggregator.zig");
const docs = @import("../emit/docs.zig");
const stream_mod = @import("../emit/stream.zig");
const text = @import("../emit/text.zig");
const class_path = @import("../model/class_path.zig");
const names = @import("../model/names.zig");
const type_pool = @import("../model/types/pool.zig");
const Options = @import("Options.zig");
const abi_emit = @import("abi_emit.zig");
const common = @import("common.zig");
const custom_code = @import("custom.zig");
const default_emit = @import("default_emit.zig");
const enum_emit = @import("enum_emit.zig");
const plan = @import("plan.zig");
const plan_imports = @import("plan/imports.zig");
const result_init = @import("result_init.zig");
const template_mod = @import("templates.zig");
const builtin_traits = @import("traits.zig");
