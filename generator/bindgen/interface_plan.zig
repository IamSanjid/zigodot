pub fn build(
    arena: Allocator,
    io: Io,
    interface_json: InterfaceJson,
    options: Options,
) !Plan {
    const strip_deprecation = options.api.strip_deprecation;

    const decls = try withoutDeprecated(arena, InterfaceJson.TypeDecl, interface_json.types, strip_deprecation);

    const registry = try interface_types.Registry.init(arena, decls, false);

    var types: std.ArrayList(Type) = .empty;
    var enum_handle_aliases: std.ArrayList(Type) = .empty;
    var struct_functions: std.ArrayList(Type) = .empty;
    for (decls) |decl| {
        const planned = try planType(arena, registry, decl);
        try types.append(arena, planned);
        switch (planned) {
            .@"enum", .handle, .alias => try enum_handle_aliases.append(arena, planned),
            .@"struct", .function => try struct_functions.append(arena, planned),
        }
    }

    const functions = try withoutDeprecated(
        arena,
        InterfaceJson.InterfaceFunction,
        interface_json.interface,
        strip_deprecation,
    );
    const procs = try arena.alloc(Proc, functions.len);
    for (functions, 0..) |function, index| procs[index] = try planProc(arena, registry, function);

    const custom = (try custom_code.read(arena, io, options.custom_root, "interface.zig", options.custom_cache)) orelse overlay.Sections{};

    return .{
        .registry = registry,
        .types = types.items,
        .enum_handle_aliases = enum_handle_aliases.items,
        .struct_functions = struct_functions.items,
        .interface_functions = procs,
        .custom = custom,
        .copyright = interface_json._copyright,
    };
}

pub const Plan = struct {
    registry: interface_types.Registry,

    types: []const Type,

    enum_handle_aliases: []const Type,

    struct_functions: []const Type,

    interface_functions: []const Proc,

    custom: overlay.Sections,

    copyright: Description,
};

pub const Type = union(interface_types.Kind) {
    @"enum": Enum,
    handle: Handle,
    alias: Alias,
    @"struct": Structure,
    function: Function,
};

pub const Description = []const []const u8;

pub const Deprecated = common.Deprecated;

pub const TypeHeader = struct {
    name: []const u8,
    description: ?Description = null,
    deprecated: ?Deprecated = null,
};

pub const Enum = struct {
    header: TypeHeader,

    zig_name: []const u8,
    is_bitfield: bool,
    values: []const EnumValue,
};

pub const EnumValue = struct {
    name: []const u8,
    value: i64,
    description: ?Description = null,
};

pub const Handle = struct {
    header: TypeHeader,

    zig_name: []const u8,
};

pub const Alias = struct {
    header: TypeHeader,

    zig_name: []const u8,

    target: []const u8,
};

pub const Structure = struct {
    header: TypeHeader,

    zig_name: []const u8,

    members: []const Member,
};

pub const Member = struct {
    name: []const u8,
    description: ?Description = null,

    zig: []const u8,
};

pub const Function = struct {
    header: TypeHeader,

    zig_name: []const u8,

    arguments: []const Argument,

    return_value: ?ReturnValue,
};

pub const Argument = struct {
    name: ?[]const u8 = null,
    description: ?Description = null,

    zig: []const u8,
};

pub const ReturnValue = struct {
    description: ?Description = null,

    zig: []const u8,
};

pub const Proc = struct {
    name: []const u8,
    description: Description,
    since: []const u8,
    deprecated: ?Deprecated = null,
    see: ?[]const []const u8 = null,
    legacy_type_name: ?[]const u8 = null,

    arguments: []const Argument,

    return_value: ?ReturnValue,
};

fn planType(arena: Allocator, registry: interface_types.Registry, decl: InterfaceJson.TypeDecl) !Type {
    const zig_name = registry.get(decl.name).?.zig;
    const header: TypeHeader = .{
        .name = decl.name,
        .description = decl.description,
        .deprecated = try planDeprecated(arena, registry, decl.deprecated),
    };
    return switch (decl.data) {
        .@"enum" => |enum_type| {
            try validateEnumValues(decl.name, enum_type);
            return .{ .@"enum" = .{
                .header = header,
                .zig_name = zig_name,
                .is_bitfield = enum_type.is_bitfield,
                .values = try planEnumValues(arena, enum_type.values),
            } };
        },
        .handle => .{ .handle = .{ .header = header, .zig_name = zig_name } },
        .alias => |alias| .{ .alias = .{
            .header = header,
            .zig_name = zig_name,
            .target = try resolveType(arena, registry, alias.type),
        } },
        .@"struct" => |structure| .{ .@"struct" = .{
            .header = header,
            .zig_name = zig_name,
            .members = try planMembers(arena, registry, structure.members),
        } },
        .function => |function| .{ .function = .{
            .header = header,
            .zig_name = zig_name,
            .arguments = try planArguments(arena, registry, function.arguments),
            .return_value = try planReturnValue(arena, registry, function.return_value),
        } },
    };
}

fn planProc(arena: Allocator, registry: interface_types.Registry, function: InterfaceJson.InterfaceFunction) !Proc {
    return .{
        .name = function.name,
        .description = function.description,
        .since = function.since,
        .deprecated = try planDeprecated(arena, registry, function.deprecated),
        .see = function.see,
        .legacy_type_name = function.legacy_type_name,
        .arguments = try planArguments(arena, registry, function.arguments),
        .return_value = try planReturnValue(arena, registry, function.return_value),
    };
}

fn planDeprecated(
    arena: Allocator,
    registry: interface_types.Registry,
    raw: ?InterfaceJson.Deprecated,
) !?Deprecated {
    const deprecated = raw orelse return null;
    return .{
        .since = deprecated.since,
        .message = deprecated.message,
        .replace_with = if (deprecated.replace_with) |raw_name|
            try plannedReplacement(arena, registry, raw_name)
        else
            null,
    };
}

fn plannedReplacement(arena: Allocator, registry: interface_types.Registry, raw: []const u8) ![]const u8 {
    if (registry.get(raw)) |entry| return entry.zig;
    const buffer = try arena.dupe(u8, raw);
    return buffer[0..interface_types.mangleInPlace(buffer, &interface_types.default_removals)];
}

fn validateEnumValues(raw_name: []const u8, enum_type: InterfaceJson.EnumType) !void {
    for (enum_type.values) |value| {
        if (value.value >= 0) continue;
        diagnostics.reportWith(
            .negative_enum_value,
            .{
                .input = .gdextension_interface_json,
                .declaration = .{ .kind = .global_enum, .name = raw_name },
                .spelling = value.name,
            },
            .err,
            "interface enum {s}: negative value for {s}",
            .{ raw_name, value.name },
        );
        return error.NegativeEnumValue;
    }
}

fn planEnumValues(arena: Allocator, values: []const InterfaceJson.EnumMember) ![]const EnumValue {
    const planned = try arena.alloc(EnumValue, values.len);
    for (values, 0..) |value, index| {
        planned[index] = .{
            .name = value.name,
            .value = value.value,
            .description = value.description,
        };
    }
    return planned;
}

fn planMembers(
    arena: Allocator,
    registry: interface_types.Registry,
    members: []const InterfaceJson.Member,
) ![]const Member {
    const planned = try arena.alloc(Member, members.len);
    for (members, 0..) |member, index| {
        planned[index] = .{
            .name = member.name,
            .description = member.description,
            .zig = try resolveType(arena, registry, member.type),
        };
    }
    return planned;
}

fn planArguments(
    arena: Allocator,
    registry: interface_types.Registry,
    arguments: []const InterfaceJson.Argument,
) ![]const Argument {
    const planned = try arena.alloc(Argument, arguments.len);
    for (arguments, 0..) |argument, index| {
        planned[index] = .{
            .name = argument.name,
            .description = argument.description,
            .zig = try resolveType(arena, registry, argument.type),
        };
    }
    return planned;
}

fn planReturnValue(
    arena: Allocator,
    registry: interface_types.Registry,
    return_value: ?InterfaceJson.ReturnSpec,
) !?ReturnValue {
    const raw = return_value orelse return null;
    return .{
        .description = raw.description,
        .zig = try resolveType(arena, registry, raw.type),
    };
}

fn resolveType(arena: Allocator, registry: interface_types.Registry, raw_type: []const u8) ![]const u8 {
    var buffer: Io.Writer.Allocating = .init(arena);
    try type_spelling.writeType(&buffer.writer, registry, raw_type);
    return buffer.written();
}

fn withoutDeprecated(
    arena: Allocator,
    comptime T: type,
    items: []const T,
    strip_deprecation: bool,
) ![]const T {
    if (!strip_deprecation) return items;

    var kept: std.ArrayList(T) = .empty;
    for (items) |item| {
        if (isStripped(item.deprecated, strip_deprecation)) continue;
        try kept.append(arena, item);
    }
    return kept.items;
}

fn isStripped(deprecated: ?InterfaceJson.Deprecated, strip_deprecation: bool) bool {
    return strip_deprecation and deprecated != null;
}

pub fn verify(
    arena: Allocator,
    io: Io,
    plan: *const Plan,
    interface_json: InterfaceJson,
    strip_deprecation: bool,
    custom_root: []const u8,
) !void {
    try verifyTypes(plan, interface_json, strip_deprecation);
    try verifyPasses(plan);
    try verifyRegistry(plan);
    try verifyProcs(plan, interface_json, strip_deprecation);
    try verifyOverlay(arena, io, plan, interface_json, custom_root);
}

const VerifyFailure = error{
    PlanInputMismatch,

    PassPartitionMismatch,

    SpellingMismatch,

    OverlayMismatch,
};

fn fail(err: VerifyFailure, comptime fmt: []const u8, args: anytype) VerifyFailure {
    common_verify.report(fmt, args);
    return err;
}

fn verifyTypes(plan: *const Plan, interface_json: InterfaceJson, strip_deprecation: bool) !void {
    var expected_types: usize = 0;
    for (interface_json.types) |decl| {
        if (!isStripped(decl.deprecated, strip_deprecation)) expected_types += 1;
    }
    try plan_verify.expectCount("interface types", plan.types.len, expected_types);

    var index: usize = 0;
    for (interface_json.types) |decl| {
        if (isStripped(decl.deprecated, strip_deprecation)) continue;
        const planned = plan.types[index];
        if (!std.mem.eql(u8, typeName(planned), decl.name)) {
            return fail(
                error.PlanInputMismatch,
                "interface type {d}: planned `{s}`, input declares `{s}`",
                .{ index, typeName(planned), decl.name },
            );
        }
        if (std.meta.activeTag(planned) != std.meta.activeTag(decl.data)) {
            return fail(
                error.PlanInputMismatch,
                "interface type {d} (`{s}`): planned kind {s}, input declares {s}",
                .{ index, decl.name, @tagName(std.meta.activeTag(planned)), @tagName(std.meta.activeTag(decl.data)) },
            );
        }
        try expectTypeFacts(index, planned, decl);
        index += 1;
    }
}

fn expectTypeFacts(index: usize, planned: Type, declared: InterfaceJson.TypeDecl) VerifyFailure!void {
    switch (planned) {
        .@"enum" => |entry| {
            try expectEnumFacts(index, entry, declared.data.@"enum");
        },
        .handle => {},
        .alias => {},
        .@"struct" => |entry| {
            const members = declared.data.@"struct".members;
            if (entry.members.len != members.len) {
                return fail(
                    error.PlanInputMismatch,
                    "struct `{s}`: planned {d} members, declaration has {d}",
                    .{ entry.header.name, entry.members.len, members.len },
                );
            }
            for (entry.members, members) |member, declared_member| {
                if (!std.mem.eql(u8, member.name, declared_member.name)) {
                    return fail(
                        error.PlanInputMismatch,
                        "struct `{s}`: planned member `{s}`, declaration has `{s}`",
                        .{ entry.header.name, member.name, declared_member.name },
                    );
                }
            }
        },
        .function => |entry| {
            const function = declared.data.function;
            try expectArguments("function", entry.header.name, function.arguments, entry.arguments);
            try expectReturnValue("function", entry.header.name, function.return_value, entry.return_value);
        },
    }
}

fn expectEnumFacts(index: usize, entry: Enum, declared: InterfaceJson.EnumType) VerifyFailure!void {
    if (entry.is_bitfield != declared.is_bitfield) {
        return fail(
            error.PlanInputMismatch,
            "enum {d} (`{s}`): planned is_bitfield {}, declaration has {}",
            .{ index, entry.header.name, entry.is_bitfield, declared.is_bitfield },
        );
    }
    if (entry.values.len != declared.values.len) {
        return fail(
            error.PlanInputMismatch,
            "enum `{s}`: planned {d} values, declaration has {d}",
            .{ entry.header.name, entry.values.len, declared.values.len },
        );
    }
    for (entry.values, declared.values) |value, declared_value| {
        if (!std.mem.eql(u8, value.name, declared_value.name) or value.value != declared_value.value) {
            return fail(
                error.PlanInputMismatch,
                "enum `{s}`: planned variant `{s}` = {d}, declaration has `{s}` = {d}",
                .{ entry.header.name, value.name, value.value, declared_value.name, declared_value.value },
            );
        }
    }
}

fn verifyPasses(plan: *const Plan) !void {
    if (plan.enum_handle_aliases.len + plan.struct_functions.len != plan.types.len) {
        return fail(
            error.PassPartitionMismatch,
            "interface passes cover {d} + {d} entries, the plan has {d} types",
            .{ plan.enum_handle_aliases.len, plan.struct_functions.len, plan.types.len },
        );
    }

    var alias_index: usize = 0;
    var other_index: usize = 0;
    for (plan.types, 0..) |entry, index| {
        const in_alias_pass = isEnumHandleAlias(entry);
        const group = if (in_alias_pass) plan.enum_handle_aliases else plan.struct_functions;
        const group_index = if (in_alias_pass) alias_index else other_index;
        if (group_index == group.len) {
            return fail(
                error.PassPartitionMismatch,
                "interface type {d} (`{s}`) is missing from its pass",
                .{ index, typeName(entry) },
            );
        }
        const grouped = group[group_index];
        if (!std.mem.eql(u8, typeName(grouped), typeName(entry)) or
            std.meta.activeTag(grouped) != std.meta.activeTag(entry))
        {
            return fail(
                error.PassPartitionMismatch,
                "interface {s} pass entry {d} is `{s}`, expected planned type {d} (`{s}`)",
                .{
                    if (in_alias_pass) "enum/handle/alias" else "struct/function",
                    group_index,
                    typeName(grouped),
                    index,
                    typeName(entry),
                },
            );
        }
        if (in_alias_pass) alias_index += 1 else other_index += 1;
    }
}

fn verifyRegistry(plan: *const Plan) VerifyFailure!void {
    if (plan.registry.entries.len != plan.types.len) {
        return fail(
            error.SpellingMismatch,
            "interface registry indexes {d} types, the plan has {d}",
            .{ plan.registry.entries.len, plan.types.len },
        );
    }

    for (plan.types) |entry| {
        const name = typeName(entry);
        const registered = plan.registry.get(name) orelse return fail(
            error.SpellingMismatch,
            "planned type `{s}` is absent from the interface registry",
            .{name},
        );
        if (registered.kind != std.meta.activeTag(entry)) {
            return fail(
                error.SpellingMismatch,
                "planned type `{s}` is {s}, the registry records {s}",
                .{ name, @tagName(std.meta.activeTag(entry)), @tagName(registered.kind) },
            );
        }
        switch (entry) {
            .@"enum" => |planned| {
                try expectWrapperName(name, planned.zig_name, registered);
                for (planned.values) |value| {
                    if (value.name.len == 0) {
                        return fail(
                            error.SpellingMismatch,
                            "enum `{s}` planned an empty variant name",
                            .{name},
                        );
                    }
                }
            },
            .handle => |planned| try expectWrapperName(name, planned.zig_name, registered),
            .alias => |planned| {
                try expectWrapperName(name, planned.zig_name, registered);
                if (planned.target.len == 0) {
                    return fail(
                        error.SpellingMismatch,
                        "alias `{s}` planned an empty target spelling",
                        .{name},
                    );
                }
            },
            .@"struct" => |planned| {
                try expectWrapperName(name, planned.zig_name, registered);
                for (planned.members, 0..) |member, member_index| {
                    if (member.zig.len == 0) {
                        return fail(
                            error.SpellingMismatch,
                            "struct `{s}` member {d} (`{s}`) has an empty planned spelling",
                            .{ name, member_index, member.name },
                        );
                    }
                }
            },
            .function => |planned| {
                try expectWrapperName(name, planned.zig_name, registered);
                for (planned.arguments) |argument| try expectArgumentSpelling(name, argument);
                if (planned.return_value) |value| try expectReturnSpelling(name, value);
            },
        }
    }
}

fn verifyProcs(plan: *const Plan, interface_json: InterfaceJson, strip_deprecation: bool) !void {
    var expected_functions: usize = 0;
    for (interface_json.interface) |function| {
        if (!isStripped(function.deprecated, strip_deprecation)) expected_functions += 1;
    }
    try plan_verify.expectCount(
        "interface functions",
        plan.interface_functions.len,
        expected_functions,
    );

    var index: usize = 0;
    for (interface_json.interface) |function| {
        if (isStripped(function.deprecated, strip_deprecation)) continue;
        const planned = plan.interface_functions[index];
        if (!std.mem.eql(u8, planned.name, function.name)) {
            return fail(
                error.PlanInputMismatch,
                "interface function {d}: planned `{s}`, input declares `{s}`",
                .{ index, planned.name, function.name },
            );
        }
        try expectArguments("interface function", planned.name, function.arguments, planned.arguments);
        try expectReturnValue("interface function", planned.name, function.return_value, planned.return_value);
        if (!std.mem.eql(u8, planned.since, function.since)) {
            return fail(
                error.PlanInputMismatch,
                "interface function `{s}`: planned Since `{s}`, input declares `{s}`",
                .{ planned.name, planned.since, function.since },
            );
        }
        index += 1;
    }
}

fn verifyOverlay(
    arena: Allocator,
    io: Io,
    plan: *const Plan,
    interface_json: InterfaceJson,
    custom_root: []const u8,
) !void {
    try expectCopyright(plan.copyright, interface_json._copyright);

    const loaded = (try custom_code.read(arena, io, custom_root, "interface.zig", null)) orelse overlay.Sections{};
    try expectSameSections(plan.custom, loaded);
}

fn expectWrapperName(
    decl_name: []const u8,
    planned_name: []const u8,
    registered: interface_types.InterfaceType,
) VerifyFailure!void {
    if (planned_name.len == 0) {
        return fail(error.SpellingMismatch, "type `{s}` planned an empty wrapper name", .{decl_name});
    }
    if (!std.mem.eql(u8, planned_name, registered.zig)) {
        return fail(
            error.SpellingMismatch,
            "type `{s}` planned wrapper name `{s}`, the registry maps it to `{s}`",
            .{ decl_name, planned_name, registered.zig },
        );
    }
}

fn expectArguments(
    owner_kind: []const u8,
    owner_name: []const u8,
    declared: []const InterfaceJson.Argument,
    planned: []const Argument,
) VerifyFailure!void {
    if (planned.len != declared.len) {
        return fail(
            error.PlanInputMismatch,
            "{s} `{s}`: planned {d} arguments, declaration has {d}",
            .{ owner_kind, owner_name, planned.len, declared.len },
        );
    }
    for (planned, declared) |argument, declared_argument| {
        if (argument.zig.len == 0) {
            return fail(
                error.SpellingMismatch,
                "{s} `{s}` argument `{s}` has an empty planned spelling",
                .{ owner_kind, owner_name, argument.name orelse declared_argument.name orelse "?" },
            );
        }
        const planned_name = argument.name orelse "";
        const declared_name = declared_argument.name orelse "";
        if (!std.mem.eql(u8, planned_name, declared_name)) {
            return fail(
                error.PlanInputMismatch,
                "{s} `{s}`: planned argument `{s}`, declaration has `{s}`",
                .{ owner_kind, owner_name, planned_name, declared_name },
            );
        }
    }
}

fn expectArgumentSpelling(owner_name: []const u8, argument: Argument) VerifyFailure!void {
    if (argument.zig.len != 0) return;
    return fail(
        error.SpellingMismatch,
        "function `{s}` argument `{s}` has an empty planned spelling",
        .{ owner_name, argument.name orelse "?" },
    );
}

fn expectReturnSpelling(owner_name: []const u8, value: ReturnValue) VerifyFailure!void {
    if (value.zig.len != 0) return;
    return fail(
        error.SpellingMismatch,
        "function `{s}` has an empty planned return spelling",
        .{owner_name},
    );
}

fn expectReturnValue(
    owner_kind: []const u8,
    owner_name: []const u8,
    declared: ?InterfaceJson.ReturnSpec,
    planned: ?ReturnValue,
) VerifyFailure!void {
    if (declared == null) {
        if (planned != null) {
            return fail(
                error.PlanInputMismatch,
                "{s} `{s}`: planned a return spelling for a void declaration",
                .{ owner_kind, owner_name },
            );
        }
        return;
    }
    const value = planned orelse return fail(
        error.PlanInputMismatch,
        "{s} `{s}`: missing planned return spelling",
        .{ owner_kind, owner_name },
    );
    if (value.zig.len == 0) {
        return fail(
            error.SpellingMismatch,
            "{s} `{s}`: empty planned return spelling",
            .{ owner_kind, owner_name },
        );
    }
}

fn expectCopyright(planned: Description, loaded: InterfaceJson.Description) VerifyFailure!void {
    if (planned.len != loaded.len) {
        return fail(
            error.OverlayMismatch,
            "interface wrapper copyright has {d} lines, loaded interface JSON has {d}",
            .{ planned.len, loaded.len },
        );
    }
    for (planned, loaded, 0..) |planned_line, loaded_line, index| {
        if (!std.mem.eql(u8, planned_line, loaded_line)) {
            return fail(
                error.OverlayMismatch,
                "interface wrapper copyright line {d} is `{s}`, loaded value is `{s}`",
                .{ index, planned_line, loaded_line },
            );
        }
    }
}

fn expectSameSections(planned: overlay.Sections, loaded: overlay.Sections) VerifyFailure!void {
    if (!std.mem.eql(u8, planned.imports, loaded.imports)) {
        return fail(
            error.OverlayMismatch,
            "interface wrapper custom imports changed after the plan was built",
            .{},
        );
    }
    try expectSameBlocks("method", planned.methods, loaded.methods);
    try expectSameBlocks("replacement", planned.replacements, loaded.replacements);
    if (planned.extensions.len != loaded.extensions.len) {
        return fail(
            error.OverlayMismatch,
            "interface wrapper custom extensions: planned {d}, loaded {d}",
            .{ planned.extensions.len, loaded.extensions.len },
        );
    }
    for (planned.extensions, loaded.extensions, 0..) |planned_section, loaded_section, index| {
        if (!std.mem.eql(u8, planned_section.target, loaded_section.target) or
            planned_section.propagate != loaded_section.propagate)
        {
            return fail(
                error.OverlayMismatch,
                "interface wrapper custom extension {d} (`{s}`) changed after the plan was built",
                .{ index, loaded_section.target },
            );
        }
        if (!std.mem.eql(u8, planned_section.code, loaded_section.code)) {
            return fail(
                error.OverlayMismatch,
                "interface wrapper custom extension {d} (`{s}`) code changed after the plan was built",
                .{ index, loaded_section.target },
            );
        }
    }
}

fn expectSameBlocks(
    label: []const u8,
    planned: []const overlay.Section,
    loaded: []const overlay.Section,
) VerifyFailure!void {
    if (planned.len != loaded.len) {
        return fail(
            error.OverlayMismatch,
            "interface wrapper custom {s} blocks: planned {d}, loaded {d}",
            .{ label, planned.len, loaded.len },
        );
    }
    for (planned, loaded, 0..) |planned_section, loaded_section, index| {
        if (!std.mem.eql(u8, planned_section.name, loaded_section.name)) {
            return fail(
                error.OverlayMismatch,
                "interface wrapper custom {s} block {d} is `{s}`, loaded `{s}`",
                .{ label, index, planned_section.name, loaded_section.name },
            );
        }
        if (!std.mem.eql(u8, planned_section.code, loaded_section.code)) {
            return fail(
                error.OverlayMismatch,
                "interface wrapper custom {s} block {d} (`{s}`) code changed after the plan was built",
                .{ label, index, planned_section.name },
            );
        }
    }
}

fn isEnumHandleAlias(entry: Type) bool {
    return switch (entry) {
        .@"enum", .handle, .alias => true,
        .@"struct", .function => false,
    };
}

test "plan resolves spellings, strips once, and classifies the passes" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const interface_json = test_interface;

    const stripped = try build(arena, std.testing.io, interface_json, testOptions(true));
    try verify(arena, std.testing.io, &stripped, interface_json, true, custom_code.default_root);

    try expectTypeNames(stripped.types, &.{
        "GDExtensionAlphaEnum",
        "GDExtensionBetaHandle",
        "GDExtensionGammaAlias",
        "GDExtensionDeltaFunction",
        "GDExtensionEpsilonStruct",
    });
    try std.testing.expect(stripped.types[0] == .@"enum");
    try std.testing.expect(stripped.types[1] == .handle);
    try std.testing.expect(stripped.types[2] == .alias);
    try std.testing.expect(stripped.types[3] == .function);
    try std.testing.expect(stripped.types[4] == .@"struct");

    try std.testing.expectEqualStrings("AlphaEnum", stripped.types[0].@"enum".zig_name);
    try std.testing.expectEqualStrings("BetaHandle", stripped.types[1].handle.zig_name);
    try std.testing.expectEqualStrings("GammaAlias", stripped.types[2].alias.zig_name);
    try std.testing.expectEqualStrings("u8", stripped.types[2].alias.target);

    const epsilon = stripped.types[4].@"struct";
    try std.testing.expectEqualStrings("EpsilonStruct", epsilon.zig_name);
    try std.testing.expectEqual(@as(usize, 3), epsilon.members.len);
    try std.testing.expectEqualStrings("count", epsilon.members[0].name);
    try std.testing.expectEqualStrings("Number of entries.", epsilon.members[0].description.?[0]);
    try std.testing.expectEqualStrings("i32", epsilon.members[0].zig);
    try std.testing.expectEqualStrings("[*c]BetaHandle", epsilon.members[1].zig);
    try std.testing.expectEqualStrings("[*c]u8", epsilon.members[2].zig);

    const delta = stripped.types[3].function;
    try std.testing.expectEqualStrings("DeltaFunction", delta.zig_name);
    try std.testing.expectEqual(@as(usize, 3), delta.arguments.len);
    try std.testing.expectEqualStrings("p_struct", delta.arguments[0].name.?);
    try std.testing.expectEqualStrings("?*EpsilonStruct", delta.arguments[0].zig);
    try std.testing.expect(delta.arguments[1].name == null);
    try std.testing.expectEqualStrings("[*c]const u8", delta.arguments[1].zig);
    try std.testing.expectEqualStrings("usize", delta.arguments[2].zig);
    try std.testing.expectEqualStrings("?*EpsilonStruct", delta.return_value.?.zig);

    try expectTypeNames(stripped.enum_handle_aliases, &.{
        "GDExtensionAlphaEnum",
        "GDExtensionBetaHandle",
        "GDExtensionGammaAlias",
    });
    try expectTypeNames(stripped.struct_functions, &.{
        "GDExtensionDeltaFunction",
        "GDExtensionEpsilonStruct",
    });

    try std.testing.expectEqual(@as(usize, 2), stripped.interface_functions.len);
    const alpha = stripped.interface_functions[0];
    try std.testing.expectEqualStrings("alpha_proc", alpha.name);
    try std.testing.expectEqualStrings("Allocates memory.", alpha.description[0]);
    try std.testing.expectEqualStrings("4.0", alpha.since);
    try std.testing.expectEqual(@as(usize, 2), alpha.arguments.len);
    try std.testing.expectEqualStrings("p_bytes", alpha.arguments[0].name.?);
    try std.testing.expectEqualStrings("The amount of memory.", alpha.arguments[0].description.?[0]);
    try std.testing.expectEqualStrings("usize", alpha.arguments[0].zig);
    try std.testing.expectEqualStrings("?*EpsilonStruct", alpha.arguments[1].zig);
    try std.testing.expectEqualStrings("bool", alpha.return_value.?.zig);
    try std.testing.expectEqualStrings("Whether the call succeeded.", alpha.return_value.?.description.?[0]);
    try std.testing.expectEqualStrings("beta_proc", stripped.interface_functions[1].name);
    try std.testing.expect(stripped.interface_functions[1].return_value == null);

    try std.testing.expectEqual(stripped.types.len, stripped.registry.entries.len);
    try std.testing.expect(stripped.registry.get("GDExtensionDeprecatedStruct") == null);
    try std.testing.expect(stripped.registry.get("GDExtensionDeprecatedEnum") == null);

    try std.testing.expectEqual(@as(usize, 2), stripped.copyright.len);
    try std.testing.expectEqualStrings("Copyright (c) test.", stripped.copyright[0]);

    const full = try build(arena, std.testing.io, interface_json, testOptions(false));
    try verify(arena, std.testing.io, &full, interface_json, false, custom_code.default_root);

    try expectTypeNames(full.types, &.{
        "GDExtensionAlphaEnum",
        "GDExtensionDeprecatedStruct",
        "GDExtensionBetaHandle",
        "GDExtensionGammaAlias",
        "GDExtensionDeltaFunction",
        "GDExtensionEpsilonStruct",
        "GDExtensionDeprecatedEnum",
    });
    try expectTypeNames(full.enum_handle_aliases, &.{
        "GDExtensionAlphaEnum",
        "GDExtensionBetaHandle",
        "GDExtensionGammaAlias",
        "GDExtensionDeprecatedEnum",
    });
    try expectTypeNames(full.struct_functions, &.{
        "GDExtensionDeprecatedStruct",
        "GDExtensionDeltaFunction",
        "GDExtensionEpsilonStruct",
    });
    try std.testing.expectEqual(full.types.len, full.registry.entries.len);
    try std.testing.expect(full.registry.get("GDExtensionDeprecatedStruct") != null);

    try std.testing.expectEqual(@as(usize, 3), full.interface_functions.len);
    try std.testing.expectEqualStrings("deprecated_proc", full.interface_functions[1].name);
}

test "verify rejects drifted type and pass lists" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const planned = try build(arena, std.testing.io, test_interface, testOptions(true));
    try verify(arena, std.testing.io, &planned, test_interface, true, custom_code.default_root);

    try std.testing.expectError(
        error.PlanCoverageMismatch,
        verify(arena, std.testing.io, &planned, test_interface, false, custom_code.default_root),
    );

    var missing = planned;
    missing.types = planned.types[0 .. planned.types.len - 1];
    try std.testing.expectError(
        error.PlanCoverageMismatch,
        verify(arena, std.testing.io, &missing, test_interface, true, custom_code.default_root),
    );

    const types = try arena.dupe(Type, planned.types);
    types[2] = types[1];
    var duplicated = planned;
    duplicated.types = types;
    try std.testing.expectError(
        error.PlanInputMismatch,
        verify(arena, std.testing.io, &duplicated, test_interface, true, custom_code.default_root),
    );

    const retagged = try arena.dupe(Type, planned.types);
    const alpha = retagged[0].@"enum";
    retagged[0] = .{ .handle = .{ .header = alpha.header, .zig_name = alpha.zig_name } };
    var wrong_kind = planned;
    wrong_kind.types = retagged;
    try std.testing.expectError(
        error.PlanInputMismatch,
        verify(arena, std.testing.io, &wrong_kind, test_interface, true, custom_code.default_root),
    );

    const aliases = try arena.dupe(Type, planned.enum_handle_aliases);
    aliases[1] = aliases[0];
    var duplicated_pass = planned;
    duplicated_pass.enum_handle_aliases = aliases;
    try std.testing.expectError(
        error.PassPartitionMismatch,
        verify(arena, std.testing.io, &duplicated_pass, test_interface, true, custom_code.default_root),
    );

    var short_pass = planned;
    short_pass.enum_handle_aliases = planned.enum_handle_aliases[0 .. planned.enum_handle_aliases.len - 1];
    try std.testing.expectError(
        error.PassPartitionMismatch,
        verify(arena, std.testing.io, &short_pass, test_interface, true, custom_code.default_root),
    );

    const misplaced = try arena.dupe(Type, planned.enum_handle_aliases);
    misplaced[0] = planned.struct_functions[0];
    var wrong_pass = planned;
    wrong_pass.enum_handle_aliases = misplaced;
    try std.testing.expectError(
        error.PassPartitionMismatch,
        verify(arena, std.testing.io, &wrong_pass, test_interface, true, custom_code.default_root),
    );
}

test "verify rejects missing registry entries and empty spellings" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const planned = try build(arena, std.testing.io, test_interface, testOptions(true));
    try verify(arena, std.testing.io, &planned, test_interface, true, custom_code.default_root);

    var short_registry = planned;
    short_registry.registry = .{
        .entries = planned.registry.entries[0 .. planned.registry.entries.len - 1],
    };
    try std.testing.expectError(
        error.SpellingMismatch,
        verify(arena, std.testing.io, &short_registry, test_interface, true, custom_code.default_root),
    );

    const unnamed = try arena.dupe(Type, planned.types);
    unnamed[0].@"enum".zig_name = "";
    var empty_name = planned;
    empty_name.types = unnamed;
    try std.testing.expectError(
        error.SpellingMismatch,
        verify(arena, std.testing.io, &empty_name, test_interface, true, custom_code.default_root),
    );

    const renamed = try arena.dupe(Type, planned.types);
    renamed[1].handle.zig_name = "NotTheHandle";
    var wrong_name = planned;
    wrong_name.types = renamed;
    try std.testing.expectError(
        error.SpellingMismatch,
        verify(arena, std.testing.io, &wrong_name, test_interface, true, custom_code.default_root),
    );

    const unaliased = try arena.dupe(Type, planned.types);
    unaliased[2].alias.target = "";
    var empty_target = planned;
    empty_target.types = unaliased;
    try std.testing.expectError(
        error.SpellingMismatch,
        verify(arena, std.testing.io, &empty_target, test_interface, true, custom_code.default_root),
    );

    const restructured = try arena.dupe(Type, planned.types);
    const members = try arena.dupe(Member, restructured[4].@"struct".members);
    members[0].zig = "";
    restructured[4].@"struct".members = members;
    var empty_member = planned;
    empty_member.types = restructured;
    try std.testing.expectError(
        error.SpellingMismatch,
        verify(arena, std.testing.io, &empty_member, test_interface, true, custom_code.default_root),
    );
}

test "verify rejects drifted interface functions" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const planned = try build(arena, std.testing.io, test_interface, testOptions(true));
    try verify(arena, std.testing.io, &planned, test_interface, true, custom_code.default_root);

    const procs = try arena.dupe(Proc, planned.interface_functions);
    std.mem.swap(Proc, &procs[0], &procs[1]);
    var reordered = planned;
    reordered.interface_functions = procs;
    try std.testing.expectError(
        error.PlanInputMismatch,
        verify(arena, std.testing.io, &reordered, test_interface, true, custom_code.default_root),
    );

    var missing = planned;
    missing.interface_functions = planned.interface_functions[0..1];
    try std.testing.expectError(
        error.PlanCoverageMismatch,
        verify(arena, std.testing.io, &missing, test_interface, true, custom_code.default_root),
    );

    const call_procs = try arena.dupe(Proc, planned.interface_functions);
    const arguments = try arena.dupe(Argument, call_procs[0].arguments);
    arguments[0].zig = "";
    call_procs[0].arguments = arguments;
    var empty_argument = planned;
    empty_argument.interface_functions = call_procs;
    try std.testing.expectError(
        error.SpellingMismatch,
        verify(arena, std.testing.io, &empty_argument, test_interface, true, custom_code.default_root),
    );

    const return_procs = try arena.dupe(Proc, planned.interface_functions);
    if (return_procs[0].return_value) |*value| value.zig = "";
    var empty_return = planned;
    empty_return.interface_functions = return_procs;
    try std.testing.expectError(
        error.SpellingMismatch,
        verify(arena, std.testing.io, &empty_return, test_interface, true, custom_code.default_root),
    );
}

test "verify rejects drifted overlays" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const planned = try build(arena, std.testing.io, test_interface, testOptions(true));
    try verify(arena, std.testing.io, &planned, test_interface, true, custom_code.default_root);

    var wrong_copyright = planned;
    wrong_copyright.copyright = &.{};
    try std.testing.expectError(
        error.OverlayMismatch,
        verify(arena, std.testing.io, &wrong_copyright, test_interface, true, custom_code.default_root),
    );

    var wrong_custom = planned;
    wrong_custom.custom = .{ .imports = "const unlikely = 1;\n" };
    try std.testing.expectError(
        error.OverlayMismatch,
        verify(arena, std.testing.io, &wrong_custom, test_interface, true, custom_code.default_root),
    );
}

fn expectTypeNames(entries: []const Type, expected: []const []const u8) !void {
    try std.testing.expectEqual(expected.len, entries.len);
    for (entries, expected) |entry, name| try std.testing.expectEqualStrings(name, typeName(entry));
}

fn typeName(entry: Type) []const u8 {
    return switch (entry) {
        inline else => |planned| planned.header.name,
    };
}

fn typeDecl(name: []const u8, data: InterfaceJson.TypeDecl.Data) InterfaceJson.TypeDecl {
    return .{ .name = name, .data = data };
}

fn deprecatedType(name: []const u8, data: InterfaceJson.TypeDecl.Data) InterfaceJson.TypeDecl {
    return .{ .name = name, .data = data, .deprecated = .{ .since = "4.0" } };
}

const test_types = [_]InterfaceJson.TypeDecl{
    typeDecl("GDExtensionAlphaEnum", .{ .@"enum" = .{ .values = &.{} } }),
    deprecatedType("GDExtensionDeprecatedStruct", .{ .@"struct" = .{ .members = &.{} } }),
    typeDecl("GDExtensionBetaHandle", .{ .handle = .{} }),
    typeDecl("GDExtensionGammaAlias", .{ .alias = .{ .type = "uint8_t" } }),
    typeDecl("GDExtensionDeltaFunction", .{ .function = .{
        .arguments = &.{
            .{ .name = "p_struct", .type = "GDExtensionEpsilonStruct*" },
            .{ .type = "const char*" },
            .{ .name = "p_size", .type = "size_t" },
        },
        .return_value = .{ .type = "GDExtensionEpsilonStruct*" },
    } }),
    typeDecl("GDExtensionEpsilonStruct", .{ .@"struct" = .{ .members = &.{
        .{ .name = "count", .type = "int32_t", .description = &.{"Number of entries."} },
        .{ .name = "owner", .type = "GDExtensionBetaHandle*" },
        .{ .name = "flags", .type = "uint8_t*" },
    } } }),
    deprecatedType("GDExtensionDeprecatedEnum", .{ .@"enum" = .{ .values = &.{} } }),
};

const test_functions = [_]InterfaceJson.InterfaceFunction{
    .{
        .name = "alpha_proc",
        .return_value = .{ .type = "GDExtensionBool", .description = &.{"Whether the call succeeded."} },
        .arguments = &.{
            .{ .name = "p_bytes", .type = "size_t", .description = &.{"The amount of memory."} },
            .{ .name = "p_struct", .type = "GDExtensionEpsilonStruct*" },
        },
        .description = &.{"Allocates memory."},
        .since = "4.0",
    },
    .{
        .name = "deprecated_proc",
        .arguments = &.{},
        .description = &.{},
        .since = "4.0",
        .deprecated = .{ .since = "4.2" },
    },
    .{
        .name = "beta_proc",
        .arguments = &.{},
        .description = &.{},
        .since = "4.0",
    },
};

const test_interface: InterfaceJson = .{
    ._copyright = &.{ "Copyright (c) test.", "Generated from the interface JSON." },
    .@"$schema" = "gdextension_interface.schema.json",
    .format_version = 1,
    .types = &test_types,
    .interface = &test_functions,
};

fn testOptions(strip_deprecation: bool) Options {
    return .{
        .api = .{
            .extension_api_json = "extension_api.json",
            .strip_deprecation = strip_deprecation,
        },
        .interface_json = "interface.json",
        .output_dir = "out",
    };
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const diagnostics = @import("../diagnostics.zig");
const InterfaceJson = @import("../input/InterfaceJson.zig");
const model = @import("../model.zig");
const interface_types = model.interface_types;
const common_verify = model.verify.common;
const plan_verify = model.verify.plan;
const overlay_mod = @import("../overlay.zig");
const overlay = overlay_mod.custom;
const Options = @import("Options.zig");
const common = @import("common.zig");
const custom_code = @import("custom.zig");
const type_spelling = @import("type_spelling.zig");
