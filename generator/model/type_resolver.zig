pub const Scope = enum {
    class_file,
    builtin_file,
    utility_file,
    native_file,
};

pub const TypePosition = enum {
    argument,
    return_value,
};

pub const ResolvedType = struct {
    ref: type_ref.TypeRef,
    zig: []const u8,

    import_class: ?[]const u8 = null,
    import_native: bool = false,
    import_enums: bool = false,
    use_classes: bool = false,
};

pub const Info = struct {
    class: *const ExtensionApiJson.Class,
    base: ?usize = null,
    virtual_names: []const VirtualName = &.{},
};

pub const VirtualName = struct {
    raw: []const u8,
    zig: []const u8,
};

const Rename = struct {
    name: []const u8,
    alias: []const u8,
};

pub const TypeResolver = struct {
    api: ExtensionApiJson,
    arena: Allocator,
    infos: []Info,
    builtin_classes: []const ExtensionApiJson.BuiltinClass,
    real_type: []const u8,
    renames: []const Rename,
    builtin_names: []const []const u8,

    pub fn init(arena: Allocator, api: ExtensionApiJson, real_type: []const u8, builtin_names: []const []const u8) !TypeResolver {
        const infos = try arena.alloc(Info, api.classes.len);
        for (api.classes, 0..) |class, index| {
            const class_copy = try arena.create(ExtensionApiJson.Class);
            class_copy.* = class;

            const methods = try arena.alloc(ExtensionApiJson.ClassMethod, class.methods.len);
            for (class.methods, 0..) |method, method_index| {
                methods[method_index] = method;
            }
            for (methods) |*method| {
                const description = method.description orelse continue;
                if (method.arguments.len == 0) continue;
                const arguments = try arena.alloc(ExtensionApiJson.Argument, method.arguments.len);
                for (method.arguments, 0..) |argument, argument_index| {
                    arguments[argument_index] = argument;
                }
                for (arguments) |*argument| {
                    if (try inferEnumArgument(arena, api, class_copy, argument, description)) |inferred| {
                        argument.type = inferred;
                    }
                }
                method.arguments = arguments;
            }
            class_copy.methods = methods;
            infos[index] = .{ .class = class_copy };
        }
        std.mem.sort(Info, infos, {}, lessThanInfo);

        for (infos) |*info| {
            if (info.class.inherits) |base_name| {
                info.base = indexOf(infos, base_name);
            }
        }
        for (infos) |*info| {
            info.virtual_names = try buildVirtualNames(arena, infos, info);
        }

        const builtin_classes = try arena.alloc(ExtensionApiJson.BuiltinClass, api.builtin_classes.len);
        for (api.builtin_classes, 0..) |builtin, builtin_index| {
            var builtin_copy = builtin;
            const methods = try arena.alloc(ExtensionApiJson.Method, builtin.methods.len);
            for (builtin.methods, 0..) |method_value, method_index| {
                var method = method_value;
                const description = method.description orelse {
                    methods[method_index] = method;
                    continue;
                };
                if (method.arguments.len != 0) {
                    const arguments = try arena.alloc(ExtensionApiJson.Argument, method.arguments.len);
                    for (method.arguments, 0..) |argument_value, argument_index| {
                        var argument = argument_value;
                        if (try inferBuiltinEnumArgument(arena, api, &builtin_copy, &argument, description)) |inferred| {
                            argument.type = inferred;
                        }
                        arguments[argument_index] = argument;
                    }
                    method.arguments = arguments;
                }
                methods[method_index] = method;
            }
            builtin_copy.methods = methods;
            builtin_classes[builtin_index] = builtin_copy;
        }

        return .{
            .api = api,
            .arena = arena,
            .infos = infos,
            .builtin_classes = builtin_classes,
            .real_type = real_type,
            .renames = try buildRenames(arena, api),
            .builtin_names = builtin_names,
        };
    }

    pub fn classInfo(self: TypeResolver, name: []const u8) ?*const Info {
        for (self.infos) |*info| {
            if (std.mem.eql(u8, info.class.name, name)) return info;
        }
        return null;
    }

    pub fn isRefCountedClass(self: TypeResolver, name: []const u8) bool {
        const info = self.classInfo(name) orelse return false;
        return info.class.is_refcounted;
    }
    pub fn builtinClass(self: TypeResolver, name: []const u8) ?*const ExtensionApiJson.BuiltinClass {
        for (self.builtin_classes) |*builtin| {
            if (std.mem.eql(u8, builtin.name, name)) return builtin;
        }
        return null;
    }

    pub fn isBuiltin(self: TypeResolver, name: []const u8) bool {
        for (self.builtin_names) |builtin_name| {
            if (std.mem.eql(u8, builtin_name, name)) return true;
        }
        return false;
    }

    pub fn zigClassName(self: TypeResolver, name: []const u8) []const u8 {
        for (self.renames) |rename| {
            if (std.mem.eql(u8, rename.name, name)) return rename.alias;
        }
        return name;
    }

    pub fn get(self: TypeResolver, name: []const u8) ?*const Info {
        return if (indexOf(self.infos, name)) |index| &self.infos[index] else null;
    }

    pub fn baseInfo(self: TypeResolver, info: *const Info) ?*const Info {
        const base_index = info.base orelse return null;
        return &self.infos[base_index];
    }

    pub fn isNative(self: TypeResolver, name: []const u8) bool {
        return self.api.hasNativeStructure(name);
    }

    pub fn virtualName(self: TypeResolver, info: *const Info, raw: []const u8) []const u8 {
        _ = self;
        for (info.virtual_names) |entry| {
            if (std.mem.eql(u8, entry.raw, raw)) return entry.zig;
        }
        return raw;
    }

    pub fn path(self: TypeResolver, arena: Allocator, info: *const Info) ![]const u8 {
        _ = self;
        return classPath(arena, info.class, "classes");
    }

    pub fn classImportPath(
        self: TypeResolver,
        arena: Allocator,
        from_api_type: ?[]const u8,
        to_name: []const u8,
    ) !?[]const u8 {
        const to = self.get(to_name) orelse return null;
        return try self.relativeClassImport(arena, from_api_type, to);
    }

    fn relativeClassImport(
        self: TypeResolver,
        arena: Allocator,
        from_api_type: ?[]const u8,
        to: *const Info,
    ) ![]const u8 {
        _ = self;
        const to_api = to.class.api_type;
        const to_file = try names.snake(arena, to.class.name);

        if (from_api_type) |from_api_path| {
            if (to_api) |to_api_path| {
                if (std.mem.eql(u8, from_api_path, to_api_path)) {
                    return std.fmt.allocPrint(arena, "{s}.zig", .{to_file});
                }
                return std.fmt.allocPrint(arena, "../{s}/{s}.zig", .{ to_api_path, to_file });
            }
            return std.fmt.allocPrint(arena, "../{s}.zig", .{to_file});
        }
        if (to_api) |to_api_path| {
            return std.fmt.allocPrint(arena, "{s}/{s}.zig", .{ to_api_path, to_file });
        }
        return std.fmt.allocPrint(arena, "{s}.zig", .{to_file});
    }

    pub fn rootPrefix(self: TypeResolver, arena: Allocator, info: *const Info) ![]const u8 {
        _ = self;
        _ = arena;
        return if (info.class.api_type == null) "../" else "../../";
    }

    pub fn resolve(self: TypeResolver, raw: []const u8, context: TypePosition) !ResolvedType {
        return self.resolveFor(raw, context, .class_file);
    }

    pub fn resolveFor(self: TypeResolver, raw: []const u8, context: TypePosition, scope: Scope) !ResolvedType {
        return self.resolveForSite(raw, context, scope, .{});
    }

    pub fn resolveForSite(
        self: TypeResolver,
        raw: []const u8,
        context: TypePosition,
        scope: Scope,
        site: diagnostics.Provenance,
    ) !ResolvedType {
        const spelling = type_rules.split(raw);
        var provenance = site;
        if (provenance.input == .unknown) provenance.input = .extension_api_json;
        if (provenance.spelling == null) provenance.spelling = raw;

        if (spelling.pointer_depth != 0) {
            return self.resolvePointer(raw, spelling, context, scope) catch |err| {
                if (err == error.UnresolvedType) self.logUnresolvedPointer(provenance, raw, spelling, context, scope);
                return err;
            };
        }

        if (type_rules.parseEnumRef(spelling.base)) |enum_ref| {
            return self.resolveEnum(provenance, raw, enum_ref, scope);
        }
        switch (spelling.base) {
            .void => return .{ .ref = .void, .zig = "void" },
            .boolean => return .{ .ref = .boolean, .zig = "bool" },
            .int => return .{ .ref = .integer, .zig = "i64" },
            .float => return .{ .ref = .floatValue, .zig = self.real_type },
            .variant => return .{ .ref = .variant, .zig = try self.builtinRef(scope, "Variant") },
            .typed_array => |element| return .{
                .ref = .{ .typed_array = element },
                .zig = try self.builtinRef(scope, "Array"),
            },
            .typed_dictionary => |element| return .{
                .ref = .{ .typed_dictionary = element },
                .zig = try self.builtinRef(scope, "Dictionary"),
            },
            .enum_ref => unreachable,
            .named => |name| {
                if (self.get(name)) |info| {
                    return self.classPointer(scope, info, context);
                }
                if (self.isBuiltin(name)) {
                    return .{ .ref = .{ .builtin = name }, .zig = try self.builtinRef(scope, name) };
                }
                self.reportUnresolved(
                    provenance,
                    .unresolved_type,
                    try std.fmt.allocPrint(self.arena, "Unresolved type: {s}", .{raw}),
                );
                return error.UnresolvedType;
            },
        }
    }

    fn resolvePointer(
        self: TypeResolver,
        raw: []const u8,
        spelling: type_rules.Spelling,
        context: TypePosition,
        scope: Scope,
    ) !ResolvedType {
        switch (spelling.base) {
            .named => |name| {
                if (self.get(name)) |info| {
                    return self.classPointer(scope, info, context);
                }
                if (self.isNative(name)) {
                    const zig = if (context == .return_value)
                        try std.fmt.allocPrint(self.arena, "?*native.{s}", .{name})
                    else
                        try std.fmt.allocPrint(self.arena, "*native.{s}", .{name});
                    return .{ .ref = .{ .native_ptr = name }, .zig = zig, .import_native = true };
                }
            },
            else => {},
        }
        if (type_rules.primitivePointerName(spelling)) |primitive_name| {
            const primitive = type_rules.primitivePointerType(primitive_name) orelse return error.UnresolvedType;
            const zig = if (context == .return_value)
                try std.fmt.allocPrint(self.arena, "?*{s}", .{primitive})
            else
                try std.fmt.allocPrint(self.arena, "*{s}", .{primitive});
            return .{ .ref = .{ .primitive_ptr = primitive_name }, .zig = zig };
        }
        if (type_rules.isAllowedOpaquePointer(raw)) {
            return .{
                .ref = .{ .opaque_ptr = std.mem.trim(u8, raw, " ") },
                .zig = "?*anyopaque",
            };
        }
        return error.UnresolvedType;
    }

    fn logUnresolvedPointer(
        self: TypeResolver,
        provenance: diagnostics.Provenance,
        raw: []const u8,
        spelling: type_rules.Spelling,
        context: TypePosition,
        scope: Scope,
    ) void {
        const message = self.unresolvedPointerMessage(raw, spelling, context, scope) catch {
            self.reportUnresolved(
                provenance,
                .unresolved_pointer_type,
                std.fmt.allocPrint(self.arena, "Unresolved pointer type: {s}", .{raw}) catch "Unresolved pointer type",
            );
            return;
        };
        self.reportUnresolved(provenance, .unresolved_pointer_type, message);
    }

    fn reportUnresolved(
        self: TypeResolver,
        provenance: diagnostics.Provenance,
        code: diagnostics.Code,
        detail: []const u8,
    ) void {
        _ = self;
        diagnostics.emit(.{ .code = code, .detail = detail, .provenance = provenance });
    }

    fn unresolvedPointerMessage(
        self: TypeResolver,
        raw: []const u8,
        spelling: type_rules.Spelling,
        context: TypePosition,
        scope: Scope,
    ) ![]const u8 {
        return std.fmt.allocPrint(
            self.arena,
            "Unresolved pointer type: {s} (base {s}, pointer depth {d}, scope {s}, position {s})",
            .{
                raw,
                @tagName(std.meta.activeTag(spelling.base)),
                spelling.pointer_depth,
                @tagName(scope),
                @tagName(context),
            },
        );
    }

    fn builtinRef(self: TypeResolver, scope: Scope, name: []const u8) ![]const u8 {
        if (scope == .builtin_file) return name;
        return std.fmt.allocPrint(self.arena, "builtins.{s}", .{name});
    }

    fn zigClassPath(self: TypeResolver, info: *const Info) ![]const u8 {
        if (info.class.api_type) |api_type| {
            return std.fmt.allocPrint(self.arena, "classes.{s}.{s}", .{ api_type, info.class.name });
        }
        return std.fmt.allocPrint(self.arena, "classes.{s}", .{info.class.name});
    }

    fn classPointer(self: TypeResolver, scope: Scope, info: *const Info, context: TypePosition) !ResolvedType {
        const ref: type_ref.TypeRef = .{ .class_ptr = .{
            .name = info.class.name,
            .nullable = context == .return_value,
        } };
        if (scope == .class_file) {
            const zig = if (context == .return_value)
                try std.fmt.allocPrint(self.arena, "?*{s}", .{self.zigClassName(info.class.name)})
            else
                try std.fmt.allocPrint(self.arena, "*{s}", .{self.zigClassName(info.class.name)});
            return .{ .ref = ref, .zig = zig, .import_class = info.class.name };
        }

        const class_path = try self.zigClassPath(info);
        const zig = if (context == .return_value)
            try std.fmt.allocPrint(self.arena, "?*{s}", .{class_path})
        else
            try std.fmt.allocPrint(self.arena, "*{s}", .{class_path});
        return .{ .ref = ref, .zig = zig, .use_classes = true };
    }

    fn classEnum(self: TypeResolver, scope: Scope, info: *const Info, enum_name: []const u8, class_enum: ExtensionApiJson.GlobalEnum) !ResolvedType {
        const zig_enum_name = try names.pascal(self.arena, enum_name);
        const bits = bitfieldBits(class_enum.values);
        const ref: type_ref.TypeRef = .{ .enum_ref = .{
            .owner = info.class.name,
            .name = enum_name,
            .bitfield = class_enum.is_bitfield,
            .bitfield_bits = bits,
        } };
        if (scope == .class_file) {
            return .{
                .ref = ref,
                .zig = try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ self.zigClassName(info.class.name), zig_enum_name }),
                .import_class = info.class.name,
            };
        }

        const class_path = try self.zigClassPath(info);
        return .{
            .ref = ref,
            .zig = try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ class_path, zig_enum_name }),
            .use_classes = true,
        };
    }

    fn resolveEnum(
        self: TypeResolver,
        provenance: diagnostics.Provenance,
        raw: []const u8,
        enum_ref: type_rules.EnumRef,
        scope: Scope,
    ) !ResolvedType {
        if (enum_ref.owner) |class_name| {
            if (self.get(class_name)) |info| {
                for (info.class.enums) |class_enum| {
                    if (std.mem.eql(u8, class_enum.name, enum_ref.name)) {
                        return self.classEnum(scope, info, enum_ref.name, class_enum);
                    }
                }
            }
            if (self.api.findBuiltin(class_name)) |builtin| {
                for (builtin.enums) |builtin_enum| {
                    if (std.mem.eql(u8, builtin_enum.name, enum_ref.name)) {
                        const zig_enum_name = try names.pascal(self.arena, enum_ref.name);
                        const bits = bitfieldBits(builtin_enum.values);
                        const ref: type_ref.TypeRef = .{ .enum_ref = .{
                            .owner = class_name,
                            .name = enum_ref.name,
                            .bitfield = builtin_enum.is_bitfield,
                            .bitfield_bits = bits,
                        } };
                        const zig = if (scope == .builtin_file)
                            try std.fmt.allocPrint(self.arena, "{s}.{s}", .{ class_name, zig_enum_name })
                        else
                            try std.fmt.allocPrint(self.arena, "builtins.{s}.{s}", .{ class_name, zig_enum_name });
                        return .{
                            .ref = ref,
                            .zig = zig,
                        };
                    }
                }
            }
        }
        for (self.api.global_enums) |global_enum| {
            if (!globalEnumMatches(global_enum.name, enum_ref)) continue;
            const zig_name = try names.pascal(self.arena, global_enum.name);
            const bits = bitfieldBits(global_enum.values);
            return .{
                .ref = .{ .enum_ref = .{
                    .owner = null,
                    .name = global_enum.name,
                    .bitfield = global_enum.is_bitfield,
                    .bitfield_bits = bits,
                } },
                .zig = try std.fmt.allocPrint(self.arena, "enums.{s}", .{zig_name}),
                .import_enums = true,
            };
        }
        self.reportUnresolved(
            provenance,
            .unresolved_enum_type,
            try std.fmt.allocPrint(self.arena, "Unresolved enum type: {s}", .{raw}),
        );
        return error.UnresolvedEnum;
    }
};

pub fn writeClassPath(writer: *std.Io.Writer, class: *const ExtensionApiJson.Class, root: []const u8) !void {
    try writer.writeAll(root);
    try writer.writeByte('/');
    if (class.api_type) |api_type| {
        try writer.writeAll(api_type);
        try writer.writeByte('/');
    }
    try names.writeSnake(writer, class.name);
    try writer.writeAll(".zig");
}

pub fn classPath(arena: Allocator, class: *const ExtensionApiJson.Class, root: []const u8) ![]const u8 {
    var buffer: std.Io.Writer.Allocating = .init(arena);
    try writeClassPath(&buffer.writer, class, root);
    return buffer.written();
}

fn indexOf(infos: []const Info, name: []const u8) ?usize {
    var low: usize = 0;
    var high: usize = infos.len;
    while (low < high) {
        const mid = low + (high - low) / 2;
        switch (std.mem.order(u8, infos[mid].class.name, name)) {
            .lt => low = mid + 1,
            .gt => high = mid,
            .eq => return mid,
        }
    }
    return null;
}

fn lessThanInfo(_: void, a: Info, b: Info) bool {
    return std.mem.order(u8, a.class.name, b.class.name) == .lt;
}

fn inferEnumArgument(
    arena: Allocator,
    api: ExtensionApiJson,
    class: *const ExtensionApiJson.Class,
    argument: *const ExtensionApiJson.Argument,
    description: []const u8,
) !?[]const u8 {
    const enum_ref = try inferEnumReference(arena, argument, description) orelse return null;
    return resolveDocEnum(arena, api, class, enum_ref);
}

fn inferBuiltinEnumArgument(
    arena: Allocator,
    api: ExtensionApiJson,
    builtin: *const ExtensionApiJson.BuiltinClass,
    argument: *const ExtensionApiJson.Argument,
    description: []const u8,
) !?[]const u8 {
    const enum_ref = try inferEnumReference(arena, argument, description) orelse return null;
    return resolveDocEnumBuiltin(arena, api, builtin, enum_ref);
}

fn inferEnumReference(
    arena: Allocator,
    argument: *const ExtensionApiJson.Argument,
    description: []const u8,
) !?[]const u8 {
    if (!std.mem.eql(u8, argument.type, "int") or argument.name.len == 0) return null;
    const clean_name = stripParamPrefix(argument.name);
    const marker = try std.fmt.allocPrint(arena, "[param {s}]", .{argument.name});
    const clean_marker = if (std.mem.eql(u8, clean_name, argument.name))
        marker
    else
        try std.fmt.allocPrint(arena, "[param {s}]", .{clean_name});

    var sentences = std.mem.splitScalar(u8, description, '.');
    while (sentences.next()) |sentence| {
        const raw_index = std.mem.indexOf(u8, sentence, marker);
        const clean_index = if (std.mem.eql(u8, marker, clean_marker))
            raw_index
        else
            std.mem.indexOf(u8, sentence, clean_marker);

        const param_index = blk: {
            const raw = raw_index orelse break :blk clean_index orelse continue;
            const clean = clean_index orelse break :blk raw;
            break :blk if (raw <= clean) raw else clean;
        };
        const uses_raw_marker = if (raw_index) |raw| param_index == raw else false;
        const marker_len = if (uses_raw_marker) marker.len else clean_marker.len;

        const after_param = sentence[param_index + marker_len ..];
        const enum_index = std.mem.indexOf(u8, after_param, "[enum ") orelse continue;
        if (std.mem.indexOf(u8, after_param[0..enum_index], "[param ") != null) continue;
        const enum_ref = findEnumTag(after_param[enum_index..]) orelse continue;
        if (!enumMatchesArgument(enum_ref, clean_name)) continue;
        return enum_ref;
    }
    return null;
}

fn stripParamPrefix(name: []const u8) []const u8 {
    return if (std.mem.startsWith(u8, name, "p_")) name["p_".len..] else name;
}

fn enumMatchesArgument(enum_ref: []const u8, argument_name: []const u8) bool {
    var reference = enum_ref;
    if (std.mem.startsWith(u8, reference, "@GlobalScope.")) reference = reference["@GlobalScope.".len..];
    const short_name = if (std.mem.lastIndexOfScalar(u8, reference, '.')) |dot| reference[dot + 1 ..] else reference;
    const clean_argument = stripParamPrefix(argument_name);

    var arg_buf: [128]u8 = undefined;
    var enum_buf: [128]u8 = undefined;
    const arg_len = normalizedLower(clean_argument, &arg_buf);
    const enum_len = normalizedLower(short_name, &enum_buf);
    if (arg_len < 3 or enum_len < 3) return false;
    return containsIgnoreCase(enum_buf[0..enum_len], arg_buf[0..arg_len]) or
        containsIgnoreCase(arg_buf[0..arg_len], enum_buf[0..enum_len]);
}

fn normalizedLower(input: []const u8, buffer: *[128]u8) usize {
    var length: usize = 0;
    for (input) |c| {
        if (c == '_') continue;
        if (length == buffer.len) break;
        buffer[length] = std.ascii.toLower(c);
        length += 1;
    }
    return length;
}

fn containsIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (needle.len == 0 or needle.len > haystack.len) return false;
    var index: usize = 0;
    while (index + needle.len <= haystack.len) : (index += 1) {
        if (std.mem.eql(u8, haystack[index .. index + needle.len], needle)) return true;
    }
    return false;
}

fn findEnumTag(text: []const u8) ?[]const u8 {
    const start_marker = "[enum ";
    var offset: usize = 0;
    while (std.mem.indexOf(u8, text[offset..], start_marker)) |relative| {
        const start = offset + relative + start_marker.len;
        const end = std.mem.indexOfScalar(u8, text[start..], ']') orelse return null;
        if (end != 0) return text[start .. start + end];
        offset = start + end + 1;
    }
    return null;
}

fn resolveDocEnum(
    arena: Allocator,
    api: ExtensionApiJson,
    current: *const ExtensionApiJson.Class,
    reference: []const u8,
) !?[]const u8 {
    if (std.mem.startsWith(u8, reference, "@GlobalScope.")) {
        const name = reference["@GlobalScope.".len..];
        if (api.hasGlobalEnum(name)) return try std.fmt.allocPrint(arena, "enum::{s}", .{name});
        return null;
    }

    if (std.mem.indexOfScalar(u8, reference, '.')) |dot| {
        const class_name = reference[0..dot];
        const enum_name = reference[dot + 1 ..];
        if (api.findClass(class_name)) |owner| {
            if (classHasEnum(owner, enum_name)) {
                return try std.fmt.allocPrint(arena, "enum::{s}.{s}", .{ class_name, enum_name });
            }
        }
        if (api.hasGlobalEnum(reference)) {
            return try std.fmt.allocPrint(arena, "enum::{s}", .{reference});
        }
        return null;
    }

    var owner = current;
    while (true) {
        if (classHasEnum(owner, reference)) {
            return try std.fmt.allocPrint(arena, "enum::{s}.{s}", .{ owner.name, reference });
        }
        const base_name = owner.inherits orelse break;
        owner = api.findClass(base_name) orelse break;
    }
    if (api.hasGlobalEnum(reference)) return try std.fmt.allocPrint(arena, "enum::{s}", .{reference});
    return null;
}

fn resolveDocEnumBuiltin(
    arena: Allocator,
    api: ExtensionApiJson,
    current: *const ExtensionApiJson.BuiltinClass,
    reference: []const u8,
) !?[]const u8 {
    if (std.mem.startsWith(u8, reference, "@GlobalScope.")) {
        const name = reference["@GlobalScope.".len..];
        if (api.hasGlobalEnum(name)) return try std.fmt.allocPrint(arena, "enum::{s}", .{name});
        return null;
    }

    if (std.mem.indexOfScalar(u8, reference, '.')) |dot| {
        const owner_name = reference[0..dot];
        const enum_name = reference[dot + 1 ..];
        if (api.findBuiltin(owner_name)) |owner| {
            if (builtinHasEnum(owner, enum_name)) {
                return try std.fmt.allocPrint(arena, "enum::{s}.{s}", .{ owner_name, enum_name });
            }
        }
        if (api.findClass(owner_name)) |owner| {
            if (classHasEnum(owner, enum_name)) {
                return try std.fmt.allocPrint(arena, "enum::{s}.{s}", .{ owner_name, enum_name });
            }
        }
        if (api.hasGlobalEnum(reference)) {
            return try std.fmt.allocPrint(arena, "enum::{s}", .{reference});
        }
        return null;
    }

    if (builtinHasEnum(current, reference)) {
        return try std.fmt.allocPrint(arena, "enum::{s}.{s}", .{ current.name, reference });
    }
    if (api.hasGlobalEnum(reference)) return try std.fmt.allocPrint(arena, "enum::{s}", .{reference});
    return null;
}

fn builtinHasEnum(builtin: *const ExtensionApiJson.BuiltinClass, name: []const u8) bool {
    for (builtin.enums) |builtin_enum| {
        if (std.mem.eql(u8, builtin_enum.name, name)) return true;
    }
    return false;
}

fn classHasEnum(class: *const ExtensionApiJson.Class, name: []const u8) bool {
    for (class.enums) |class_enum| {
        if (std.mem.eql(u8, class_enum.name, name)) return true;
    }
    return false;
}

fn buildVirtualNames(arena: Allocator, infos: []const Info, info: *const Info) ![]const VirtualName {
    var used: std.ArrayList([]const u8) = .empty;
    var entries: std.ArrayList(VirtualName) = .empty;

    for (info.class.methods) |method| {
        if (method.is_virtual) continue;
        const camel = try names.camel(arena, method.name);
        try used.append(arena, camel);
    }

    var current: ?*const Info = info;
    while (current) |class_info| {
        for (class_info.class.methods) |method| {
            if (!method.is_virtual) continue;
            var already = false;
            for (entries.items) |entry| {
                if (std.mem.eql(u8, entry.raw, method.name)) {
                    already = true;
                    break;
                }
            }
            if (already) continue;

            const camel = try names.camel(arena, method.name);
            var candidate = try std.fmt.allocPrint(arena, "_{s}", .{camel});
            while (isUsed(used.items, candidate)) {
                candidate = try std.fmt.allocPrint(arena, "{s}V", .{candidate});
            }

            try used.append(arena, candidate);
            try entries.append(arena, .{ .raw = method.name, .zig = candidate });
        }
        current = if (class_info.base) |base_index| &infos[base_index] else null;
    }

    return entries.toOwnedSlice(arena);
}

fn isUsed(used: []const []const u8, name: []const u8) bool {
    for (used) |existing| {
        if (std.mem.eql(u8, existing, name)) return true;
    }
    return false;
}

fn buildRenames(arena: Allocator, api: ExtensionApiJson) ![]const Rename {
    var signal_total: usize = 0;
    for (api.classes) |class| signal_total += class.signals.len;
    const signal_names = try arena.alloc([]const u8, signal_total);
    var signal_count: usize = 0;
    for (api.classes) |class| {
        for (class.signals) |signal| {
            signal_names[signal_count] = try names.pascal(arena, signal.name);
            signal_count += 1;
        }
    }

    const renames = try arena.alloc(Rename, api.classes.len);
    var rename_count: usize = 0;
    for (api.classes) |class| {
        for (signal_names[0..signal_count]) |signal_name| {
            if (!std.mem.eql(u8, class.name, signal_name)) continue;
            renames[rename_count] = .{
                .name = class.name,
                .alias = try std.fmt.allocPrint(arena, "{s}Class", .{class.name}),
            };
            rename_count += 1;
            break;
        }
    }
    return renames[0..rename_count];
}

fn bitfieldBits(values: []const ExtensionApiJson.GlobalEnumMember) u8 {
    var max_value: u64 = 0;
    for (values) |value| {
        if (value.value > 0) {
            max_value = @max(max_value, @as(u64, @intCast(value.value)));
        }
    }
    return if (max_value > std.math.maxInt(u32)) 64 else 32;
}

fn globalEnumMatches(global_name: []const u8, enum_ref: type_rules.EnumRef) bool {
    const owner = enum_ref.owner orelse return std.mem.eql(u8, global_name, enum_ref.name);
    if (!std.mem.startsWith(u8, global_name, owner)) return false;
    if (global_name.len != owner.len + 1 + enum_ref.name.len) return false;
    return global_name[owner.len] == '.' and std.mem.eql(u8, global_name[owner.len + 1 ..], enum_ref.name);
}

test "pointer resolution keeps primitive, class and native pointers" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const classes = [_]ExtensionApiJson.Class{.{ .name = "Node" }};
    const natives = [_]ExtensionApiJson.NativeStructure{.{ .name = "AudioFrame", .format = "" }};
    const resolver = try TypeResolver.init(
        arena,
        .{ .classes = &classes, .native_structures = &natives },
        "f32",
        &.{},
    );

    const node_return = try resolver.resolve("Node*", .return_value);
    try std.testing.expect(node_return.ref.isClassPtr());
    try std.testing.expectEqualStrings("?*Node", node_return.zig);
    try std.testing.expectEqualStrings("Node", node_return.import_class.?);
    try std.testing.expectEqualStrings("Node", node_return.ref.class_ptr.name);
    try std.testing.expect(node_return.ref.class_ptr.nullable);

    const native_argument = try resolver.resolveFor("AudioFrame*", .argument, .native_file);
    try std.testing.expectEqual(
        std.meta.Tag(type_ref.TypeRef).native_ptr,
        std.meta.activeTag(native_argument.ref),
    );
    try std.testing.expectEqualStrings("*native.AudioFrame", native_argument.zig);
    try std.testing.expect(native_argument.import_native);
    try std.testing.expectEqualStrings("AudioFrame", native_argument.ref.native_ptr);

    const byte_pointer = try resolver.resolve("const uint8_t*", .argument);
    try std.testing.expectEqual(
        std.meta.Tag(type_ref.TypeRef).primitive_ptr,
        std.meta.activeTag(byte_pointer.ref),
    );
    try std.testing.expectEqualStrings("*u8", byte_pointer.zig);
    try std.testing.expectEqualStrings("uint8_t", byte_pointer.ref.primitive_ptr);

    const void_return = try resolver.resolve("void*", .return_value);
    try std.testing.expectEqual(
        std.meta.Tag(type_ref.TypeRef).primitive_ptr,
        std.meta.activeTag(void_return.ref),
    );
    try std.testing.expectEqualStrings("?*anyopaque", void_return.zig);
    try std.testing.expectEqualStrings("void", void_return.ref.primitive_ptr);
}

test "every resolution path populates the semantic ref" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const classes = [_]ExtensionApiJson.Class{
        .{ .name = "Node", .enums = &.{.{ .name = "Mode" }} },
    };
    const natives = [_]ExtensionApiJson.NativeStructure{.{ .name = "AudioFrame", .format = "" }};
    const builtins = [_]ExtensionApiJson.BuiltinClass{
        .{ .name = "Vector2", .enums = &.{.{ .name = "Axis", .is_bitfield = true }} },
    };
    const global_enums = [_]ExtensionApiJson.GlobalEnum{
        .{ .name = "Error" },
        .{ .name = "MouseButtonMask", .is_bitfield = true, .values = &.{
            .{ .name = "LEFT", .value = 1 },
            .{ .name = "RIGHT", .value = 8589934592 },
        } },
    };
    const resolver = try TypeResolver.init(arena, .{
        .classes = &classes,
        .native_structures = &natives,
        .builtin_classes = &builtins,
        .global_enums = &global_enums,
    }, "f32", &.{"Vector2"});

    const void_ref = try resolver.resolve("void", .return_value);
    try std.testing.expect(void_ref.ref.isVoid());

    const boolean_ref = try resolver.resolve("bool", .argument);
    try std.testing.expectEqual(std.meta.Tag(type_ref.TypeRef).boolean, std.meta.activeTag(boolean_ref.ref));

    const integer_ref = try resolver.resolve("int", .argument);
    try std.testing.expectEqual(std.meta.Tag(type_ref.TypeRef).integer, std.meta.activeTag(integer_ref.ref));

    const float_ref = try resolver.resolve("float", .argument);
    try std.testing.expectEqual(std.meta.Tag(type_ref.TypeRef).floatValue, std.meta.activeTag(float_ref.ref));

    const variant_ref = try resolver.resolve("Variant", .argument);
    try std.testing.expect(variant_ref.ref.isVariant());

    const array_ref = try resolver.resolve("typedarray::Node", .argument);
    try std.testing.expectEqualStrings("Node", array_ref.ref.typed_array);
    try std.testing.expectEqualStrings("Array", array_ref.ref.builtinName().?);

    const dictionary_ref = try resolver.resolve("typeddictionary::StringName;Variant", .argument);
    try std.testing.expectEqualStrings("StringName;Variant", dictionary_ref.ref.typed_dictionary);
    try std.testing.expectEqualStrings("Dictionary", dictionary_ref.ref.builtinName().?);

    const builtin_ref = try resolver.resolve("Vector2", .argument);
    try std.testing.expectEqualStrings("Vector2", builtin_ref.ref.builtinName().?);

    const class_enum_ref = try resolver.resolve("enum::Node.Mode", .argument);
    try std.testing.expectEqualStrings("Node", class_enum_ref.ref.enum_ref.owner.?);
    try std.testing.expectEqualStrings("Mode", class_enum_ref.ref.enum_ref.name);
    try std.testing.expect(!class_enum_ref.ref.enum_ref.bitfield);

    const builtin_enum_ref = try resolver.resolve("enum::Vector2.Axis", .argument);
    try std.testing.expectEqualStrings("Vector2", builtin_enum_ref.ref.enum_ref.owner.?);
    try std.testing.expectEqualStrings("Axis", builtin_enum_ref.ref.enum_ref.name);
    try std.testing.expect(builtin_enum_ref.ref.enum_ref.bitfield);

    const global_enum_ref = try resolver.resolve("enum::Error", .argument);
    try std.testing.expect(global_enum_ref.ref.enum_ref.owner == null);
    try std.testing.expectEqualStrings("Error", global_enum_ref.ref.enum_ref.name);

    const global_bitfield_ref = try resolver.resolve("bitfield::MouseButtonMask", .argument);
    try std.testing.expect(global_bitfield_ref.ref.enum_ref.owner == null);
    try std.testing.expectEqualStrings("MouseButtonMask", global_bitfield_ref.ref.enum_ref.name);
    try std.testing.expect(global_bitfield_ref.ref.enum_ref.bitfield);
    try std.testing.expectEqual(@as(u8, 64), global_bitfield_ref.ref.enum_ref.bitfield_bits);

    const class_argument = try resolver.resolve("Node*", .argument);
    try std.testing.expectEqualStrings("Node", class_argument.ref.class_ptr.name);
    try std.testing.expect(!class_argument.ref.class_ptr.nullable);

    const opaque_ref = try resolver.resolve("const uint8_t **", .argument);
    try std.testing.expectEqualStrings("const uint8_t **", opaque_ref.ref.opaque_ptr);
}

test "class paths group by api type and snake-case the file name" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const grouped: ExtensionApiJson.Class = .{ .name = "TextServerManager", .api_type = "core" };
    const root: ExtensionApiJson.Class = .{ .name = "MainLoop" };
    try std.testing.expectEqualStrings(
        "classes/core/text_server_manager.zig",
        try classPath(arena, &grouped, "classes"),
    );
    try std.testing.expectEqualStrings(
        "classes/main_loop.zig",
        try classPath(arena, &root, "classes"),
    );
}

test "unknown pointer types fail closed with a precise diagnostic" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const resolver = try TypeResolver.init(arena, .{}, "f32", &.{});
    const raw = "const MissingThing*";
    const spelling = type_rules.split(raw);

    try std.testing.expectError(
        error.UnresolvedType,
        resolver.resolvePointer(raw, spelling, .argument, .class_file),
    );
    try std.testing.expectEqualStrings(
        "Unresolved pointer type: const MissingThing* (base named, pointer depth 1, scope class_file, position argument)",
        try resolver.unresolvedPointerMessage(raw, spelling, .argument, .class_file),
    );
}

test "unresolved type diagnostics carry logical provenance" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const resolver = try TypeResolver.init(arena, .{}, "f32", &.{});
    var sink: diagnostics.Sink = .{};
    diagnostics.captureInto(&sink);
    defer diagnostics.captureInto(null);

    const site: diagnostics.Provenance = .{
        .input = .extension_api_json,
        .declaration = .{ .kind = .class_method, .name = "Timer.start" },
    };
    try std.testing.expectError(
        error.UnresolvedType,
        resolver.resolveForSite("const MissingThing*", .argument, .class_file, site),
    );

    try std.testing.expectEqual(@as(usize, 1), sink.count);
    const emitted = sink.items[0];
    try std.testing.expectEqual(diagnostics.Code.unresolved_pointer_type, emitted.code);
    try std.testing.expectEqual(diagnostics.Input.extension_api_json, emitted.provenance.input);
    try std.testing.expectEqual(diagnostics.DeclarationKind.class_method, emitted.provenance.declaration.kind);
    try std.testing.expectEqualStrings("Timer.start", emitted.provenance.declaration.name.?);
    try std.testing.expectEqualStrings("const MissingThing*", emitted.provenance.spelling.?);
}

test "documented opaque pointer spellings keep their anyopaque fallback" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const resolver = try TypeResolver.init(arena, .{}, "f32", &.{});

    const packet_buffer = try resolver.resolve("const uint8_t **", .argument);
    try std.testing.expectEqualStrings("?*anyopaque", packet_buffer.zig);
    try std.testing.expectEqualStrings("const uint8_t **", packet_buffer.ref.opaque_ptr);

    const init_function = try resolver.resolve("const GDExtensionInitializationFunction*", .argument);
    try std.testing.expectEqualStrings("?*anyopaque", init_function.zig);
    try std.testing.expectEqualStrings("const GDExtensionInitializationFunction*", init_function.ref.opaque_ptr);
}

const std = @import("std");
const Allocator = std.mem.Allocator;

const diagnostics = @import("../diagnostics.zig");
const ExtensionApiJson = @import("../input/ExtensionApiJson.zig");
const names = @import("names.zig");
const type_ref = @import("type_ref.zig");
const type_rules = @import("type_rules.zig");
