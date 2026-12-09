pub fn prepare(arena: Allocator, io: Io, options: Options) ![]const u8 {
    const classes_dir = try std.fs.path.join(arena, &.{ options.output_dir, "classes" });
    Io.Dir.cwd().createDirPath(io, classes_dir) catch |err| {
        std.log.err("Failed to create codegen classes directory `{s}`: {}", .{ classes_dir, err });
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
            std.log.err("Failed to create codegen class directory `{s}`: {}", .{ dir, err });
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
    const file = try createFile(io, path);
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(path, "codegen class aggregator");
    const writer = stream.writer();

    try aggregator.writePerApiTypeModule(writer, generated_header, entries.items);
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
    const file = try createFile(io, path);
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(path, "codegen classes aggregator");
    const writer = stream.writer();

    try aggregator.writeRootClassModule(writer, generated_header, api_types.items, outside.items);
}

fn createFile(io: Io, path: []const u8) !Io.File {
    return Io.Dir.cwd().createFile(io, path, .{}) catch |err| {
        std.log.err("Failed to create codegen file `{s}`: {}", .{ path, err });
        return err;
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
    const custom = (try custom_code.read(arena, io, planned.custom_path, options.custom_cache)) orelse custom_code.Sections{};
    const binding_class_path = planned.binding_path;
    const full_path = try std.fs.path.join(arena, &.{ options.output_dir, planned.path });
    const file = try createFile(io, full_path);
    defer file.close(io);

    var stream: stream_mod.Stream = .{};
    stream.init(io, file);
    defer stream.flushAndLog(full_path, "codegen class file");
    const writer = stream.writer();

    var imports: ImportSet = .{};
    const class_name = planned.name;
    try writer.writeAll(generated_header);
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

    try writeClassConstants(writer, arena, classes, planned, binding_class_path);
    try writeClassEnums(writer, planned.enums);

    if (planned.is_instantiable and !planned.is_singleton) {
        try writeConstruct(
            writer,
            planned.name,
            binding_class_path,
            planned.is_refcounted,
            &imports,
            options.api.strip_deprecation,
        );
    }

    try writeVirtuals(writer, arena, types, classes, planned);
    try writeClassSignals(writer, arena, types, classes, planned, &imports);
    try writeProperties(writer, arena, types, classes, planned);

    var emitted_code_names: std.ArrayList([]const u8) = .empty;
    var emitted_static: std.ArrayList(bool) = .empty;

    var cache: NameCache = .init(arena);
    for (planned.methods) |*method| {
        try emitMethod(
            writer,
            arena,
            types,
            &cache,
            planned,
            method,
            &imports,
            &custom,
            &active_templates,
            binding_class_path,
        );
        try emitted_code_names.append(arena, method.zig_name);
        try emitted_static.append(arena, method.is_static);
    }
    for (planned.method_exposures) |exposure| {
        const method = plan.exposedMethod(classes, exposure);
        try emitMethod(
            writer,
            arena,
            types,
            &cache,
            planned,
            &method,
            &imports,
            &custom,
            &active_templates,
            binding_class_path,
        );
        try emitted_code_names.append(arena, method.zig_name);
        try emitted_static.append(arena, method.is_static);
    }

    for (active_templates.list(.class)) |template| {
        if (template.kind != .artifact) continue;
        const rendered = try template_mod.render(arena, template, .{
            .artifact = .class,
            .method = template.method,
            .class_name = planned.name,
            .binding_class = binding_class_path,
            .api_type = planned.api_type,
        });
        try custom_code.writeIndented(writer, rendered, 4);
    }

    for (custom.methods) |section| {
        try custom_code.writeIndented(writer, section.code, 4);
    }

    try function_metadata.write(
        writer,
        emitted_code_names.items,
        emitted_static.items,
        class_name,
        false,
        4,
    );

    try writer.writeAll("};\n\n");
    try writeImports(writer, planned, &imports, options);
    try custom_code.writeRaw(writer, custom.imports);
}

fn writeConstruct(
    writer: *Io.Writer,
    class_name: []const u8,
    binding_class_path: []const u8,
    is_refcounted: bool,
    imports: *ImportSet,
    strip_deprecation: bool,
) !void {
    imports.construct = true;
    try writer.print("    pub const construct = construct_mod.Construct(@This());\n", .{});
    const handle = if (is_refcounted) "Ref" else "Owned";
    if (!strip_deprecation) {
        imports.ownership = true;
        try writeConstructMethod(writer, class_name, binding_class_path, handle, "constructLegacy");
    }
}

fn writeConstructMethod(
    writer: *Io.Writer,
    class_name: []const u8,
    binding_class_path: []const u8,
    handle: []const u8,
    method: []const u8,
) !void {
    try writer.print("    pub inline fn {s}() ownership.{s}(", .{ method, handle });
    try names.writeRawIdent(writer, class_name);
    try writer.writeAll(") {\n        const value = ");
    try writer.writeAll("bindings.");
    try writer.writeAll(binding_class_path);
    try writer.print(".{s}(dispatcher.default());\n", .{method});
    try writer.print("        return ownership.{s}(", .{handle});
    try names.writeRawIdent(writer, class_name);
    try writer.writeAll("){ .ptr = if (value) |ptr| @ptrCast(ptr) else null };\n    }\n\n");
}

fn writeClassConstants(
    writer: *Io.Writer,
    arena: Allocator,
    classes: []const plan.Class,
    planned: *const plan.Class,
    binding_class_path: []const u8,
) !void {
    for (planned.constants) |*constant| {
        switch (constant.origin) {
            .own => try docs.write(writer, arena, constant.description, 4, "///"),
            .inherited => |inherited| try docs.writeInheritedReference(
                writer,
                constant.owner_has_docs,
                inherited.owner,
                try names.constant(arena, constant.name),
                4,
            ),
        }
        try writer.writeAll("    pub const ");
        try names.writeConstant(writer, constant.name);
        try writer.writeAll(" = bindings.");
        try writer.writeAll(binding_class_path);
        try writer.writeAll(".");
        try names.writeConstant(writer, constant.name);
        try writer.writeAll(";\n");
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
        try names.writeConstant(writer, constant.name);
        try writer.writeAll(" = bindings.");
        try writer.writeAll(binding_class_path);
        try writer.writeAll(".");
        try names.writeConstant(writer, constant.name);
        try writer.writeAll(";\n");
    }
    if (planned.constants.len != 0 or planned.constant_exposures.len != 0) try writer.writeAll("\n");
}

fn writeClassEnums(
    writer: *Io.Writer,
    enums: []const plan.ClassEnum,
) !void {
    for (enums) |*class_enum| {
        try writer.writeAll("    pub const ");
        try names.writeTypeName(writer, class_enum.name);
        try writer.writeAll(" = bindings.");
        try writer.writeAll(class_enum.binding_path);
        try writer.writeAll(".");
        try names.writeTypeName(writer, class_enum.name);
        try writer.writeAll(";\n");
    }
    if (enums.len != 0) try writer.writeAll("\n");
}

fn writeVirtuals(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    classes: []const plan.Class,
    planned: *const plan.Class,
) !void {
    if (planned.virtuals.len == 0 and planned.virtual_exposures.len == 0) return;

    try writer.writeAll("    pub const Virtual = struct {\n");
    try writeVirtualGroup(writer, arena, types, classes, planned, true);
    try writeVirtualGroup(writer, arena, types, classes, planned, false);
    try writeVirtualMeta(writer, classes, planned);
    try writer.writeAll("    };\n\n");
}

fn writeVirtualMeta(
    writer: *Io.Writer,
    classes: []const plan.Class,
    planned: *const plan.Class,
) !void {
    try writer.writeAll("        pub const Meta = struct {\n");
    for ([_]bool{ true, false }) |required| {
        for (planned.virtuals) |*virtual| {
            if (virtual.required != required) continue;
            try writeVirtualMetaEntry(writer, virtual);
        }
        for (planned.virtual_exposures) |exposure| {
            const virtual = plan.exposedVirtual(classes, exposure);
            if (virtual.required != required) continue;
            try writeVirtualMetaEntry(writer, &virtual);
        }
    }
    try writer.writeAll("        };\n\n");
}

fn writeVirtualMetaEntry(writer: *Io.Writer, virtual: *const plan.ClassVirtual) !void {
    try writer.writeAll("            pub const ");
    try names.writeRawIdent(writer, virtual.zig_name);
    if (virtual.owner_zig_name) |owner_name| {
        try writer.writeAll(" = Extends.Virtual.Meta.");
        try names.writeRawIdent(writer, owner_name);
        try writer.writeAll(";\n");
    } else {
        try writer.print(" = .{{ .hash = {d}, .static = {}, .godot_name = \"", .{ virtual.hash, virtual.is_static });
        try names.writeEscaped(writer, virtual.name);
        try writer.writeAll("\" };\n");
    }
}

fn writeVirtualGroup(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    classes: []const plan.Class,
    planned: *const plan.Class,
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
        try writeTypeUse(writer, types, argument.type_use);
    }
    try writer.writeAll(") callconv(.c) ");
    try writeTypeUse(writer, types, virtual.returns.*);
    try writer.writeAll(";\n");
}
fn writeSignals(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    signals: []const plan.ClassSignal,
    imports: *ImportSet,
) !void {
    for (signals) |*signal| try writeSignal(writer, arena, types, signal, imports);
}

fn writeClassSignals(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    classes: []const plan.Class,
    planned: *const plan.Class,
    imports: *ImportSet,
) !void {
    try writeSignals(writer, arena, types, planned.signals, imports);
    for (planned.signal_exposures) |exposure| {
        const signal = plan.exposedSignal(classes, exposure);
        try writeSignal(writer, arena, types, &signal, imports);
    }
    // One instance-bound `signal` handle covers own and inherited descriptors.
    if (imports.signal) try writer.print("    pub const signal = signal_mod.signal;\n\n", .{});
}

fn writeSignal(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    signal: *const plan.ClassSignal,
    imports: *ImportSet,
) !void {
    // The shared `signal` method also needs the signal core.
    imports.signal = true;
    if (signal.origin == .inherited) {
        try docs.writeInheritedReference(
            writer,
            signal.owner_has_docs,
            signal.origin.inherited.owner,
            signal.zig_name,
            4,
        );
        try writer.writeAll("    pub const ");
        try names.writeRawIdent(writer, signal.zig_name);
        try writer.writeAll(" = Extends.");
        try names.writeRawIdent(writer, signal.zig_name);
        try writer.writeAll(";\n\n");
        return;
    }
    try docs.write(writer, arena, signal.description, 4, "///");
    try writer.writeAll("    pub const ");
    try names.writeRawIdent(writer, signal.zig_name);
    try writer.writeAll(" = signal_mod.Signal(\"");
    try names.writeEscaped(writer, signal.name);
    if (signal.arguments.len == 0) {
        try writer.writeAll("\", .{});\n\n");
    } else {
        try writer.writeAll("\", .{\n");
        for (signal.arguments) |argument| {
            try writer.writeAll("        .{ \"");
            try names.writeEscaped(writer, argument.name);
            try writer.writeAll("\", ");
            if (argument.borrowed_object) try writer.writeAll("?");
            try writeTypeUse(writer, types, argument.type_use);
            try writer.writeAll(" },\n");
        }
        try writer.writeAll("    });\n\n");
    }
}

fn writeProperties(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    classes: []const plan.Class,
    planned: *const plan.Class,
) !void {
    if (planned.properties.len == 0 and planned.property_exposures.len == 0) return;

    try writer.writeAll("    pub const Properties = struct {\n");
    for (planned.properties) |*property| {
        try writeProperty(writer, arena, types, property);
    }
    for (planned.property_exposures) |exposure| {
        const property = plan.exposedProperty(classes, exposure);
        try writeProperty(writer, arena, types, &property);
    }
    try writer.writeAll("    };\n\n");
}

fn writeProperty(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    property: *const plan.ClassProperty,
) !void {
    if (property.origin == .inherited) {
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
    try docs.write(writer, arena, property.description, 8, "///");
    try writer.writeAll("        pub const ");
    try names.writeMemberIdent(writer, property.name);
    try writer.writeAll(" = struct {\n            pub const Type = ");
    if (property.type_use) |type_use| {
        const resolved = types.resolved(type_use.type_id);
        try writer.writeAll(resolved.zig);
    } else {
        try writer.writeAll("builtins.Variant");
    }
    try writer.writeAll(";\n");
    try writer.writeAll("            pub const getter: ?[]const u8 = ");
    try text.writeOptionalString(writer, property.getter);
    try writer.writeAll(";\n            pub const setter: ?[]const u8 = ");
    try text.writeOptionalString(writer, property.setter);
    try writer.writeAll(";\n            pub const index: ?i64 = ");
    if (property.index) |index| {
        try writer.print("{d}", .{index});
    } else {
        try writer.writeAll("null");
    }
    try writer.writeAll(";\n        };\n\n");
}

fn emitMethod(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    cache: *NameCache,
    planned: *const plan.Class,
    method: *const plan.ClassMethod,
    imports: *ImportSet,
    custom_sections: *const custom_code.Sections,
    templates: *const template_mod.Set,
    binding_class_path: []const u8,
) !void {
    if (method.is_virtual) {
        const overridden = try writeOverride(
            writer,
            arena,
            planned,
            method,
            custom_sections,
            templates,
            binding_class_path,
        );
        if (overridden) return;
        if (method.origin == .inherited) {
            try writeForwardedMethod(writer, types, cache, planned, method, imports);
            return;
        }
        try writeVirtualWrapper(writer, arena, types, cache, planned, method, imports);
        return;
    }
    if (method.is_vararg) {
        const overridden = try writeOverride(
            writer,
            arena,
            planned,
            method,
            custom_sections,
            templates,
            binding_class_path,
        );
        if (overridden) return;
        if (method.origin == .inherited) {
            try writeForwardedMethod(writer, types, cache, planned, method, imports);
            return;
        }
        try writeVarargMethod(writer, arena, types, cache, planned, method, imports);
        return;
    }
    try writeMethod(
        writer,
        arena,
        types,
        cache,
        planned,
        method,
        imports,
        custom_sections,
        templates,
        binding_class_path,
    );
}

fn writeOverride(
    writer: *Io.Writer,
    arena: Allocator,
    planned: *const plan.Class,
    method: *const plan.ClassMethod,
    custom_sections: *const custom_code.Sections,
    templates: *const template_mod.Set,
    binding_class_path: []const u8,
) !bool {
    return overrides.write(writer, arena, custom_sections, templates, method.zig_name, .{
        .artifact = .class,
        .method = method.name,
        .class_name = planned.name,
        .binding_class = binding_class_path,
        .api_type = planned.api_type,
    }, 4);
}

fn writeMethod(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    cache: *NameCache,
    planned: *const plan.Class,
    method: *const plan.ClassMethod,
    imports: *ImportSet,
    custom_sections: *const custom_code.Sections,
    templates: *const template_mod.Set,
    binding_class_path: []const u8,
) !void {
    if (method.options) |options| {
        if (method.origin == .own) {
            try writeOptions(writer, arena, types, planned, options);
        }
    }
    const overridden = try writeOverride(
        writer,
        arena,
        planned,
        method,
        custom_sections,
        templates,
        binding_class_path,
    );
    if (overridden) return;

    if (method.origin == .inherited) {
        try writeForwardedMethod(writer, types, cache, planned, method, imports);
        return;
    }

    try docs.write(writer, arena, method.description, 4, "///");
    try writer.writeAll("    pub inline fn ");
    try names.writeMethod(writer, method.name);
    try writer.writeAll("(");
    var first_arg = true;
    if (!method.is_static) {
        try writer.writeAll("self: *");
        if (method.is_const) try writer.writeAll("const ");
        try names.writeRawIdent(writer, planned.name);
        first_arg = false;
    }
    for (method.arguments) |argument| {
        if (argument.default_value != null) continue;
        if (!first_arg) try writer.writeAll(", ");
        first_arg = false;
        try names.writeArgName(writer, argument.name, 0);
        try writer.writeAll(": ");
        try writeTypeUse(writer, types, argument.type_use);
    }
    if (method.options) |options| {
        if (!first_arg) try writer.writeAll(", ");
        first_arg = false;
        try writer.writeAll("opt: ");
        if (method.origin == .inherited) {
            const owner = method.origin.inherited;
            try names.writeRawIdent(writer, owner.owner_zig);
            try writer.writeAll(".");
        }
        try writer.writeAll(options.name);
        try writer.writeAll("Options");
    }
    try writer.writeAll(") ");
    try writeReturnType(writer, types, imports, method.returns);
    try writer.writeAll(" {\n");

    const returns_void = isVoidReturn(types, method.returns);
    if (returns_void) {
        try writer.writeAll("        ");
    } else {
        try writer.writeAll("        const result = ");
    }
    try writeBindingClassPath(writer, planned);
    try writer.writeAll(".");
    try names.writeMethod(writer, method.name);
    try writer.writeAll("(");
    var first = true;
    if (!method.is_static) {
        try writer.writeAll("@ptrCast(self)");
        first = false;
    }
    if (!first) try writer.writeAll(", ");
    try writer.writeAll("dispatcher.default()");
    first = false;
    for (method.arguments) |argument| {
        if (argument.default_value != null) continue;
        if (!first) try writer.writeAll(", ");
        first = false;
        try writeConvertedArgument(writer, arena, types, cache, argument);
    }
    if (method.options != null) {
        if (!first) try writer.writeAll(", ");
        try writer.writeAll("opt.toBinding()");
    }
    try writer.writeAll(");\n");

    if (!returns_void) {
        try writer.writeAll("        return ");
        try writeReturnValue(writer, types, method.returns, "result");
        try writer.writeAll(";\n");
    }
    try writer.writeAll("    }\n\n");
}

fn namesArg(arena: Allocator, cache: *NameCache, name: []const u8, index: usize) ![]const u8 {
    _ = index;
    var buf: [160]u8 = undefined;
    var fixed: Io.Writer = .fixed(&buf);
    try names.writeArgNameCached(cache, &fixed, name, 0);
    return arena.dupe(u8, fixed.buffered());
}

fn writeInheritedReference(writer: *Io.Writer, method: *const plan.ClassMethod) !void {
    const inherited = method.origin.inherited;
    var symbol_buffer: [160]u8 = undefined;
    var symbol_writer: Io.Writer = .fixed(&symbol_buffer);
    const symbol = if (inherited.wrapper_zig) |name|
        name
    else blk: {
        try names.writeMethod(&symbol_writer, method.name);
        break :blk symbol_writer.buffered();
    };
    try docs.writeInheritedReference(writer, method.owner_has_docs, inherited.owner_zig, symbol, 4);
}

fn writeForwardedMethod(
    writer: *Io.Writer,
    types: *const TypePool,
    cache: *NameCache,
    planned: *const plan.Class,
    method: *const plan.ClassMethod,
    imports: *ImportSet,
) !void {
    const inherited = method.origin.inherited;
    const vararg = method.is_vararg;
    const virtual = method.is_virtual;
    try writeInheritedReference(writer, method);
    try writer.writeAll("    pub inline fn ");
    if (virtual) {
        try names.writeRawIdent(writer, method.zig_name);
    } else {
        try names.writeMethod(writer, method.name);
    }
    try writer.writeAll("(");
    var first = true;
    if (!method.is_static) {
        try writer.writeAll("self: *");
        if (method.is_const) try writer.writeAll("const ");
        try names.writeRawIdent(writer, planned.name);
        first = false;
    }
    for (method.arguments) |argument| {
        if (!virtual and !vararg and argument.default_value != null) continue;
        if (!first) try writer.writeAll(", ");
        first = false;
        try names.writeArgNameCached(cache, writer, argument.name, 0);
        try writer.writeAll(": ");
        try writeTypeUse(writer, types, argument.type_use);
    }
    if (method.options) |options| {
        if (!first) try writer.writeAll(", ");
        first = false;
        try writer.writeAll("opt: ");
        try names.writeRawIdent(writer, inherited.owner_zig);
        try writer.writeAll(".");
        try writer.writeAll(options.name);
        try writer.writeAll("Options");
    }
    if (vararg) {
        if (!first) try writer.writeAll(", ");
        try writer.writeAll("vargs: anytype");
    }
    try writer.writeAll(") ");
    try writeReturnType(writer, types, imports, method.returns);
    try writer.writeAll(" {\n        return ");
    try names.writeRawIdent(writer, inherited.owner_zig);
    try writer.writeAll(".");
    if (virtual) {
        try names.writeRawIdent(writer, inherited.wrapper_zig orelse method.zig_name);
    } else {
        try names.writeMethod(writer, method.name);
    }
    try writer.writeAll("(");
    first = true;
    if (!method.is_static) {
        try writer.writeAll("@ptrCast(self)");
        first = false;
    }
    for (method.arguments) |argument| {
        if (!virtual and !vararg and argument.default_value != null) continue;
        if (!first) try writer.writeAll(", ");
        first = false;
        try names.writeArgNameCached(cache, writer, argument.name, 0);
    }
    if (method.options != null) {
        if (!first) try writer.writeAll(", ");
        first = false;
        try writer.writeAll("opt");
    }
    if (vararg) {
        if (!first) try writer.writeAll(", ");
        try writer.writeAll("vargs");
    }
    try writer.writeAll(");\n    }\n\n");
}

fn writeVarargMethod(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    cache: *NameCache,
    planned: *const plan.Class,
    method: *const plan.ClassMethod,
    imports: *ImportSet,
) !void {
    imports.variant_args = true;
    try docs.write(writer, arena, method.description, 4, "///");
    try writer.writeAll("    pub inline fn ");
    try names.writeMethod(writer, method.name);
    try writer.writeAll("(");
    var first = true;
    if (!method.is_static) {
        try writer.writeAll("self: *");
        if (method.is_const) try writer.writeAll("const ");
        try names.writeRawIdent(writer, planned.name);
        first = false;
    }
    for (method.arguments) |argument| {
        if (!first) try writer.writeAll(", ");
        first = false;
        try names.writeArgNameCached(cache, writer, argument.name, 0);
        try writer.writeAll(": ");
        try writeTypeUse(writer, types, argument.type_use);
    }
    if (!first) try writer.writeAll(", ");
    try writer.writeAll("vargs: anytype) ");
    try writeReturnType(writer, types, imports, method.returns);
    try writer.writeAll(" {\n");
    try writer.writeAll("        var encoded_vargs = variant_args.varArgs(vargs);\n");
    try writer.writeAll("        defer encoded_vargs.deinit();\n\n");
    try writer.writeAll("        var binding_vargs: [vargs.len]bindings.builtins.Variant = undefined;\n");
    try writer.writeAll("        inline for (encoded_vargs.get(), 0..) |value, i| {\n");
    try writer.writeAll("            binding_vargs[i] = value.toBinding();\n");
    try writer.writeAll("        }\n");

    const returns_void = isVoidReturn(types, method.returns);
    if (returns_void) {
        try writer.writeAll("        ");
    } else {
        try writer.writeAll("        const result = ");
    }
    try writeBindingClassPath(writer, planned);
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
        try writeConvertedArgument(writer, arena, types, cache, argument);
    }
    if (!first) try writer.writeAll(", ");
    try writer.writeAll("binding_vargs);\n");
    if (!returns_void) {
        try writer.writeAll("        return ");
        try writeReturnValue(writer, types, method.returns, "result");
        try writer.writeAll(";\n");
    }
    try writer.writeAll("    }\n\n");
}

fn writeVirtualWrapper(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    cache: *NameCache,
    planned: *const plan.Class,
    method: *const plan.ClassMethod,
    imports: *ImportSet,
) !void {
    try docs.write(writer, arena, method.description, 4, "///");
    try writer.writeAll("    pub inline fn ");
    try names.writeRawIdent(writer, method.zig_name);
    try writer.writeAll("(");
    var first = true;
    if (!method.is_static) {
        try writer.writeAll("self: *");
        if (method.is_const) try writer.writeAll("const ");
        try names.writeRawIdent(writer, planned.name);
        first = false;
    }
    for (method.arguments) |argument| {
        if (!first) try writer.writeAll(", ");
        first = false;
        try names.writeArgName(writer, argument.name, 0);
        try writer.writeAll(": ");
        try writeTypeUse(writer, types, argument.type_use);
    }
    try writer.writeAll(") ");
    try writeReturnType(writer, types, imports, method.returns);
    try writer.writeAll(" {\n");
    const returns_void = isVoidReturn(types, method.returns);
    if (returns_void) {
        try writer.writeAll("        ");
    } else {
        try writer.writeAll("        const result = ");
    }
    try writeBindingClassPath(writer, planned);
    try writer.writeAll(".");
    try names.writeRawIdent(writer, method.zig_name);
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
        try writeConvertedArgument(writer, arena, types, cache, argument);
    }
    try writer.writeAll(");\n");
    if (!returns_void) {
        try writer.writeAll("        return ");
        try writeReturnValue(writer, types, method.returns, "result");
        try writer.writeAll(";\n");
    }
    try writer.writeAll("    }\n\n");
}

fn writeOptions(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    planned: *const plan.Class,
    options: plan.ClassOptions,
) !void {
    try writer.writeAll("    pub const ");
    try writer.writeAll(options.name);
    try writer.writeAll("Options = struct {\n");
    for (options.fields) |field| {
        try writer.writeAll("        ");
        try names.writeMemberIdent(writer, field.name);
        try writer.writeAll(": ");
        if (!field.inline_default) try writer.writeAll("?");
        try writeTypeUse(writer, types, field.type_use);
        if (field.inline_default) {
            try writer.writeAll(" = ");
            try writer.writeAll(field.inline_zig.?);
        } else {
            try writer.writeAll(" = null");
        }
        try writer.writeAll(",\n");
    }
    try writer.writeAll("\n        pub inline fn toBinding(self: @This()) ");
    try writeBindingClassPath(writer, planned);
    try writer.print(".{s}Options {{\n", .{options.name});
    try writer.writeAll("            return .{\n");
    for (options.fields) |field| {
        const resolved = types.resolved(field.type_use.type_id);
        try writer.writeAll("                .");
        try names.writeMemberIdent(writer, field.name);
        try writer.writeAll(" = ");
        if (field.inline_default) {
            try type_mapping.writeSelfOptionValue(writer, arena, resolved, field.name);
            try writer.writeAll(",\n");
        } else {
            try writer.writeAll("if (self.");
            try names.writeMemberIdent(writer, field.name);
            try writer.writeAll(") |value| ");
            try type_mapping.writeOptionValue(writer, resolved, "value");
            try writer.writeAll(" else null,\n");
        }
    }
    try writer.writeAll("            };\n        }\n    };\n\n");
}

fn writeTypeUse(
    writer: *Io.Writer,
    types: *const TypePool,
    type_use: plan.TypeUse,
) !void {
    try writer.writeAll(type_use.publicZig(types));
}

fn writeConvertedArgument(
    writer: *Io.Writer,
    arena: Allocator,
    types: *const TypePool,
    cache: *NameCache,
    argument: plan.ClassArgument,
) !void {
    const resolved = types.resolved(argument.type_use.type_id);
    try type_mapping.writeArg(writer, resolved, try namesArg(arena, cache, argument.name, 0));
}

fn isVoidReturn(types: *const TypePool, returns: *const plan.ClassReturn) bool {
    return types.resolved(returns.type_use.type_id).ref.isVoid();
}

fn writeReturnType(
    writer: *Io.Writer,
    types: *const TypePool,
    imports: *ImportSet,
    returns: *const plan.ClassReturn,
) !void {
    if (returns.is_refcounted_class) {
        try writer.writeAll("ownership.Ref(");
        try writer.writeAll(returns.ref_class.?);
        try writer.writeAll(")");
        imports.ownership = true;
    } else {
        try writer.writeAll(returns.type_use.publicZig(types));
    }
}

fn writeReturnValue(
    writer: *Io.Writer,
    types: *const TypePool,
    returns: *const plan.ClassReturn,
    expr: []const u8,
) !void {
    if (returns.is_refcounted_class) {
        try writer.writeAll("ownership.Ref(");
        try writer.writeAll(returns.ref_class.?);
        try writer.writeAll("){ .ptr = if (");
        try writer.writeAll(expr);
        try writer.writeAll(") |ptr| @ptrCast(ptr) else null }");
        return;
    }
    try type_mapping.writeReturn(writer, types.resolved(returns.type_use.type_id), expr);
}

fn writeBindingClassPath(writer: *Io.Writer, planned: *const plan.Class) !void {
    try writer.writeAll("bindings.");
    try writer.writeAll(planned.binding_path);
}

fn writeImports(
    writer: *Io.Writer,
    planned: *const plan.Class,
    imports: *const ImportSet,
    options: Options,
) !void {
    const prefix = planned.root_prefix;
    try writer.print("const bindings = @import(\"{s}\");\n", .{options.bindings_module});
    try writer.print("const dispatcher = @import(\"{s}dispatcher.zig\");\n", .{prefix});
    try writer.print("const reflect = @import(\"{s}reflect/reflect.zig\");\n", .{prefix});
    try writer.print("const builtins = @import(\"{s}builtins/builtins.zig\");\n", .{prefix});
    if (imports.signal) try writer.print("const signal_mod = @import(\"{s}signal.zig\");\n", .{prefix});
    if (imports.construct) try writer.print("const construct_mod = @import(\"{s}construct.zig\");\n", .{prefix});
    if (planned.imports.native) try writer.print("const native = @import(\"{s}native.zig\");\n", .{prefix});
    if (planned.imports.enums) try writer.print("const enums = @import(\"{s}enums.zig\");\n", .{prefix});
    if (imports.ownership) try writer.print("const ownership = @import(\"{s}ownership.zig\");\n", .{prefix});
    if (imports.variant_args) try writer.print("const variant_args = @import(\"{s}variant_args.zig\");\n", .{prefix});

    if (!std.mem.eql(u8, planned.zig_class_name, planned.name)) {
        try writer.print("const {s} = {s};\n", .{ planned.zig_class_name, planned.name });
    }

    for (planned.imports.entries) |entry| {
        if (std.mem.eql(u8, entry.name, planned.name)) continue;
        try writer.print("const {s} = @import(\"{s}\").{s};\n", .{ entry.zig_name, entry.path, entry.name });
    }
}

const ImportSet = struct {
    ownership: bool = false,

    signal: bool = false,

    construct: bool = false,

    variant_args: bool = false,
};
test "codegen class renderer compiles" {
    _ = &prepare;
    _ = &render;
    _ = &finish;
}

test "typed construct and Ref-return ownership shapes" {
    var ref_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer ref_aw.deinit();

    var ref_imports: ImportSet = .{};
    try writeConstruct(
        &ref_aw.writer,
        "ExampleResource",
        "classes.ExampleResource",
        true,
        &ref_imports,
        false,
    );
    const ref_output = ref_aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(
        u8,
        ref_output,
        "pub const construct = construct_mod.Construct(@This());",
    ) != null);
    try std.testing.expect(std.mem.indexOf(
        u8,
        ref_output,
        "pub inline fn constructLegacy() ownership.Ref(ExampleResource) {",
    ) != null);
    try std.testing.expect(std.mem.indexOf(
        u8,
        ref_output,
        "return ownership.Ref(ExampleResource){ .ptr = if (value) |ptr| @ptrCast(ptr) else null };",
    ) != null);
    try std.testing.expect(std.mem.indexOf(
        u8,
        ref_output,
        ".constructLegacy(dispatcher.default());",
    ) != null);
    try std.testing.expect(std.mem.indexOf(
        u8,
        ref_output,
        "const value = bindings.classes.ExampleResource.constructLegacy(dispatcher.default());",
    ) != null);
    try std.testing.expect(ref_imports.construct);
    try std.testing.expect(ref_imports.ownership);

    var plain_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer plain_aw.deinit();

    var plain_imports: ImportSet = .{};
    try writeConstruct(
        &plain_aw.writer,
        "ExampleNode",
        "classes.core.ExampleNode",
        false,
        &plain_imports,
        true,
    );
    const plain_output = plain_aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(
        u8,
        plain_output,
        "pub const construct = construct_mod.Construct(@This());",
    ) != null);

    try std.testing.expect(std.mem.indexOf(u8, plain_output, "constructLegacy") == null);
    try std.testing.expect(plain_imports.construct);
    try std.testing.expect(!plain_imports.ownership);

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var types: TypePool = .init(arena);
    const resource_id = try types.intern(.{
        .ref = .{ .class_ptr = .{ .name = "Resource", .nullable = true } },
        .zig = "?*Resource",
        .import_class = "Resource",
    });
    const ref_return: plan.ClassReturn = .{
        .type_use = .{ .type_id = resource_id },
        .is_refcounted_class = true,
        .ref_class = "Resource",
    };

    var type_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer type_aw.deinit();
    var type_imports: ImportSet = .{};
    try writeReturnType(&type_aw.writer, &types, &type_imports, &ref_return);
    try std.testing.expectEqualStrings("ownership.Ref(Resource)", type_aw.writer.buffered());
    try std.testing.expect(type_imports.ownership);

    var value_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer value_aw.deinit();
    try writeReturnValue(&value_aw.writer, &types, &ref_return, "value");
    try std.testing.expectEqualStrings(
        "ownership.Ref(Resource){ .ptr = if (value) |ptr| @ptrCast(ptr) else null }",
        value_aw.writer.buffered(),
    );

    var plain_value_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer plain_value_aw.deinit();
    const node_id = try types.intern(.{
        .ref = .{ .class_ptr = .{ .name = "Node", .nullable = true } },
        .zig = "?*Node",
        .import_class = "Node",
    });
    const plain_return: plan.ClassReturn = .{ .type_use = .{ .type_id = node_id } };
    try writeReturnValue(&plain_value_aw.writer, &types, &plain_return, "value");
    try std.testing.expect(std.mem.indexOf(u8, plain_value_aw.writer.buffered(), "ownership.Ref") == null);
}

test "vararg wrapper encodes through variant_args and bridges binding variants" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var types: TypePool = .init(arena);

    const string_name_id = try types.intern(.{
        .ref = .{ .builtin = "StringName" },
        .zig = "builtins.StringName",
    });
    const void_id = try types.intern(.{ .ref = .void, .zig = "void" });
    const arguments = [_]plan.ClassArgument{.{
        .name = "p_method",
        .type = "StringName",
        .type_use = .{ .type_id = string_name_id },
    }};
    const returns: plan.ClassReturn = .{ .type_use = .{ .type_id = void_id } };
    const method: plan.ClassMethod = .{
        .name = "rpc",
        .zig_name = "rpc",
        .is_vararg = true,
        .arguments = &arguments,
        .returns = &returns,
        .origin = .own,
    };

    var planned: plan.Class = std.mem.zeroes(plan.Class);
    planned.name = "Node";
    planned.zig_class_name = "Node";
    planned.root_prefix = "../../";
    planned.binding_path = "classes.core.Node";
    planned.imports = .{ .entries = &.{} };

    var imports: ImportSet = .{};
    var cache: NameCache = .init(arena);
    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeVarargMethod(&aw.writer, arena, &types, &cache, &planned, &method, &imports);

    try std.testing.expectEqualStrings(
        "    pub inline fn rpc(self: *Node, p_method: builtins.StringName, vargs: anytype) void {\n" ++
            "        var encoded_vargs = variant_args.varArgs(vargs);\n" ++
            "        defer encoded_vargs.deinit();\n\n" ++
            "        var binding_vargs: [vargs.len]bindings.builtins.Variant = undefined;\n" ++
            "        inline for (encoded_vargs.get(), 0..) |value, i| {\n" ++
            "            binding_vargs[i] = value.toBinding();\n" ++
            "        }\n" ++
            "        bindings.classes.core.Node.rpc(@ptrCast(self), dispatcher.default(), p_method.toBinding(), binding_vargs);\n" ++
            "    }\n\n",
        aw.writer.buffered(),
    );
    try std.testing.expect(imports.variant_args);

    const options: Options = .{
        .api = .{ .extension_api_json = "extension_api.json" },
        .output_dir = "src/godot",
    };
    var full_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer full_aw.deinit();
    try writeImports(&full_aw.writer, &planned, &imports, options);
    try std.testing.expect(std.mem.indexOf(
        u8,
        full_aw.writer.buffered(),
        "const variant_args = @import(\"../../variant_args.zig\");\n",
    ) != null);

    var plain_imports: ImportSet = .{};
    var plain_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer plain_aw.deinit();
    try writeImports(&plain_aw.writer, &planned, &plain_imports, options);
    try std.testing.expect(std.mem.indexOf(u8, plain_aw.writer.buffered(), "variant_args") == null);
}

test "class constants, enums and properties render from the plan" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const classes = [_]Api.Class{
        .{
            .name = "Base",
            .api_type = "core",
            .constants = &.{.{ .name = "BASE_FLAG", .value = 1 }},
            .enums = &.{.{ .name = "BaseMode" }},
            .properties = &.{
                .{ .name = "base_value", .type = "int", .getter = "get_base_value" },
                .{ .name = "base_mode", .type = "enum::Base.BaseMode" },
            },
        },
        .{
            .name = "Derived",
            .api_type = "core",
            .inherits = "Base",
            .constants = &.{.{ .name = "DERIVED_FLAG", .value = 2, .description = "Derived flag." }},
            .enums = &.{.{ .name = "DerivedMode" }},
            .properties = &.{
                .{ .name = "derived_mode", .type = "enum::Base.BaseMode" },
                .{ .name = "multi", .type = "Base,-Derived", .index = 2 },
                .{ .name = "base_value", .type = "float" },
            },
        },
    };
    const fixture = try initSignalTestPlan(arena, &classes);
    const derived = plannedClass(&fixture.planned, "Derived");

    var constants_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer constants_aw.deinit();
    try writeClassConstants(
        &constants_aw.writer,
        arena,
        fixture.planned.classes,
        derived,
        "classes.core.Derived",
    );
    try std.testing.expectEqualStrings(
        "    /// Derived flag.\n" ++
            "    pub const derived_flag = bindings.classes.core.Derived.derived_flag;\n" ++
            "    pub const base_flag = bindings.classes.core.Derived.base_flag;\n\n",
        constants_aw.writer.buffered(),
    );

    var enums_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer enums_aw.deinit();
    try writeClassEnums(&enums_aw.writer, derived.enums);

    try std.testing.expectEqualStrings(
        "    pub const DerivedMode = bindings.classes.core.Derived.DerivedMode;\n" ++
            "    pub const BaseMode = bindings.classes.core.Base.BaseMode;\n\n",
        enums_aw.writer.buffered(),
    );

    var properties_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer properties_aw.deinit();
    try writeProperties(&properties_aw.writer, arena, &fixture.planned.types, fixture.planned.classes, derived);

    try std.testing.expectEqualStrings(
        "    pub const Properties = struct {\n" ++
            "        pub const derived_mode = struct {\n" ++
            "            pub const Type = Base.BaseMode;\n" ++
            "            pub const getter: ?[]const u8 = null;\n" ++
            "            pub const setter: ?[]const u8 = null;\n" ++
            "            pub const index: ?i64 = null;\n" ++
            "        };\n\n" ++
            "        pub const multi = struct {\n" ++
            "            pub const Type = builtins.Variant;\n" ++
            "            pub const getter: ?[]const u8 = null;\n" ++
            "            pub const setter: ?[]const u8 = null;\n" ++
            "            pub const index: ?i64 = 2;\n" ++
            "        };\n\n" ++
            "        pub const base_value = struct {\n" ++
            "            pub const Type = f32;\n" ++
            "            pub const getter: ?[]const u8 = null;\n" ++
            "            pub const setter: ?[]const u8 = null;\n" ++
            "            pub const index: ?i64 = null;\n" ++
            "        };\n\n" ++
            "        pub const base_mode = Extends.Properties.base_mode;\n" ++
            "    };\n\n",
        properties_aw.writer.buffered(),
    );
    try std.testing.expectEqual(@as(usize, 1), derived.imports.entries.len);
    try std.testing.expectEqualStrings("Base", derived.imports.entries[0].name);
}

fn initSignalTestResolver(
    arena: Allocator,
    classes: []const Api.Class,
) !TypeResolver {
    return TypeResolver.init(arena, .{ .classes = classes }, "f32", &.{});
}

fn signalTestOptions() Options {
    return .{
        .api = .{ .extension_api_json = "extension_api.json" },
        .output_dir = "src/godot",
    };
}

const SignalPlan = struct {
    planned: plan.Plan,
};

fn initSignalTestPlan(arena: Allocator, classes: []const Api.Class) !SignalPlan {
    const schema: Api.Schema = .{ .classes = classes };
    const resolver = try TypeResolver.init(arena, schema, "f32", &.{});
    const api: Api.Api = .{
        .schema = schema,
        .config = .float_32,
        .catalog = &.{},
        .resolver = resolver,
        .header_report = .{},
    };
    return .{
        .planned = try plan_build.build(arena, api, signalTestOptions()),
    };
}

fn plannedClass(planned: *const plan.Plan, name: []const u8) *const plan.Class {
    for (planned.classes) |*entry| {
        if (std.mem.eql(u8, entry.name, name)) return entry;
    }
    unreachable;
}

test "engine signal descriptor for a zero-argument signal imports the signal core" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const classes = [_]Api.Class{
        .{ .name = "Example", .signals = &.{.{ .name = "ready" }} },
    };
    const fixture = try initSignalTestPlan(arena, &classes);
    const planned = plannedClass(&fixture.planned, "Example");

    var output_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer output_aw.deinit();
    var imports: ImportSet = .{};
    try writeClassSignals(
        &output_aw.writer,
        arena,
        &fixture.planned.types,
        fixture.planned.classes,
        planned,
        &imports,
    );

    try std.testing.expectEqualStrings(
        "    pub const Ready = signal_mod.Signal(\"ready\", .{});\n\n" ++
            "    pub const signal = signal_mod.signal;\n\n",
        output_aw.writer.buffered(),
    );
    try std.testing.expect(imports.signal);
    try std.testing.expectEqual(@as(usize, 0), planned.imports.entries.len);

    var imports_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer imports_aw.deinit();
    try writeImports(&imports_aw.writer, planned, &imports, signalTestOptions());
    try std.testing.expect(std.mem.indexOf(
        u8,
        imports_aw.writer.buffered(),
        "const signal_mod = @import(\"../signal.zig\");\n",
    ) != null);
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, imports_aw.writer.buffered(), "signal_mod"));
}

test "inherited-only signal class gets one alias and one signal core import" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const classes = [_]Api.Class{
        .{ .name = "Base", .api_type = "core", .signals = &.{.{
            .name = "ready",
            .description = "Base ready.",
        }} },
        .{ .name = "Child", .api_type = "core", .inherits = "Base" },
    };
    const fixture = try initSignalTestPlan(arena, &classes);
    const planned = plannedClass(&fixture.planned, "Child");
    try std.testing.expectEqual(@as(usize, 0), planned.signals.len);
    try std.testing.expectEqual(@as(usize, 1), planned.signal_exposures.len);

    var output_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer output_aw.deinit();
    var imports: ImportSet = .{};
    try writeClassSignals(
        &output_aw.writer,
        arena,
        &fixture.planned.types,
        fixture.planned.classes,
        planned,
        &imports,
    );
    try std.testing.expectEqualStrings(
        "    /// Inherited from Base.Ready.\n" ++
            "    pub const Ready = Extends.Ready;\n\n" ++
            "    pub const signal = signal_mod.signal;\n\n",
        output_aw.writer.buffered(),
    );
    try std.testing.expect(imports.signal);

    var imports_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer imports_aw.deinit();
    try writeImports(&imports_aw.writer, planned, &imports, signalTestOptions());
    try std.testing.expectEqual(
        @as(usize, 1),
        std.mem.count(u8, imports_aw.writer.buffered(), "signal_mod"),
    );
}

test "class without signals gets no signal alias and no signal core import" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const classes = [_]Api.Class{
        .{ .name = "Plain", .api_type = "core" },
    };
    const fixture = try initSignalTestPlan(arena, &classes);
    const planned = plannedClass(&fixture.planned, "Plain");
    try std.testing.expectEqual(@as(usize, 0), planned.signals.len);
    try std.testing.expectEqual(@as(usize, 0), planned.signal_exposures.len);

    var output_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer output_aw.deinit();
    var imports: ImportSet = .{};
    try writeClassSignals(
        &output_aw.writer,
        arena,
        &fixture.planned.types,
        fixture.planned.classes,
        planned,
        &imports,
    );
    try std.testing.expectEqualStrings("", output_aw.writer.buffered());
    try std.testing.expect(!imports.signal);

    var imports_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer imports_aw.deinit();
    try writeImports(&imports_aw.writer, planned, &imports, signalTestOptions());
    try std.testing.expect(std.mem.indexOf(u8, imports_aw.writer.buffered(), "signal_mod") == null);
}

test "typed construct import resolves from the generated class root" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const classes = [_]Api.Class{
        .{ .name = "Example", .api_type = "core" },
    };
    const fixture = try initSignalTestPlan(arena, &classes);
    const planned = plannedClass(&fixture.planned, "Example");

    var imports: ImportSet = .{};
    imports.construct = true;

    var imports_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer imports_aw.deinit();
    try writeImports(&imports_aw.writer, planned, &imports, signalTestOptions());
    try std.testing.expect(std.mem.indexOf(
        u8,
        imports_aw.writer.buffered(),
        "const construct_mod = @import(\"../../construct.zig\");\n",
    ) != null);
}

test "engine signal descriptor resolves argument types and imports" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const classes = [_]Api.Class{
        .{ .name = "Example", .signals = &.{.{
            .name = "child_entered_tree",
            .arguments = &.{.{ .name = "node", .type = "Node" }},
        }} },
        .{ .name = "Node", .api_type = "core" },
    };
    const fixture = try initSignalTestPlan(arena, &classes);
    const planned = plannedClass(&fixture.planned, "Example");

    var output_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer output_aw.deinit();
    var imports: ImportSet = .{};
    try writeClassSignals(
        &output_aw.writer,
        arena,
        &fixture.planned.types,
        fixture.planned.classes,
        planned,
        &imports,
    );

    const output = output_aw.writer.buffered();
    try std.testing.expectEqualStrings(
        "    pub const ChildEnteredTree = signal_mod.Signal(\"child_entered_tree\", .{\n" ++
            "        .{ \"node\", ?*Node },\n" ++
            "    });\n\n" ++
            "    pub const signal = signal_mod.signal;\n\n",
        output,
    );

    try std.testing.expect(std.mem.indexOf(u8, output, ".{ \"node\", ?*Node }") != null);
    try std.testing.expect(imports.signal);
    try std.testing.expectEqual(@as(usize, 1), planned.imports.entries.len);
    try std.testing.expectEqualStrings("Node", planned.imports.entries[0].name);

    var imports_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer imports_aw.deinit();
    try writeImports(&imports_aw.writer, planned, &imports, signalTestOptions());
    const imports_output = imports_aw.writer.buffered();
    try std.testing.expect(std.mem.indexOf(
        u8,
        imports_output,
        "const signal_mod = @import(\"../signal.zig\");\n",
    ) != null);
    try std.testing.expect(std.mem.indexOf(
        u8,
        imports_output,
        "const Node = @import(\"core/node.zig\").Node;\n",
    ) != null);
}

test "engine signal float arguments use Variant f64 regardless of real_t" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const classes = [_]Api.Class{
        .{ .name = "Example", .signals = &.{.{
            .name = "value_changed",
            .arguments = &.{
                .{ .name = "value", .type = "float" },
                .{ .name = "meta_float", .type = "float", .meta = "float" },
                .{ .name = "meta_double", .type = "float", .meta = "double" },
                .{ .name = "count", .type = "int" },
            },
        }} },
    };

    const fixture = try initSignalTestPlan(arena, &classes);
    const planned = plannedClass(&fixture.planned, "Example");

    var output_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer output_aw.deinit();
    var imports: ImportSet = .{};
    try writeClassSignals(
        &output_aw.writer,
        arena,
        &fixture.planned.types,
        fixture.planned.classes,
        planned,
        &imports,
    );

    try std.testing.expectEqualStrings(
        "    pub const ValueChanged = signal_mod.Signal(\"value_changed\", .{\n" ++
            "        .{ \"value\", f64 },\n" ++
            "        .{ \"meta_float\", f64 },\n" ++
            "        .{ \"meta_double\", f64 },\n" ++
            "        .{ \"count\", i64 },\n" ++
            "    });\n\n" ++
            "    pub const signal = signal_mod.signal;\n\n",
        output_aw.writer.buffered(),
    );

    try std.testing.expect(imports.signal);
    try std.testing.expectEqual(@as(usize, 0), planned.imports.entries.len);
}

test "engine signal descriptors carry no generated connect policy" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const classes = [_]Api.Class{
        .{ .name = "Example", .signals = &.{
            .{ .name = "ready" },
            .{ .name = "changed", .arguments = &.{.{ .name = "value", .type = "int" }} },
        } },
    };
    const fixture = try initSignalTestPlan(arena, &classes);
    const planned = plannedClass(&fixture.planned, "Example");

    var output_aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer output_aw.deinit();
    var imports: ImportSet = .{};
    try writeClassSignals(
        &output_aw.writer,
        arena,
        &fixture.planned.types,
        fixture.planned.classes,
        planned,
        &imports,
    );
    const output = output_aw.writer.buffered();

    try std.testing.expect(std.mem.indexOf(u8, output, "connect") == null);
    try std.testing.expect(std.mem.indexOf(u8, output, "signal_name =") == null);
    try std.testing.expect(std.mem.indexOf(u8, output, ".{ \"value\", i64 }") != null);
    try std.testing.expect(!planned.imports.enums);
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const generated_header = "// Generated by codegen. Do not edit.\n\n";

const diagnostics = @import("../diagnostics.zig");
const aggregator = @import("../emit/aggregator.zig");
const docs = @import("../emit/docs.zig");
const imports_mod = @import("../emit/imports.zig");
const name_cache = @import("../emit/name_cache.zig");
const stream_mod = @import("../emit/stream.zig");
const text = @import("../emit/text.zig");

const NameCache = name_cache.NameCache;
const Api = @import("../model/Api.zig");
const names = @import("../model/names.zig");
const type_pool = @import("../model/types/pool.zig");
const TypePool = type_pool.TypePool;
const resolver_mod = @import("../model/types/resolver.zig");
const TypeResolver = resolver_mod.TypeResolver;
const Options = @import("Options.zig");
const custom_code = @import("custom.zig");
const function_metadata = @import("function_metadata.zig");
const overrides = @import("overrides.zig");
const plan = @import("plan.zig");
const plan_build = @import("plan/build.zig");
const template_mod = @import("templates.zig");
const type_mapping = @import("type_mapping.zig");
