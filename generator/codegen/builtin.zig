pub fn prepare(io: Io, generated_dir: []const u8) ![]const u8 {
    Io.Dir.cwd().createDirPath(io, generated_dir) catch |err| {
        std.log.err("Failed to create generated builtins directory `{s}`: {}", .{ generated_dir, err });
        return err;
    };
    return generated_dir;
}

pub fn render(
    arena: Allocator,
    io: Io,
    options: Options,
    builtin: *const plan.Builtin,
    planned: *const plan.Plan,
    templates: *const template_mod.Set,
    generated_dir: []const u8,
) !void {
    try emitBuiltin(arena, io, builtin, &planned.types, options, templates, generated_dir);
}

fn emitBuiltin(
    arena: Allocator,
    io: Io,
    builtin: *const plan.Builtin,
    types: *const type_pool.TypePool,
    options: Options,
    templates: *const template_mod.Set,
    generated_dir: []const u8,
) !void {
    const active_templates = try templates.*.filtered(arena, .builtin, builtin.name, &.{});
    const custom_relative = try class_path.customBuiltinPath(arena, builtin.file_name);
    const custom_sections = (try custom_code.read(arena, io, options.custom_root, custom_relative, options.custom_cache)) orelse custom_code.Sections{};
    const binding_builtin = try std.fmt.allocPrint(arena, "builtins.{s}", .{builtin.name});
    const path = try class_path.builtinFile(arena, generated_dir, builtin.file_name);
    const file = Io.Dir.cwd().createFile(io, path, .{}) catch |err| {
        std.log.err("Failed to create generated builtin `{s}`: {}", .{ path, err });
        return err;
    };
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(path, "generated builtin");
    const writer = stream.writer();

    try writer.writeAll(stream_mod.codegen_generated_header);
    try docs.write(writer, arena, builtin.docs.brief, 0, "//!");
    try docs.write(writer, arena, builtin.docs.description, 0, "//!");
    if (builtin.docs.brief != null or builtin.docs.description != null) try writer.writeAll("\n");

    const top_level = builtin.top_level;
    const self_type = builtin.self_type;

    if (!top_level) {
        try writeStruct(writer, arena, builtin, types, options);
        try writer.writeAll("\n");
    }

    for (builtin.enums) |class_enum| {
        try writer.writeAll("\n    pub const ");
        try names.writeTypeName(writer, class_enum.name);
        try writer.writeAll(" = ");
        try type_mapping.writeBindingBuiltinPath(writer, builtin.name);
        try writer.writeAll(".");
        try names.writeTypeName(writer, class_enum.name);
        try writer.writeAll(";\n");
    }

    var emitted_code_names: std.ArrayList([]const u8) = .empty;
    var emitted_static: std.ArrayList(bool) = .empty;

    for (builtin.methods) |method| {
        try writer.writeAll("\n");
        if (method.is_vararg) {
            try writeVarargMethod(
                writer,
                arena,
                builtin,
                types,
                method,
                &custom_sections,
                &active_templates,
                binding_builtin,
            );
        } else {
            try writeMethod(
                writer,
                arena,
                builtin,
                types,
                method,
                &custom_sections,
                &active_templates,
                binding_builtin,
            );
        }
        try emitted_code_names.append(arena, try names.camel(arena, method.name));
        try emitted_static.append(arena, method.is_static);
    }
    for (builtin.constructors) |constructor| {
        try writer.writeAll("\n");
        try writeConstructor(writer, arena, builtin, types, constructor);
    }
    for (builtin.operators) |operator| {
        try writer.writeAll("\n");
        try writeOperator(writer, arena, builtin, types, operator);
    }
    if (builtin.has_destructor) {
        try writer.writeAll("\n    pub inline fn deinit(self: *");
        try writer.writeAll(self_type);
        try writer.writeAll(") void {\n        ");
        try type_mapping.writeBindingBuiltinPath(writer, builtin.name);
        try writer.writeAll(".deinit(@ptrCast(self), dispatcher.default());\n    }\n");
    }

    for (active_templates.list(.builtin)) |template| {
        if (template.kind != .artifact) continue;
        const rendered = try template_mod.render(arena, template, .{
            .artifact = .builtin,
            .method = template.method,
            .builtin_name = self_type,
            .binding_builtin = binding_builtin,
        });
        try custom_code.writeIndented(writer, rendered, 4);
    }

    if (plan.packedArraySpec(builtin.name)) |spec| {
        try writePackedArrayAccessors(writer, arena, builtin.name, builtin.file_name, spec.element);
    }

    for (custom_sections.methods) |section| {
        try custom_code.writeIndented(writer, section.code, 4);
    }

    try function_metadata.write(
        writer,
        emitted_code_names.items,
        emitted_static.items,
        builtin.name,
        top_level,
        if (top_level) 0 else 4,
    );

    if (!top_level) {
        try writer.writeAll("};\n\n");
        if (builtin.size) |size| {
            try writer.print("comptime {{\n    checkTypeLayout({s}, {d});\n}}\n\n", .{ builtin.name, size });
            try writeLayoutCheck(writer, builtin);
        }
    }
    try writeImports(writer, builtin, options);
    try custom_code.writeRaw(writer, custom_sections.imports);
}

fn writeStruct(
    writer: *Io.Writer,
    arena: Allocator,
    builtin: *const plan.Builtin,
    types: *const type_pool.TypePool,
    options: Options,
) !void {
    try writer.writeAll("pub const ");
    try names.writeRawIdent(writer, builtin.name);
    try writer.writeAll(" = extern struct {\n");
    try names.writeGodotClassName(writer, builtin.name);

    if (builtin.layout) |members| {
        for (members) |member| {
            if (member.doc) |doc| {
                try docs.write(writer, arena, doc, 4, "///");
            }
            try writer.writeAll("    ");
            try names.writeRawIdent(writer, member.name);
            try writer.writeAll(": ");
            try writeMemberType(writer, member, builtin.name, types);
            try writeMemberInitializer(writer, options.api.member_initialization, member, builtin.name, types);
            try writer.writeAll(",\n");
        }
    } else if (builtin.size) |size| {
        const pointer_align = options.api.builtin_build_conf.pointerAlign();
        try writer.print("    _opaque: [{d}]u8 align({d}),\n", .{ size, pointer_align });
    } else {
        try writer.writeAll("    _opaque: [0]u8,\n");
    }
}

fn writeMemberInitializer(
    writer: *Io.Writer,
    initialization: api_options.MemberInitialization,
    member: plan.Member,
    self_name: []const u8,
    types: *const type_pool.TypePool,
) !void {
    switch (initialization) {
        .none => {},
        .undefined => try writer.writeAll(" = undefined"),
        .zero => {
            try writer.writeAll(" = std.mem.zeroes(");
            try writeMemberType(writer, member, self_name, types);
            try writer.writeAll(")");
        },
    }
}

fn writeMemberType(
    writer: *Io.Writer,
    member: plan.Member,
    self_name: []const u8,
    types: *const type_pool.TypePool,
) !void {
    if (member.member_type.primitiveZig()) |zig| {
        try writer.writeAll(zig);
        return;
    }

    return writeResolvedType(writer, types.resolved(member.type_id.?), self_name, false);
}

fn writeMethod(
    writer: *Io.Writer,
    arena: Allocator,
    builtin: *const plan.Builtin,
    types: *const type_pool.TypePool,
    method: plan.Method,
    custom_sections: *const custom_code.Sections,
    templates: *const template_mod.Set,
    binding_builtin: []const u8,
) !void {
    const method_pascal = try names.pascal(arena, method.name);
    if (method.has_options) {
        try writeOptions(writer, arena, builtin, types, method, method_pascal);
    }

    const generated_name = try names.camel(arena, method.name);
    if (try overrides.write(writer, arena, custom_sections, templates, generated_name, .{
        .artifact = .builtin,
        .method = method.name,
        .builtin_name = builtin.self_type,
        .binding_builtin = binding_builtin,
    }, 4)) return;

    try docs.write(writer, arena, method.description, 4, "///");
    try writer.writeAll("    pub inline fn ");
    try names.writeMethod(writer, method.name);
    try writer.writeAll("(");
    var first = true;
    if (!method.is_static) {
        try writer.writeAll("self: ");
        try writer.writeAll(if (method.is_const) "*const " else "*");
        try writer.writeAll(builtin.self_type);
        first = false;
    }
    for (method.arguments) |argument| {
        if (argument.default != null) continue;
        if (!first) try writer.writeAll(", ");
        first = false;
        try names.writeArgName(writer, argument.name, 0);
        try writer.writeAll(": ");
        try writeType(writer, types, argument.type_use, builtin.name, builtin.top_level);
    }
    if (method.has_options) {
        if (!first) try writer.writeAll(", ");
        first = false;
        try writer.writeAll("opt: ");
        try writer.writeAll(method_pascal);
        try writer.writeAll("Options");
    }
    try writer.writeAll(") ");
    const resolved_return = types.resolved(method.returns.type_id);
    try writeResolvedType(writer, resolved_return, builtin.name, builtin.top_level);
    try writer.writeAll(" {\n");

    if (resolved_return.ref.isVoid()) {
        try writer.writeAll("        ");
    } else {
        try writer.writeAll("        const result = ");
    }
    try type_mapping.writeBindingBuiltinPath(writer, builtin.name);
    try writer.writeAll(".");
    try names.writeMethod(writer, method.name);
    try writer.writeAll("(");
    first = true;
    if (!method.is_static) {
        try writer.writeAll("@ptrCast(self)");
        first = false;
    }
    if (!first) try writer.writeAll(", ");
    try writer.writeAll("dispatcher.default()");
    first = false;
    for (method.arguments) |argument| {
        if (argument.default != null) continue;
        if (!first) try writer.writeAll(", ");
        first = false;
        try type_mapping.writeArg(
            writer,
            types.resolved(argument.type_use.type_id),
            try names.argName(arena, argument.name, 0),
        );
    }
    if (method.has_options) {
        if (!first) try writer.writeAll(", ");
        first = false;
        try writer.writeAll("opt.toBinding()");
    }
    try writer.writeAll(");\n");
    if (!resolved_return.ref.isVoid()) {
        try writer.writeAll("        return ");
        try writeReturn(writer, resolved_return, "result", builtin.name, builtin.top_level);
        try writer.writeAll(";\n");
    }
    try writer.writeAll("    }\n");
}

fn writeVarargMethod(
    writer: *Io.Writer,
    arena: Allocator,
    builtin: *const plan.Builtin,
    types: *const type_pool.TypePool,
    method: plan.Method,
    custom_sections: *const custom_code.Sections,
    templates: *const template_mod.Set,
    binding_builtin: []const u8,
) !void {
    const generated_name = try names.camel(arena, method.name);
    if (try overrides.write(writer, arena, custom_sections, templates, generated_name, .{
        .artifact = .builtin,
        .method = method.name,
        .builtin_name = builtin.self_type,
        .binding_builtin = binding_builtin,
    }, 4)) return;

    try docs.write(writer, arena, method.description, 4, "///");
    try writer.writeAll("    pub inline fn ");
    try names.writeMethod(writer, method.name);
    try writer.writeAll("(");
    var first = true;
    if (!method.is_static) {
        try writer.writeAll("self: ");
        try writer.writeAll(if (method.is_const) "*const " else "*");
        try writer.writeAll(builtin.self_type);
        first = false;
    }
    for (method.arguments) |argument| {
        if (!first) try writer.writeAll(", ");
        first = false;
        try names.writeArgName(writer, argument.name, 0);
        try writer.writeAll(": ");
        try writeType(writer, types, argument.type_use, builtin.name, builtin.top_level);
    }
    if (!first) try writer.writeAll(", ");
    try writer.writeAll("vargs: anytype) ");
    const resolved_return = types.resolved(method.returns.type_id);
    try writeResolvedType(writer, resolved_return, builtin.name, builtin.top_level);
    try writer.writeAll(" {\n");
    try writer.writeAll("        var encoded_vargs = variant_args.varArgs(vargs);\n");
    try writer.writeAll("        defer encoded_vargs.deinit();\n\n");
    try writer.writeAll("        var binding_vargs: [vargs.len]bindings.builtins.Variant = undefined;\n");
    try writer.writeAll("        inline for (encoded_vargs.get(), 0..) |value, i| {\n");
    try writer.writeAll("            binding_vargs[i] = value.toBinding();\n        }\n");

    if (resolved_return.ref.isVoid()) {
        try writer.writeAll("        ");
    } else {
        try writer.writeAll("        const result = ");
    }
    try type_mapping.writeBindingBuiltinPath(writer, builtin.name);
    try writer.writeAll(".");
    try names.writeMethod(writer, method.name);
    try writer.writeAll("(");
    first = true;
    if (!method.is_static) {
        try writer.writeAll("@ptrCast(self)");
        first = false;
    }
    if (!first) try writer.writeAll(", ");
    try writer.writeAll("dispatcher.default()");
    first = false;
    for (method.arguments) |argument| {
        if (!first) try writer.writeAll(", ");
        first = false;
        try type_mapping.writeArg(
            writer,
            types.resolved(argument.type_use.type_id),
            try names.argName(arena, argument.name, 0),
        );
    }
    if (!first) try writer.writeAll(", ");
    try writer.writeAll("binding_vargs);\n");
    if (!resolved_return.ref.isVoid()) {
        try writer.writeAll("        return ");
        try writeReturn(writer, resolved_return, "result", builtin.name, builtin.top_level);
        try writer.writeAll(";\n");
    }
    try writer.writeAll("    }\n");
}

fn writeOptions(
    writer: *Io.Writer,
    arena: Allocator,
    builtin: *const plan.Builtin,
    types: *const type_pool.TypePool,
    method: plan.Method,
    method_pascal: []const u8,
) !void {
    try writer.writeAll("    pub const ");
    try writer.writeAll(method_pascal);
    try writer.writeAll("Options = struct {\n");
    for (method.arguments) |argument| {
        const default = argument.default orelse continue;
        try writer.writeAll("        ");
        try names.writeMemberIdent(writer, argument.name);
        try writer.writeAll(": ");
        if (!default.inline_default) try writer.writeAll("?");
        try writeType(writer, types, argument.type_use, builtin.name, builtin.top_level);
        if (default.inline_default) {
            try writer.writeAll(" = ");
            try writer.writeAll(default.inline_zig.?);
        } else {
            try writer.writeAll(" = null");
        }
        try writer.writeAll(",\n");
    }
    try writer.writeAll("\n        pub inline fn toBinding(self: @This()) ");
    try type_mapping.writeBindingBuiltinPath(writer, builtin.name);
    try writer.print(".{s}Options {{\n", .{method_pascal});
    try writer.writeAll("            return .{\n");
    for (method.arguments) |argument| {
        const default = argument.default orelse continue;
        try writer.writeAll("                .");
        try names.writeMemberIdent(writer, argument.name);
        try writer.writeAll(" = ");
        if (default.inline_default) {
            try type_mapping.writeSelfOptionValue(
                writer,
                arena,
                types.resolved(argument.type_use.type_id),
                argument.name,
            );
            try writer.writeAll(",\n");
        } else {
            try writer.writeAll("if (self.");
            try names.writeMemberIdent(writer, argument.name);
            try writer.writeAll(") |value| ");
            try type_mapping.writeOptionValue(writer, types.resolved(argument.type_use.type_id), "value");
            try writer.writeAll(" else null,\n");
        }
    }
    try writer.writeAll("            };\n        }\n    };\n\n");
}

fn writeConstructor(
    writer: *Io.Writer,
    arena: Allocator,
    builtin: *const plan.Builtin,
    types: *const type_pool.TypePool,
    constructor: plan.Constructor,
) !void {
    const name = try names.constructorName(arena, constructor);
    try docs.write(writer, arena, constructor.description, 4, "///");
    try writer.writeAll("    pub inline fn ");
    try names.writeRawIdent(writer, name);
    try writer.writeAll("(");
    var first = true;
    for (constructor.arguments) |argument| {
        if (!first) try writer.writeAll(", ");
        first = false;
        try names.writeArgName(writer, argument.name, 0);
        try writer.writeAll(": ");
        try writeType(writer, types, argument.type_use, builtin.name, builtin.top_level);
    }
    try writer.writeAll(") ");
    try writer.writeAll(builtin.self_type);
    try writer.writeAll(" {\n        const value = ");
    try type_mapping.writeBindingBuiltinPath(writer, builtin.name);
    try writer.writeAll(".");
    try names.writeRawIdent(writer, name);
    try writer.writeAll("(dispatcher.default()");
    for (constructor.arguments) |argument| {
        try writer.writeAll(", ");
        try type_mapping.writeArg(
            writer,
            types.resolved(argument.type_use.type_id),
            try names.argName(arena, argument.name, 0),
        );
    }
    try writer.writeAll(");\n");
    try writer.writeAll("        return ");
    try writer.writeAll(builtin.self_type);
    try writer.writeAll(".fromBinding(value);\n    }\n");
}

fn writeOperator(
    writer: *Io.Writer,
    arena: Allocator,
    builtin: *const plan.Builtin,
    types: *const type_pool.TypePool,
    operator: plan.Operator,
) !void {
    const name = try names.operatorName(arena, operator);
    try docs.write(writer, arena, operator.description, 4, "///");
    try writer.writeAll("    pub inline fn ");
    try names.writeRawIdent(writer, name);
    try writer.writeAll("(self: *const ");
    try writer.writeAll(builtin.self_type);
    if (operator.right) |right| {
        try writer.writeAll(", rhs: *const ");
        try writeType(writer, types, right, builtin.name, builtin.top_level);
    }
    try writer.writeAll(") ");
    const resolved_return = types.resolved(operator.returns.type_id);
    try writeResolvedType(writer, resolved_return, builtin.name, builtin.top_level);
    try writer.writeAll(" {\n        const result = ");
    try type_mapping.writeBindingBuiltinPath(writer, builtin.name);
    try writer.writeAll(".");
    try names.writeRawIdent(writer, name);
    try writer.writeAll("(@ptrCast(self), dispatcher.default()");
    if (operator.right) |right| {
        switch (types.resolved(right.type_id).ref) {
            .class_ptr,
            .variant,
            .builtin,
            .typed_array,
            .typed_dictionary,
            => try writer.writeAll(", @ptrCast(rhs)"),
            else => try writer.writeAll(", rhs"),
        }
    }
    try writer.writeAll(");\n        return ");
    try writeReturn(writer, resolved_return, "result", builtin.name, builtin.top_level);
    try writer.writeAll(";\n    }\n");
}

fn writeType(
    writer: *Io.Writer,
    types: *const type_pool.TypePool,
    type_use: plan.TypeUse,
    self_name: []const u8,
    top_level: bool,
) !void {
    return writeResolvedType(writer, types.resolved(type_use.type_id), self_name, top_level);
}

fn writeResolvedType(writer: *Io.Writer, resolved: type_mapping.ResolvedType, self_name: []const u8, top_level: bool) !void {
    if (top_level) {
        try writer.writeAll(resolved.zig);
        return;
    }

    if (isSelfReference(resolved.ref, self_name)) {
        const prefix = "builtins.";
        if (std.mem.startsWith(u8, resolved.zig, prefix)) {
            try writer.writeAll(resolved.zig[prefix.len..]);
            return;
        }
    }
    try writer.writeAll(resolved.zig);
}

fn isSelfReference(ref: type_ref.TypeRef, self_name: []const u8) bool {
    return switch (ref) {
        .builtin => |name| std.mem.eql(u8, name, self_name),
        .typed_array, .typed_dictionary => std.mem.eql(u8, ref.builtinName().?, self_name),
        .enum_ref => |info| if (info.owner) |owner| std.mem.eql(u8, owner, self_name) else false,
        else => false,
    };
}

fn writeReturn(writer: *Io.Writer, resolved: type_mapping.ResolvedType, expr: []const u8, self_name: []const u8, top_level: bool) !void {
    switch (resolved.ref) {
        .class_ptr => |class_ref| {
            if (class_ref.nullable) {
                try writer.print("if ({s}) |ptr| @ptrCast(ptr) else null", .{expr});
            } else {
                try writer.print("@ptrCast({s})", .{expr});
            }
        },
        .builtin, .typed_array, .typed_dictionary => {
            if (!top_level and isSelfReference(resolved.ref, self_name)) {
                try writer.print("{s}.fromBinding({s})", .{ self_name, expr });
            } else {
                try writer.print("{s}.fromBinding({s})", .{ resolved.zig, expr });
            }
        },
        .variant => try writer.print("{s}.fromBinding({s})", .{ resolved.zig, expr }),
        .void,
        .boolean,
        .integer,
        .floatValue,
        .enum_ref,
        .native_ptr,
        .native_structure,
        .native_primitive,
        .object_id,
        .primitive_ptr,
        .c_ptr,
        => try writer.writeAll(expr),
    }
}

fn writeLayoutCheck(
    writer: *Io.Writer,
    builtin: *const plan.Builtin,
) !void {
    try writer.writeAll("fn checkTypeLayout(comptime T: type, comptime expected_size: usize) void {\n");
    try writer.print("    if (@sizeOf(T) != expected_size) @compileError(std.fmt.comptimePrint(\"{s}: expected size {{d}}, found {{d}}\", .{{ expected_size, @sizeOf(T) }}));\n", .{builtin.name});
    try writer.writeAll("    if (@alignOf(T) != @alignOf(");
    try writer.print("bindings.builtins.{s}", .{builtin.name});
    try writer.writeAll(")) @compileError(\"");
    try writer.writeAll(builtin.name);
    try writer.writeAll(": alignment mismatch\");\n");
    if (builtin.layout) |members| {
        for (members) |member| {
            try writer.print("    if (@offsetOf(T, \"{s}\") != {d}) @compileError(std.fmt.comptimePrint(\"{s}.{s}: expected offset {d}, found {{d}}\", .{{@offsetOf(T, \"{s}\")}}));\n", .{ member.name, member.offset, builtin.name, member.name, member.offset, member.name });
        }
    }
    try writer.writeAll("}\n");
}

fn writeImports(
    writer: *Io.Writer,
    builtin: *const plan.Builtin,
    options: Options,
) !void {
    try writer.print("const bindings = @import(\"{s}\");\n", .{options.bindings_module});
    try writer.writeAll("const dispatcher = @import(\"../../dispatcher.zig\");\n");
    try writer.writeAll("const builtins = @import(\"../builtins.zig\");\n");
    if (builtin.imports.classes) try writer.writeAll("const classes = @import(\"../../classes/classes.zig\");\n");
    if (builtin.imports.enums) try writer.writeAll("const enums = @import(\"../../enums.zig\");\n");
    if (builtin.imports.native) try writer.writeAll("const native = @import(\"../../native.zig\");\n");
    if (builtin.imports.std) try writer.writeAll("const std = @import(\"std\");\n");
    if (builtin.imports.variant_args) try writer.writeAll("const variant_args = @import(\"../../variant_args.zig\");\n");
}

fn writePackedArrayAccessors(
    writer: *Io.Writer,
    arena: Allocator,
    class_name: []const u8,
    file_name: []const u8,
    element: []const u8,
) !void {
    const snake = file_name;
    const index_code = try std.fmt.allocPrint(
        arena,
        "\npub inline fn index(self: *{s}, p_index: i64) *{s} {{\n" ++
            "    return @ptrCast(@alignCast(dispatcher.dispatch(.{s}_operator_index, .{{ self, p_index }})));\n" ++
            "}}\n",
        .{ class_name, element, snake },
    );
    const index_const_code = try std.fmt.allocPrint(
        arena,
        "\npub inline fn indexConst(self: *const {s}, p_index: i64) *const {s} {{\n" ++
            "    return @ptrCast(@alignCast(dispatcher.dispatch(.{s}_operator_index_const, .{{ self, p_index }})));\n" ++
            "}}\n",
        .{ class_name, element, snake },
    );
    const as_slice_code = try std.fmt.allocPrint(
        arena,
        "\n" ++
            "/// Mutable view (forces a COW detach).\n" ++
            "pub inline fn asSlice(self: *{s}) []{s} {{\n" ++
            "    const len: usize = @intCast(self.size());\n" ++
            "    if (len == 0) return &.{{}};\n" ++
            "    const start = self.index(0);\n" ++
            "    return @as([*]{s}, @ptrCast(start))[0..len];\n" ++
            "}}\n",
        .{ class_name, element, element },
    );
    const as_slice_const_code = try std.fmt.allocPrint(
        arena,
        "\n" ++
            "/// Read-only view. Invalid after the array is modified or freed.\n" ++
            "pub inline fn asSliceConst(self: *const {s}) []const {s} {{\n" ++
            "    const len: usize = @intCast(self.size());\n" ++
            "    if (len == 0) return &.{{}};\n" ++
            "    const start = self.indexConst(0);\n" ++
            "    return @as([*]const {s}, @ptrCast(start))[0..len];\n" ++
            "}}\n",
        .{ class_name, element, element },
    );

    try custom_code.writeIndented(writer, index_code, 4);
    try custom_code.writeIndented(writer, index_const_code, 4);
    try custom_code.writeIndented(writer, as_slice_code, 4);
    try custom_code.writeIndented(writer, as_slice_const_code, 4);
}

test "codegen builtin renderer compiles" {
    _ = &prepare;
    _ = &render;
}

test "builtin import lines follow the planned import facts" {
    const options: Options = .{
        .api = .{ .extension_api_json = "extension_api.json" },
        .output_dir = "",
    };
    const plain: plan.Builtin = .{
        .name = "Plain",
        .size = null,
        .top_level = false,
        .self_type = "Plain",
    };

    var buffer: [1024]u8 = undefined;
    var writer: Io.Writer = .fixed(&buffer);
    try writeImports(&writer, &plain, options);
    try std.testing.expectEqualStrings(
        "const bindings = @import(\"bindings\");\n" ++
            "const dispatcher = @import(\"../../dispatcher.zig\");\n" ++
            "const builtins = @import(\"../builtins.zig\");\n",
        writer.buffered(),
    );

    const typed: plan.Builtin = .{
        .name = "Typed",
        .size = null,
        .top_level = false,
        .self_type = "Typed",
        .imports = .{ .classes = true, .enums = true, .native = true, .std = true },
    };
    var typed_buffer: [1024]u8 = undefined;
    var typed_writer: Io.Writer = .fixed(&typed_buffer);
    try writeImports(&typed_writer, &typed, options);
    try std.testing.expectEqualStrings(
        "const bindings = @import(\"bindings\");\n" ++
            "const dispatcher = @import(\"../../dispatcher.zig\");\n" ++
            "const builtins = @import(\"../builtins.zig\");\n" ++
            "const classes = @import(\"../../classes/classes.zig\");\n" ++
            "const enums = @import(\"../../enums.zig\");\n" ++
            "const native = @import(\"../../native.zig\");\n" ++
            "const std = @import(\"std\");\n",
        typed_writer.buffered(),
    );

    const vararg: plan.Builtin = .{
        .name = "Vararg",
        .size = null,
        .top_level = false,
        .self_type = "Vararg",
        .imports = .{ .variant_args = true },
    };
    var vararg_buffer: [1024]u8 = undefined;
    var vararg_writer: Io.Writer = .fixed(&vararg_buffer);
    try writeImports(&vararg_writer, &vararg, options);
    try std.testing.expectEqualStrings(
        "const bindings = @import(\"bindings\");\n" ++
            "const dispatcher = @import(\"../../dispatcher.zig\");\n" ++
            "const builtins = @import(\"../builtins.zig\");\n" ++
            "const variant_args = @import(\"../../variant_args.zig\");\n",
        vararg_writer.buffered(),
    );
}

test "vararg builtin wrapper encodes through variant_args and bridges binding variants" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var types: type_pool.TypePool = .init(arena);

    const void_id = try types.intern(.{ .ref = .void, .zig = "void" });
    const method: plan.Method = .{
        .name = "call",
        .is_vararg = true,
        .arguments = &.{},
        .returns = .{ .type_id = void_id },
        .has_options = false,
    };
    const builtin: plan.Builtin = .{
        .name = "Callable",
        .size = null,
        .top_level = true,
        .self_type = "Callable",
    };
    const custom_sections: custom_code.Sections = .{};
    const templates: template_mod.Set = .{};

    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeVarargMethod(
        &aw.writer,
        arena,
        &builtin,
        &types,
        method,
        &custom_sections,
        &templates,
        "builtins.Callable",
    );

    try std.testing.expectEqualStrings(
        "    pub inline fn call(self: *Callable, vargs: anytype) void {\n" ++
            "        var encoded_vargs = variant_args.varArgs(vargs);\n" ++
            "        defer encoded_vargs.deinit();\n\n" ++
            "        var binding_vargs: [vargs.len]bindings.builtins.Variant = undefined;\n" ++
            "        inline for (encoded_vargs.get(), 0..) |value, i| {\n" ++
            "            binding_vargs[i] = value.toBinding();\n" ++
            "        }\n" ++
            "        bindings.builtins.Callable.call(@ptrCast(self), dispatcher.default(), binding_vargs);\n" ++
            "    }\n",
        aw.writer.buffered(),
    );
}

test "builtin custom code std use is planned" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const builtin: plan.Builtin = .{
        .name = "Plain",
        .size = null,
        .top_level = true,
        .self_type = "builtins.Plain",
    };
    const empty_templates: template_mod.Set = .{};

    var plain_imports: plan.Imports = .{};
    try plan_imports.accountBuiltinFlags(arena, &plain_imports, &builtin, .{}, &empty_templates);
    try std.testing.expect(!plain_imports.std);

    const custom_only = custom_code.Sections{
        .methods = &.{.{
            .placement = .artifact,
            .name = "extra",
            .code = "var state: std.atomic.Value(u8);",
        }},
    };
    var custom_imports: plan.Imports = .{};
    try plan_imports.accountBuiltinFlags(arena, &custom_imports, &builtin, custom_only, &empty_templates);
    try std.testing.expect(custom_imports.std);

    const template_only = template_mod.Set{
        .builtins = &.{.{
            .method = "extra",
            .code = "std.debug.print(\"x\", .{});",
        }},
    };
    var template_imports: plan.Imports = .{};
    try plan_imports.accountBuiltinFlags(arena, &template_imports, &builtin, .{}, &template_only);
    try std.testing.expect(template_imports.std);
}

test "packed array accessors render the former custom overlays exactly" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();

    var buffer: [4096]u8 = undefined;
    var writer: Io.Writer = .fixed(&buffer);
    try writePackedArrayAccessors(&writer, arena_state.allocator(), "PackedByteArray", "packed_byte_array", "u8");

    try std.testing.expectEqualStrings(
        "\n" ++
            "    pub inline fn index(self: *PackedByteArray, p_index: i64) *u8 {\n" ++
            "        return @ptrCast(@alignCast(dispatcher.dispatch(.packed_byte_array_operator_index, .{ self, p_index })));\n" ++
            "    }\n" ++
            "\n" ++
            "    pub inline fn indexConst(self: *const PackedByteArray, p_index: i64) *const u8 {\n" ++
            "        return @ptrCast(@alignCast(dispatcher.dispatch(.packed_byte_array_operator_index_const, .{ self, p_index })));\n" ++
            "    }\n" ++
            "\n" ++
            "    /// Mutable view (forces a COW detach).\n" ++
            "    pub inline fn asSlice(self: *PackedByteArray) []u8 {\n" ++
            "        const len: usize = @intCast(self.size());\n" ++
            "        if (len == 0) return &.{};\n" ++
            "        const start = self.index(0);\n" ++
            "        return @as([*]u8, @ptrCast(start))[0..len];\n" ++
            "    }\n" ++
            "\n" ++
            "    /// Read-only view. Invalid after the array is modified or freed.\n" ++
            "    pub inline fn asSliceConst(self: *const PackedByteArray) []const u8 {\n" ++
            "        const len: usize = @intCast(self.size());\n" ++
            "        if (len == 0) return &.{};\n" ++
            "        const start = self.indexConst(0);\n" ++
            "        return @as([*]const u8, @ptrCast(start))[0..len];\n" ++
            "    }\n",
        writer.buffered(),
    );
}

test "planned member types render scalars and declared builtins" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    var pool: type_pool.TypePool = .init(arena_state.allocator());

    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();

    const members = [_]plan.Member{
        .{ .name = "a", .offset = 0, .member_type = .f32 },
        .{ .name = "b", .offset = 0, .member_type = .f64 },
        .{ .name = "c", .offset = 0, .member_type = .i32 },
        .{ .name = "d", .offset = 0, .member_type = .i64 },
        .{ .name = "e", .offset = 0, .member_type = .boolean },
        .{
            .name = "position",
            .offset = 0,
            .member_type = .{ .builtin = "Vector2" },
            .type_id = try pool.intern(.{
                .ref = .{ .builtin = "Vector2" },
                .zig = "builtins.Vector2",
            }),
        },
        .{
            .name = "self_value",
            .offset = 0,
            .member_type = .{ .builtin = "AABB" },
            .type_id = try pool.intern(.{
                .ref = .{ .builtin = "AABB" },
                .zig = "builtins.AABB",
            }),
        },
    };
    for (members) |member| try writeMemberType(&aw.writer, member, "AABB", &pool);
    try std.testing.expectEqualStrings("f32f64i32i64boolbuiltins.Vector2AABB", aw.writer.buffered());
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const api_options = @import("../cli/api_options.zig");
const docs = @import("../emit/docs.zig");
const stream_mod = @import("../emit/stream.zig");
const class_path = @import("../model/class_path.zig");
const names = @import("../model/names.zig");
const type_pool = @import("../model/types/pool.zig");
const type_ref = @import("../model/types/ref.zig");
const Options = @import("Options.zig");
const custom_code = @import("custom.zig");
const function_metadata = @import("function_metadata.zig");
const overrides = @import("overrides.zig");
const plan = @import("plan.zig");
const plan_imports = @import("plan/imports.zig");
const template_mod = @import("templates.zig");
const type_mapping = @import("type_mapping.zig");
