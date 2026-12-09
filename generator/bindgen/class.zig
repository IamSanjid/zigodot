pub fn prepare(arena: Allocator, io: Io, options: Options) ![]const u8 {
    const classes_dir = try std.fs.path.join(arena, &.{ options.output_dir, "classes" });
    Io.Dir.cwd().createDirPath(io, classes_dir) catch |err| {
        std.log.err("Failed to create classes directory `{s}`: {}", .{ classes_dir, err });
        return err;
    };
    return classes_dir;
}

pub fn render(
    arena: Allocator,
    io: Io,
    options: Options,
    planned_class: *const plan.Class,
    classes: []const plan.Class,
    types: *const TypePool,
    templates: *const template_mod.Set,
    classes_dir: []const u8,
) !void {
    if (planned_class.api_type) |api_type| {
        const dir = try std.fs.path.join(arena, &.{ classes_dir, api_type });
        Io.Dir.cwd().createDirPath(io, dir) catch |err| {
            std.log.err("Failed to create class directory `{s}`: {}", .{ dir, err });
            return err;
        };
    }
    try emitClass(arena, io, options, planned_class, classes, types, templates);
}

pub fn finish(arena: Allocator, io: Io, options: Options, classes: []const plan.Class) !void {
    var seen_api_types: std.ArrayList([]const u8) = .empty;
    for (classes) |*planned_class| {
        const api_type = planned_class.api_type orelse continue;
        if (imports_mod.contains(seen_api_types.items, api_type)) continue;
        try seen_api_types.append(arena, api_type);
        try writeApiAggregator(arena, io, options, classes, api_type);
    }
    try writeRootAggregator(arena, io, options, classes);
}

fn writeApiAggregator(
    arena: Allocator,
    io: Io,
    options: Options,
    classes: []const plan.Class,
    api_type: []const u8,
) !void {
    var entries: std.ArrayList(aggregator.Entry) = .empty;
    for (classes) |*planned_class| {
        const class_api = planned_class.api_type orelse continue;
        if (!std.mem.eql(u8, class_api, api_type)) continue;
        try aggregator.addEntry(arena, &entries, planned_class.name);
    }
    aggregator.sortEntries(entries.items);

    const dir = try std.fs.path.join(arena, &.{ options.output_dir, "classes", api_type });
    const path = try std.fs.path.join(arena, &.{ dir, try std.mem.concat(arena, u8, &.{ api_type, ".zig" }) });
    const file = Io.Dir.cwd().createFile(io, path, .{}) catch |err| {
        std.log.err("Failed to create class aggregator `{s}`: {}", .{ path, err });
        return err;
    };
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(path, "class aggregator");

    const writer = stream.writer();
    try aggregator.writePerApiTypeModule(writer, generated_header, entries.items);
    const relative_path = try std.fmt.allocPrint(arena, "classes/{s}/{s}.zig", .{ api_type, api_type });
    const sections = (try custom_code.readForOutput(arena, io, options.custom_root, relative_path, options.custom_cache)) orelse custom_code.Sections{};
    try custom_code.writeRaw(writer, sections.imports);
}

fn writeRootAggregator(
    arena: Allocator,
    io: Io,
    options: Options,
    classes: []const plan.Class,
) !void {
    var api_types: std.ArrayList([]const u8) = .empty;
    var outside: std.ArrayList(aggregator.Entry) = .empty;

    for (classes) |*planned_class| {
        if (planned_class.api_type) |api_type| {
            if (imports_mod.contains(api_types.items, api_type)) continue;
            try api_types.append(arena, api_type);
        } else {
            try aggregator.addEntry(arena, &outside, planned_class.name);
        }
    }
    aggregator.sortNames(api_types.items);
    aggregator.sortEntries(outside.items);

    const path = try std.fs.path.join(arena, &.{ options.output_dir, "classes", "classes.zig" });
    const file = Io.Dir.cwd().createFile(io, path, .{}) catch |err| {
        std.log.err("Failed to create classes aggregator `{s}`: {}", .{ path, err });
        return err;
    };
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(path, "classes aggregator");

    const writer = stream.writer();
    try aggregator.writeRootClassModule(writer, generated_header, api_types.items, outside.items);
    const sections = (try custom_code.readForOutput(arena, io, options.custom_root, "classes/classes.zig", options.custom_cache)) orelse custom_code.Sections{};
    try custom_code.writeRaw(writer, sections.imports);
}

fn customConflictsWithClass(
    api_method_names: []const []const u8,
    declared_names: []const []const u8,
) bool {
    return custom_code.declaresAny(declared_names, api_method_names);
}

test "inherited extend conflict compares parsed declared names" {
    const api_method_names = [_][]const u8{ "set_mode", "get_mode" };
    try std.testing.expect(customConflictsWithClass(&api_method_names, &.{"get_mode"}));
    try std.testing.expect(customConflictsWithClass(
        &api_method_names,
        &.{ "helper", "set_mode" },
    ));
    try std.testing.expect(!customConflictsWithClass(&api_method_names, &.{"helper"}));
    try std.testing.expect(!customConflictsWithClass(&api_method_names, &.{}));
}

fn loadClassCustom(
    arena: Allocator,
    io: Io,
    options: Options,
    planned: *const plan.Class,
) !custom_code.Sections {
    const own = (try custom_code.readForOutput(arena, io, options.custom_root, planned.custom_path, options.custom_cache)) orelse custom_code.Sections{};
    var extensions: std.ArrayList(custom_code.ExtensionSection) = .empty;
    for (own.extensions) |section| try extensions.append(arena, section);

    for (planned.ancestor_custom_paths, 0..) |base_path, ancestor_index| {
        const base_name = planned.ancestors[ancestor_index];
        const base_sections = (try custom_code.readForOutput(arena, io, options.custom_root, base_path, options.custom_cache)) orelse custom_code.Sections{};
        for (base_sections.extensions) |section| {
            if (!section.propagate) continue;
            if (std.mem.eql(u8, section.target, base_name) and
                customConflictsWithClass(planned.api_method_names, section.declared_names))
            {
                diagnostics.warn(
                    .inherited_custom_conflict,
                    .{
                        .input = .generator,
                        .path = base_path,
                        .declaration = .{ .kind = .class, .name = planned.name },
                        .spelling = section.target,
                    },
                    "Skipping inherited custom member for {s}: {s} already declares it",
                    .{ planned.name, section.target },
                );
                continue;
            }
            try extensions.append(arena, .{
                .target = if (std.mem.eql(u8, section.target, base_name))
                    planned.name
                else
                    section.target,
                .code = section.code,
            });
        }
    }

    return .{
        .imports = own.imports,
        .extensions = extensions.items,
        .methods = own.methods,
        .replacements = own.replacements,
    };
}

fn emitClass(
    arena: Allocator,
    io: Io,
    options: Options,
    planned: *const plan.Class,
    classes: []const plan.Class,
    types: *const TypePool,
    templates: *const template_mod.Set,
) !void {
    const active_templates = try templates.*.filtered(arena, .class, planned.name, planned.template_ancestry);
    const sections = try loadClassCustom(arena, io, options, planned);
    const full_path = try std.fs.path.join(arena, &.{ options.output_dir, planned.path });
    const file = Io.Dir.cwd().createFile(io, full_path, .{}) catch |err| {
        std.log.err("Failed to create class file `{s}`: {}", .{ full_path, err });
        return err;
    };
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(full_path, "class file");
    const writer = stream.writer();

    var imports: ImportSet = .{};
    if (customCodeUsesInterface(sections) or planned.imports.interface) imports.interface = true;
    try writer.writeAll(generated_header);
    const class_name = planned.name;
    try docs.write(writer, arena, planned.docs.brief, 0, "//!");
    try docs.write(writer, arena, planned.docs.description, 0, "//!");
    try writer.writeAll("\n");

    try writer.writeAll("pub const ");
    try names.writeRawIdent(writer, class_name);
    try writer.writeAll(" = opaque {\n");
    try names.writeGodotClassName(writer, planned.name);
    try writer.writeAll("\n");

    if (planned.inherits != null) {
        try writer.writeAll("    pub const Extends = ");
        try names.writeRawIdent(writer, planned.inherits_zig orelse planned.inherits.?);
        try writer.writeAll(";\n\n");
    } else {
        try writer.writeAll("    pub const Extends = void;\n\n");
    }

    try writeClassConstants(writer, arena, classes, planned);
    try writer.writeAll("\n");

    for (planned.enums) |*class_enum| {
        try writeClassEnum(writer, arena, class_enum, sections);
        try writer.writeAll("\n");
    }

    try writeClassSignals(writer, arena, types, classes, planned, sections);
    try writeClassProperties(writer, arena, types, classes, planned, sections);

    if (planned.is_instantiable and !planned.is_singleton) {
        try class_templates.writeConstruct(
            writer,
            planned.name,
            planned.is_refcounted,
            options.api.strip_deprecation,
        );
    }

    try writeVirtualStruct(writer, arena, types, classes, planned, sections);

    var cache: NameCache = .init(arena);
    for (planned.methods) |*method| {
        try writeClassMethod(writer, arena, types, &cache, class_name, method, sections, &imports);
    }
    for (planned.method_exposures) |exposure| {
        const method = plan.exposedMethod(classes, exposure);
        try writeClassMethod(writer, arena, types, &cache, class_name, &method, sections, &imports);
    }

    try custom_code.writeIndented(writer, sections.extensionCode(planned.name), 4);
    for (active_templates.list(.class)) |tmpl| {
        if (tmpl.kind != .artifact) continue;
        const rendered = try template_mod.render(arena, tmpl, .{
            .artifact = .class,
            .method = tmpl.method,
            .class_name = planned.name,
            .api_type = planned.api_type,
            .dispatcher = "dispatcher",
        });
        if (std.mem.indexOf(u8, rendered, "interface") != null) imports.interface = true;
        try custom_code.writeIndented(writer, rendered, 4);
    }
    for (sections.methods) |section| {
        try custom_code.writeIndented(writer, section.code, 4);
    }
    try writer.writeAll("};\n\n");
    try custom_code.writeRaw(writer, sections.imports);

    try writeImports(writer, planned, &imports);
}

fn writeClassMethod(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    cache: *NameCache,
    class_name: []const u8,
    method: *const plan.ClassMethod,
    sections: custom_code.Sections,
    imports: *ImportSet,
) !void {
    if (try writeCustomReplacement(writer, sections, method.zig_name, 4)) return;

    if (method.origin == .inherited) {
        if (method.is_vararg) {
            try writeForwardedVarargMethod(writer, types, cache, class_name, method);
        } else if (method.is_virtual) {
            try writeForwardedMethod(writer, arena, types, cache, class_name, method, method.zig_name);
        } else {
            try writeForwardedMethod(writer, arena, types, cache, class_name, method, null);
        }
        return;
    }
    if (method.is_virtual) {
        try writeOwnMethod(writer, arena, types, cache, class_name, method, sections, method.zig_name, imports);
    } else if (method.is_vararg) {
        try writeVarargMethod(writer, arena, types, cache, class_name, method, imports);
    } else {
        try writeOwnMethod(writer, arena, types, cache, class_name, method, sections, null, imports);
    }
}

fn writeCustomReplacement(
    writer: *Io.Writer,
    sections: custom_code.Sections,
    generated_name: []const u8,
    indent: usize,
) !bool {
    const index = sections.replacementIndex(generated_name) orelse return false;
    try custom_code.writeIndented(writer, sections.replacements[index].code, indent);
    return true;
}
fn writeVirtualStruct(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    classes: []const plan.Class,
    planned: *const plan.Class,
    sections: custom_code.Sections,
) !void {
    if (planned.virtuals.len == 0 and planned.virtual_exposures.len == 0) return;

    try writer.writeAll("    pub const Virtual = struct {\n");
    try writeVirtualGroup(writer, arena, types, classes, planned, sections, true);
    try writeVirtualGroup(writer, arena, types, classes, planned, sections, false);
    try custom_code.writeIndented(writer, sections.extensionCode("Virtual"), 4);
    try writer.writeAll("    };\n\n");
}

fn writeVirtualGroup(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    classes: []const plan.Class,
    planned: *const plan.Class,
    sections: custom_code.Sections,
    required: bool,
) !void {
    const group_name = if (required) "Required" else "Optional";
    try writer.print("        pub const {s} = struct {{\n", .{group_name});
    for (planned.virtuals) |*virtual| {
        if (virtual.required != required) continue;
        try writeVirtualHook(writer, arena, types, planned, virtual);
    }
    for (planned.virtual_exposures) |exposure| {
        const virtual = plan.exposedVirtual(classes, exposure);
        if (virtual.required != required) continue;
        try writeVirtualHook(writer, arena, types, planned, &virtual);
    }
    const group_code = if (required) sections.extensionCode("Required") else sections.extensionCode("Optional");
    try custom_code.writeIndented(writer, group_code, 4);
    try writer.writeAll("        };\n\n");
}

fn writeVirtualHook(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    planned: *const plan.Class,
    virtual: *const plan.ClassVirtual,
) !void {
    if (virtual.origin == .own) {
        try docs.write(writer, arena, virtual.description, 12, "///");
    } else {
        try docs.writeInheritedReference(
            writer,
            virtual.owner_has_docs,
            virtual.origin.inherited.owner,
            virtual.declaring_zig_name.?,
            12,
        );
    }
    try writer.writeAll("            pub const ");
    try names.writeRawIdent(writer, virtual.zig_name);
    try writer.writeAll(" = *const fn (");
    var first = true;
    if (!virtual.is_static) {
        try writer.writeAll("self: *");
        if (virtual.is_const) try writer.writeAll("const ");
        try names.writeRawIdent(writer, planned.name);
        first = false;
    }
    for (virtual.arguments) |argument| {
        if (!first) try writer.writeAll(", ");
        first = false;
        try names.writeArgName(writer, argument.name, 0);
        try writer.writeAll(": ");
        try writer.writeAll(argument.type_use.publicZig(types));
    }
    try writer.writeAll(") callconv(.c) ");
    try writer.writeAll(virtual.returns.publicZig(types));
    try writer.writeAll(";\n");
}
fn writeClassConstants(
    writer: *Io.Writer,
    arena: Allocator,
    classes: []const plan.Class,
    planned: *const plan.Class,
) !void {
    for (planned.constants) |*constant| {
        switch (constant.origin) {
            .own => {
                try docs.write(writer, arena, constant.description, 4, "///");
                try writer.writeAll("    pub const ");
                try common.writeConstant(writer, constant.name);
                try writer.print(": i64 = {d};\n", .{constant.value});
            },

            .inherited => {
                try docs.writeInheritedReference(
                    writer,
                    constant.owner_has_docs,
                    constant.origin.inherited.owner,
                    try names.constant(arena, constant.name),
                    4,
                );
                try writer.writeAll("    pub const ");
                try common.writeConstant(writer, constant.name);
                try writer.writeAll(" = Extends.");
                try common.writeConstant(writer, constant.name);
                try writer.writeAll(";\n");
            },
        }
    }
    for (planned.constant_exposures) |exposure| {
        const constant = plan.exposedConstant(classes, exposure);
        try docs.writeInheritedReference(
            writer,
            constant.owner_has_docs,
            constant.origin.inherited.owner,
            try names.constant(arena, constant.name),
            4,
        );
        try writer.writeAll("    pub const ");
        try common.writeConstant(writer, constant.name);
        try writer.writeAll(" = Extends.");
        try common.writeConstant(writer, constant.name);
        try writer.writeAll(";\n");
    }
}

fn writeClassSignals(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    classes: []const plan.Class,
    planned: *const plan.Class,
    sections: custom_code.Sections,
) !void {
    for (planned.signals) |*signal| {
        try writeClassSignal(writer, arena, types, signal, sections);
    }
    for (planned.signal_exposures) |exposure| {
        const signal = plan.exposedSignal(classes, exposure);
        try writeClassSignal(writer, arena, types, &signal, sections);
    }
}

fn writeClassSignal(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    signal: *const plan.ClassSignal,
    sections: custom_code.Sections,
) !void {
    if (signal.origin == .inherited) return writeForwardedSignal(writer, types, signal, sections);

    try docs.write(writer, arena, signal.description, 4, "///");
    try writer.writeAll("    pub const ");
    try names.writeRawIdent(writer, signal.zig_name);
    try writer.writeAll(" = struct {\n");
    try writer.writeAll("        pub const signal_name = \"");
    try names.writeEscaped(writer, signal.name);
    try writer.writeAll("\";\n");

    for (signal.arguments) |argument| {
        try writer.writeAll("        ");
        try names.writeMemberIdent(writer, argument.name);
        try writer.writeAll(": ?");
        try writer.writeAll(argument.type_use.publicZig(types));
        try writer.writeAll(" = null,\n");
    }

    try writer.writeAll("\n");
    try writer.writeAll("        pub fn connect(self: *");
    try names.writeRawIdent(writer, signal.class_name);
    try writer.writeAll(", dispatcher: anytype, p_callable: builtins.Callable, opt: ");
    try writeConnectOptions(writer, signal);
    try writer.writeAll(") enums.Error {\n");
    try writer.writeAll("            return self.connect(dispatcher, StringName.fromComptimeLatin1(dispatcher, \"");
    try names.writeEscaped(writer, signal.name);
    try writer.writeAll("\"), p_callable, opt);\n");
    try writer.writeAll("        }\n\n");

    try writer.writeAll("        pub fn disconnect(self: *");
    try names.writeRawIdent(writer, signal.class_name);
    try writer.writeAll(", dispatcher: anytype, p_callable: builtins.Callable) void {\n");
    try writer.writeAll("            self.disconnect(dispatcher, StringName.fromComptimeLatin1(dispatcher, \"");
    try names.writeEscaped(writer, signal.name);
    try writer.writeAll("\"), p_callable);\n");
    try writer.writeAll("        }\n\n");

    try writer.writeAll("        pub fn isConnected(self: *");
    try names.writeRawIdent(writer, signal.class_name);
    try writer.writeAll(", dispatcher: anytype, p_callable: builtins.Callable) bool {\n");
    try writer.writeAll("            return self.isConnected(dispatcher, StringName.fromComptimeLatin1(dispatcher, \"");
    try names.writeEscaped(writer, signal.name);
    try writer.writeAll("\"), p_callable);\n");
    try writer.writeAll("        }\n");
    try custom_code.writeIndented(writer, sections.extensionCode(signal.name), 4);
    try writer.writeAll("    };\n\n");
}

fn writeForwardedSignal(
    writer: *Io.Writer,
    types: *const TypePool,
    signal: *const plan.ClassSignal,
    sections: custom_code.Sections,
) !void {
    try docs.writeInheritedReference(
        writer,
        signal.owner_has_docs,
        signal.origin.inherited.owner,
        signal.zig_name,
        4,
    );
    try writer.writeAll("    pub const ");
    try names.writeRawIdent(writer, signal.zig_name);
    try writer.writeAll(" = struct {\n");
    try writer.writeAll("        pub const signal_name = Extends.");
    try names.writeRawIdent(writer, signal.zig_name);
    try writer.writeAll(".signal_name;\n");

    for (signal.arguments) |argument| {
        try writer.writeAll("        ");
        try names.writeMemberIdent(writer, argument.name);
        try writer.writeAll(": ?");
        try writer.writeAll(argument.type_use.publicZig(types));
        try writer.writeAll(" = null,\n");
    }

    try writer.writeAll("\n");
    try writer.writeAll("        pub fn connect(self: *");
    try names.writeRawIdent(writer, signal.class_name);
    try writer.writeAll(", dispatcher: anytype, p_callable: builtins.Callable, opt: ");
    try writeConnectOptions(writer, signal);
    try writer.writeAll(") enums.Error {\n            return Extends.");
    try names.writeRawIdent(writer, signal.zig_name);
    try writer.writeAll(".connect(@ptrCast(self), dispatcher, p_callable, opt);\n        }\n\n");

    try writer.writeAll("        pub fn disconnect(self: *");
    try names.writeRawIdent(writer, signal.class_name);
    try writer.writeAll(", dispatcher: anytype, p_callable: builtins.Callable) void {\n");
    try writer.writeAll("            return Extends.");
    try names.writeRawIdent(writer, signal.zig_name);
    try writer.writeAll(".disconnect(@ptrCast(self), dispatcher, p_callable);\n        }\n\n");

    try writer.writeAll("        pub fn isConnected(self: *");
    try names.writeRawIdent(writer, signal.class_name);
    try writer.writeAll(", dispatcher: anytype, p_callable: builtins.Callable) bool {\n");
    try writer.writeAll("            return Extends.");
    try names.writeRawIdent(writer, signal.zig_name);
    try writer.writeAll(".isConnected(@ptrCast(self), dispatcher, p_callable);\n        }\n");
    try custom_code.writeIndented(writer, sections.extensionCode(signal.name), 4);
    try writer.writeAll("    };\n\n");
}

fn writeConnectOptions(writer: *Io.Writer, signal: *const plan.ClassSignal) !void {
    if (signal.is_object) {
        try writer.writeAll("ConnectOptions");
    } else {
        try writer.writeAll("Object.ConnectOptions");
    }
}

fn writeClassProperties(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    classes: []const plan.Class,
    planned: *const plan.Class,
    sections: custom_code.Sections,
) !void {
    if (planned.properties.len == 0 and planned.property_exposures.len == 0) return;

    try writer.writeAll("    pub const Properties = struct {\n");
    for (planned.properties) |*property| {
        try writeClassProperty(writer, arena, types, property, sections);
    }
    for (planned.property_exposures) |exposure| {
        const property = plan.exposedProperty(classes, exposure);
        try writeClassProperty(writer, arena, types, &property, sections);
    }
    try custom_code.writeIndented(writer, sections.extensionCode("Properties"), 4);
    try writer.writeAll("    };\n\n");
}

fn writeClassProperty(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    property: *const plan.ClassProperty,
    sections: custom_code.Sections,
) !void {
    const property_type = try names.snake(arena, property.name);
    if (property.origin == .inherited) {
        if (sections.extensionCode(property_type).len == 0) {
            try docs.writeInheritedReference(
                writer,
                property.owner_has_docs,
                property.origin.inherited.owner,
                try names.memberIdent(arena, property.name),
                8,
            );
            try writer.writeAll("        pub const ");
            try names.writeMemberIdent(writer, property.name);
            try writer.writeAll(" = Extends.Properties.");
            try names.writeMemberIdent(writer, property.name);
            try writer.writeAll(";\n");
            return;
        }
    } else {
        try docs.write(writer, arena, property.description, 8, "///");
    }
    try writer.writeAll("        pub const ");
    try names.writeMemberIdent(writer, property.name);
    try writer.writeAll(" = struct {\n");
    try writer.writeAll("            pub const Type = ");
    if (property.type_use) |type_use| {
        try writer.writeAll(types.resolved(type_use.type_id).zig);
    } else {
        try writer.writeAll("builtins.Variant");
    }
    try writer.writeAll(";\n");
    try writer.writeAll("            pub const getter: ?[]const u8 = ");
    try text.writeOptionalString(writer, property.getter);
    try writer.writeAll(";\n");
    try writer.writeAll("            pub const setter: ?[]const u8 = ");
    try text.writeOptionalString(writer, property.setter);
    try writer.writeAll(";\n");
    try writer.writeAll("            pub const index: ?i64 = ");
    if (property.index) |index| {
        try writer.print("{d}", .{index});
    } else {
        try writer.writeAll("null");
    }
    try writer.writeAll(";\n");
    try custom_code.writeIndented(writer, sections.extensionCode(property_type), 4);
    try writer.writeAll("        };\n\n");
}

fn writeClassEnum(
    writer: *Io.Writer,
    arena: Allocator,
    class_enum: *const plan.ClassEnum,
    sections: custom_code.Sections,
) !void {
    try enum_emit.writeWithExtra(writer, arena, class_enum, 4, sections.extensionCode(class_enum.zig_name));
}

fn writeOwnMethod(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    cache: *NameCache,
    class_name: []const u8,
    method: *const plan.ClassMethod,
    sections: custom_code.Sections,
    override_name: ?[]const u8,
    imports: *ImportSet,
) !void {
    const method_pascal = try names.pascal(arena, method.name);

    const has_options = method.has_options;
    if (has_options) try writeOptions(writer, arena, types, method, method_pascal, sections);

    try docs.write(writer, arena, method.description, 4, "///");
    try writer.writeAll("    pub fn ");
    if (override_name) |name| {
        try names.writeRawIdent(writer, name);
    } else {
        try common.writeMethod(writer, method.name);
    }
    try writer.writeAll("(");
    if (!method.is_static) {
        try writer.writeAll("self: *");
        if (method.is_const) try writer.writeAll("const ");
        try names.writeRawIdent(writer, class_name);
        try writer.writeAll(", dispatcher: anytype");
    } else {
        try writer.writeAll("dispatcher: anytype");
    }
    for (method.arguments) |argument| {
        if (argument.default != null) continue;
        try writer.writeAll(", ");
        try names.writeArgNameCached(cache, writer, argument.name, 0);
        try writer.writeAll(": ");
        try writer.writeAll(argument.type_use.publicZig(types));
    }
    if (has_options) {
        try writer.writeAll(", opt: ");
        try writer.writeAll(method_pascal);
        try writer.writeAll("Options");
    }
    try writer.writeAll(") ");
    try writer.writeAll(method.returns.type_use.publicZig(types));
    const return_scalar = method.returns.type_use.scalar;
    try writer.writeAll(" {\n");

    for (method.arguments) |argument| {
        const default = argument.default orelse continue;
        if (default.inline_default) continue;
        try writer.writeAll(if (default.needs_deinit) "        var " else "        const ");
        try names.writePrefixedIdent(writer, "actual_", argument.name);
        try writer.writeAll(" = opt.");
        try names.writeMemberIdent(writer, argument.name);
        try writer.writeAll(" orelse ");
        const parsed_default = try default_emit.writeClassDefault(writer, types, default, argument.type_use);
        try writer.writeAll(";\n");
        if (!parsed_default) {
            diagnostics.warn(
                .default_not_reconstructed,
                .of(.class, class_name),
                "class {s}.{s}({s}): could not reconstruct default value `{s}` of type `{s}`; the generated default is omitted",
                .{ class_name, method.name, argument.name, default.value, argument.type },
            );
        }
        if (default.needs_deinit) {
            try writer.writeAll("        defer if (opt.");
            try names.writeMemberIdent(writer, argument.name);
            try writer.writeAll(" == null) ");
            try names.writePrefixedIdent(writer, "actual_", argument.name);
            try writer.writeAll(".deinit(dispatcher);\n");
        }
    }

    try writer.print("        var args: [{d}]interface.ConstTypePtr = undefined;\n", .{method.arguments.len});
    for (method.arguments, 0..) |argument, index| {
        const source = try argSource(arena, cache, argument.name, argument.default);
        const resolved_argument = types.resolved(argument.type_use.type_id);
        switch (resolved_argument.ref) {
            .enum_ref => |info| {
                if (info.bitfield) {
                    try abi_emit.writeBitfieldArgSlot(writer, info.bitfield_bits, index, "        ", source);
                } else {
                    try writer.print("        const arg{d}_slot: i64 = @backingInt({s});\n", .{ index, source });
                }
                try writer.print("        args[{d}] = @ptrCast(&arg{d}_slot);\n", .{ index, index });
            },
            else => if (argument.type_use.scalar) |scalar_value| {
                try abi_emit.writeArgSlot(writer, scalar_value, index, "        ", source);
            } else {
                try writer.print("        args[{d}] = @ptrCast(&{s});\n", .{ index, source });
            },
        }
    }

    const resolved_return = types.resolved(method.returns.type_use.type_id);
    const enum_return: ?type_ref.EnumInfo = switch (resolved_return.ref) {
        .enum_ref => |info| info,
        else => null,
    };
    if (enum_return) |info| {
        if (info.bitfield) {
            try abi_emit.writeBitfieldResultSlot(writer, info.bitfield_bits, "        ");
        } else {
            try writer.writeAll("        var result: i64 = undefined;\n");
        }
    } else if (return_scalar) |scalar_value| {
        try abi_emit.writeResultSlot(writer, scalar_value, "        ");
    } else if (!resolved_return.ref.isVoid()) {
        const return_zig = method.returns.type_use.publicZig(types);
        try writer.writeAll("        var result: ");
        try writer.writeAll(return_zig);
        try writer.writeAll(" = ");
        if (resolved_return.ref.isClassPtr() and method.returns.is_refcounted_class) {
            try writer.writeAll("null");
        } else {
            try result_init.writeResultInitializer(writer, method.returns.type_use.result_init, return_zig, "dispatcher");
        }
        try writer.writeAll(";\n");
    }

    imports.interface = true;
    imports.lazy = true;
    try writeMethodBind(writer, class_name, method);
    try writer.writeAll("        dispatcher.dispatch(.object_method_bind_ptrcall, .{ method_bind, ");
    if (method.is_static) {
        try writer.writeAll("null");
    } else {
        try writer.writeAll(if (method.is_const) "@ptrCast(@constCast(self))" else "@ptrCast(self)");
    }
    try writer.writeAll(", @ptrCast(&args), ");
    if (resolved_return.ref.isVoid()) {
        try writer.writeAll("null");
    } else {
        try writer.writeAll("@ptrCast(&result)");
    }
    try writer.writeAll(" });\n");

    if (return_scalar) |scalar_value| {
        try abi_emit.writeReturnSlot(writer, scalar_value, "        ");
    } else switch (resolved_return.ref) {
        .void => {},
        .enum_ref => |info| {
            if (info.bitfield) {
                try abi_emit.writeBitfieldReturnSlot(writer, info.bitfield_bits, "        ");
            } else {
                try writer.writeAll("        return @fromBackingInt(@intCast(result));\n");
            }
        },
        else => try writer.writeAll("        return result;\n"),
    }
    try writer.writeAll("    }\n");
}

fn writeVarargMethod(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    cache: *NameCache,
    class_name: []const u8,
    method: *const plan.ClassMethod,
    imports: *ImportSet,
) !void {
    const fixed_count = method.arguments.len;

    try docs.write(writer, arena, method.description, 4, "///");
    try writer.writeAll("    pub fn ");
    try common.writeMethod(writer, method.name);
    try writer.writeAll("(");
    if (!method.is_static) {
        try writer.writeAll("self: *");
        if (method.is_const) try writer.writeAll("const ");
        try names.writeRawIdent(writer, class_name);
        try writer.writeAll(", dispatcher: anytype");
    } else {
        try writer.writeAll("dispatcher: anytype");
    }
    for (method.arguments) |argument| {
        try writer.writeAll(", ");
        try names.writeArgNameCached(cache, writer, argument.name, 0);
        try writer.writeAll(": ");
        try writer.writeAll(argument.type_use.publicZig(types));
    }
    try writer.writeAll(", vargs: anytype) ");
    try writer.writeAll(method.returns.type_use.publicZig(types));
    try writer.writeAll(" {\n");

    if (fixed_count != 0) {
        try writer.print("        var fixed: [{d}]builtins.Variant = undefined;\n", .{fixed_count});
        for (method.arguments, 0..) |argument, index| {
            const resolved = types.resolved(argument.type_use.type_id);
            try writer.print("        fixed[{d}] = ", .{index});
            if (resolved.ref.isClassPtr()) {
                if (resolved.ref.class_ptr.nullable) {
                    unreachable;
                }
                try writer.writeAll("builtins.Variant.borrow(dispatcher, ");
                try writer.writeAll(resolved.zig[1..]);
                try writer.writeAll(", ");
                try names.writeArgNameCached(cache, writer, argument.name, 0);
                try writer.writeAll(");\n");
            } else if (resolved.ref.isVariant()) {
                try names.writeArgNameCached(cache, writer, argument.name, 0);
                try writer.writeAll(";\n");
            } else {
                try writer.writeAll("builtins.Variant.borrow(dispatcher, @TypeOf(");
                try names.writeArgNameCached(cache, writer, argument.name, 0);
                try writer.writeAll("), &");
                try names.writeArgNameCached(cache, writer, argument.name, 0);
                try writer.writeAll(");\n");
            }
        }
        try writer.print("        var args: [{d} + vargs.len]*builtins.Variant = undefined;\n", .{fixed_count});
        for (0..fixed_count) |index| {
            try writer.print("        args[{d}] = &fixed[{d}];\n", .{ index, index });
        }
    } else {
        try writer.writeAll("        var args: [vargs.len]*builtins.Variant = undefined;\n");
    }
    try writer.writeAll("        inline for (0..vargs.len) |i| {\n");
    try writer.writeAll("            if (@TypeOf(vargs[i]) != builtins.Variant) @compileError(\"vargs: should only contain 'Variant' types.\");\n");
    try writer.print("            args[{d} + i] = @constCast(&vargs[i]);\n", .{fixed_count});
    try writer.writeAll("        }\n");

    var result_is_void = false;
    const resolved_return = types.resolved(method.returns.type_use.type_id);
    if (resolved_return.ref.isVoid()) {
        result_is_void = true;
    } else {
        imports.interface = true;
        try writer.writeAll("        var result: builtins.Variant = builtins.Variant.nil;\n");
        try writer.writeAll("        var err: interface.CallError = undefined;\n");
    }

    imports.lazy = true;
    try writeMethodBind(writer, class_name, method);
    try writer.writeAll("        dispatcher.dispatch(.object_method_bind_call, .{ method_bind, ");
    if (method.is_static) {
        try writer.writeAll("null");
    } else {
        try writer.writeAll(if (method.is_const) "@ptrCast(@constCast(self))" else "@ptrCast(self)");
    }
    try writer.writeAll(", @ptrCast(&args), @intCast(args.len), ");
    if (result_is_void) {
        try writer.writeAll("null");
    } else {
        try writer.writeAll("@ptrCast(&result)");
    }
    try writer.writeAll(", ");
    if (result_is_void) {
        try writer.writeAll("null");
    } else {
        try writer.writeAll("&err");
    }
    try writer.writeAll(" });\n");

    switch (resolved_return.ref) {
        .void => {},
        .variant => try writer.writeAll("        return result;\n"),
        .enum_ref => |info| {
            if (info.bitfield) {
                try writer.print("        return @bitCast(@as(u{d}, @intCast(result.asInt())));\n", .{info.bitfield_bits});
            } else {
                try writer.writeAll("        return @fromBackingInt(@intCast(result.asInt()));\n");
            }
        },
        else => {
            unreachable;
        },
    }
    try writer.writeAll("    }\n");
}

fn writeMethodBind(
    writer: *Io.Writer,
    class_name: []const u8,
    method: *const plan.ClassMethod,
) !void {
    try writer.writeAll("        const method_bind = lazy.MethodBind(\"");
    try names.writeEscaped(writer, class_name);
    try writer.writeAll("\", \"");
    try names.writeEscaped(writer, method.name);
    try writer.print("\", {d}, &.{{", .{method.hash});
    for (method.hash_compatibility, 0..) |hash, index| {
        if (index != 0) try writer.writeAll(", ");
        try writer.print("{d}", .{hash});
    }
    try writer.writeAll("}).get(dispatcher);\n");
}

fn writeInheritedReference(writer: *Io.Writer, method: *const plan.ClassMethod) !void {
    const inherited = method.origin.inherited;
    var symbol_buffer: [160]u8 = undefined;
    var symbol_writer: Io.Writer = .fixed(&symbol_buffer);
    const symbol = if (inherited.wrapper_name) |name|
        name
    else blk: {
        try common.writeMethod(&symbol_writer, method.name);
        break :blk symbol_writer.buffered();
    };
    try docs.writeInheritedReference(writer, method.owner_has_docs, inherited.class_name, symbol, 4);
}

fn writeForwardedMethod(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    cache: *NameCache,
    class_name: []const u8,
    method: *const plan.ClassMethod,
    wrapper_name: ?[]const u8,
) !void {
    const inherited = method.origin.inherited;
    const method_pascal = try names.pascal(arena, method.name);
    const has_options = method.has_options;

    try writeInheritedReference(writer, method);
    try writer.writeAll("    pub inline fn ");
    if (wrapper_name) |name| {
        try names.writeRawIdent(writer, name);
    } else {
        try common.writeMethod(writer, method.name);
    }
    try writer.writeAll("(");
    if (!method.is_static) {
        try writer.writeAll("self: *");
        if (method.is_const) try writer.writeAll("const ");
        try names.writeRawIdent(writer, class_name);
        try writer.writeAll(", dispatcher: anytype");
    } else {
        try writer.writeAll("dispatcher: anytype");
    }
    for (method.arguments) |argument| {
        if (argument.default != null) continue;
        try writer.writeAll(", ");
        try names.writeArgNameCached(cache, writer, argument.name, 0);
        try writer.writeAll(": ");
        try writer.writeAll(argument.type_use.publicZig(types));
    }
    if (has_options) {
        try writer.writeAll(", opt: ");
        try names.writeRawIdent(writer, inherited.class_name);
        try writer.writeAll(".");
        try writer.writeAll(method_pascal);
        try writer.writeAll("Options");
    }
    try writer.writeAll(") ");
    try writer.writeAll(method.returns.type_use.publicZig(types));

    try writer.writeAll(" {\n        return ");
    try names.writeRawIdent(writer, inherited.class_name);
    try writer.writeAll(".");
    if (inherited.wrapper_name) |name| {
        try names.writeRawIdent(writer, name);
    } else {
        try common.writeMethod(writer, method.name);
    }
    try writer.writeAll("(");
    if (!method.is_static) {
        try writer.writeAll("@ptrCast(self), ");
    }
    try writer.writeAll("dispatcher");
    for (method.arguments) |argument| {
        if (argument.default != null) continue;
        try writer.writeAll(", ");
        try names.writeArgNameCached(cache, writer, argument.name, 0);
    }
    if (has_options) try writer.writeAll(", opt");
    try writer.writeAll(");\n    }\n\n");
}

fn writeForwardedVarargMethod(
    writer: *Io.Writer,
    types: *const TypePool,
    cache: *NameCache,
    class_name: []const u8,
    method: *const plan.ClassMethod,
) !void {
    const inherited = method.origin.inherited;

    try writeInheritedReference(writer, method);
    try writer.writeAll("    pub inline fn ");
    try common.writeMethod(writer, method.name);
    try writer.writeAll("(");
    if (!method.is_static) {
        try writer.writeAll("self: *");
        if (method.is_const) try writer.writeAll("const ");
        try names.writeRawIdent(writer, class_name);
        try writer.writeAll(", dispatcher: anytype");
    } else {
        try writer.writeAll("dispatcher: anytype");
    }
    for (method.arguments) |argument| {
        try writer.writeAll(", ");
        try names.writeArgNameCached(cache, writer, argument.name, 0);
        try writer.writeAll(": ");
        try writer.writeAll(argument.type_use.publicZig(types));
    }
    try writer.writeAll(", vargs: anytype) ");
    try writer.writeAll(method.returns.type_use.publicZig(types));

    try writer.writeAll(" {\n        return ");
    try names.writeRawIdent(writer, inherited.class_name);
    try writer.writeAll(".");
    try common.writeMethod(writer, method.name);
    try writer.writeAll("(");
    if (!method.is_static) {
        try writer.writeAll("@ptrCast(self), ");
    }
    try writer.writeAll("dispatcher");
    for (method.arguments) |argument| {
        try writer.writeAll(", ");
        try names.writeArgNameCached(cache, writer, argument.name, 0);
    }
    try writer.writeAll(", vargs);\n    }\n\n");
}

fn writeOptions(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    method: *const plan.ClassMethod,
    method_pascal: []const u8,
    sections: custom_code.Sections,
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
        try writer.writeAll(argument.type_use.publicZig(types));
        if (default.inline_default) {
            try writer.writeAll(" = ");

            try writer.writeAll(default.inline_zig.?);
        } else {
            try writer.writeAll(" = null");
        }
        try writer.writeAll(",\n");
    }
    const options_type = try std.fmt.allocPrint(arena, "{s}Options", .{method_pascal});
    try custom_code.writeIndented(writer, sections.extensionCode(options_type), 4);
    try writer.writeAll("    };\n\n");
}

fn argSource(
    arena: Allocator,
    cache: *NameCache,
    argument_name: []const u8,
    default: ?plan.Default,
) ![]const u8 {
    var buf: [200]u8 = undefined;
    var fixed: Io.Writer = .fixed(&buf);
    if (default) |decision| {
        if (decision.inline_default) {
            try fixed.writeAll("opt.");
            try names.writeMemberIdent(&fixed, argument_name);
        } else {
            try names.writePrefixedIdent(&fixed, "actual_", argument_name);
        }
    } else {
        try names.writeArgNameCached(cache, &fixed, argument_name, 0);
    }
    return arena.dupe(u8, fixed.buffered());
}

const ImportSet = struct {
    interface: bool = false,

    lazy: bool = false,
};

fn customCodeUsesInterface(sections: custom_code.Sections) bool {
    if (std.mem.indexOf(u8, sections.imports, "interface") != null) return true;
    for (sections.methods) |section| {
        if (std.mem.indexOf(u8, section.code, "interface") != null) return true;
    }
    for (sections.replacements) |section| {
        if (std.mem.indexOf(u8, section.code, "interface") != null) return true;
    }
    for (sections.extensions) |section| {
        if (std.mem.indexOf(u8, section.code, "interface") != null) return true;
    }
    return false;
}

fn writeImports(
    writer: *Io.Writer,
    planned: *const plan.Class,
    imports: *const ImportSet,
) !void {
    const prefix = planned.root_prefix;
    try writer.print("const builtins = @import(\"{s}builtins/builtins.zig\");\n", .{prefix});
    try writer.print("const enums = @import(\"{s}enums.zig\");\n", .{prefix});
    try writer.print("const constants = @import(\"{s}constants.zig\");\n", .{prefix});
    if (imports.interface) try writer.print("const interface = @import(\"{s}interface.zig\");\n", .{prefix});
    if (imports.lazy) try writer.print("const lazy = @import(\"{s}lazy.zig\");\n", .{prefix});
    if (planned.imports.native) try writer.print("const native = @import(\"{s}native.zig\");\n", .{prefix});
    try writer.writeAll("const StringName = builtins.StringName;\n");
    try writer.writeAll("const std = @import(\"std\");\n");

    if (!std.mem.eql(u8, planned.zig_class_name, planned.name)) {
        try writer.print("const {s} = {s};\n", .{ planned.zig_class_name, planned.name });
    }

    for (planned.imports.entries) |entry| {
        if (std.mem.eql(u8, entry.name, planned.name)) continue;
        try writer.print("const {s} = @import(\"{s}\").{s};\n", .{ entry.zig_name, entry.path, entry.name });
    }
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const generated_header = "// Generated by bindgen. Do not edit.\n\n";

const diagnostics = @import("../diagnostics.zig");
const aggregator = @import("../emit/aggregator.zig");
const docs = @import("../emit/docs.zig");
const imports_mod = @import("../emit/imports.zig");
const name_cache = @import("../emit/name_cache.zig");
const stream_mod = @import("../emit/stream.zig");

const NameCache = name_cache.NameCache;
const text = @import("../emit/text.zig");
const names = @import("../model/names.zig");
const type_pool = @import("../model/types/pool.zig");
const TypePool = type_pool.TypePool;
const type_ref = @import("../model/types/ref.zig");
const Options = @import("Options.zig");
const abi_emit = @import("abi_emit.zig");
const class_templates = @import("class_templates.zig");
const common = @import("common.zig");
const custom_code = @import("custom.zig");
const default_emit = @import("default_emit.zig");
const enum_emit = @import("enum_emit.zig");
const plan = @import("plan.zig");
const result_init = @import("result_init.zig");
const template_mod = @import("templates.zig");
const variant_support = @import("variant_support.zig");
