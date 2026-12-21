pub const class = @import("build/class.zig");
pub const defaults = @import("build/defaults.zig");
pub const members = @import("build/members.zig");

pub fn build(
    arena: Allocator,
    io: Io,
    api: Api,
    options: Options,
    templates: *const template_mod.Set,
) !plan.Plan {
    const config = options.api.build_configuration;
    const real_name = config.realTypeName();

    var pool: TypePool = .init(arena);
    benchmark.mark("lowering");
    var resolver = api.resolver;
    const shared = try lowering.lower(arena, api.schema, config, api.catalog, &resolver, &pool.semantic);

    benchmark.mark("structural verify");
    try lowered_verify.verify(&shared, &pool.semantic);
    benchmark.mark("plan projection");
    const builtins = try projectBuiltins(arena, io, &pool, &resolver, shared.builtins, options, templates);
    const singletons = try model_plan_build.projectSingletons(arena, shared.singletons);
    const utility_functions = try model_plan_build.projectUtilityFunctions(arena, &pool, &resolver, shared.utility_functions, null);
    const classes = try class.buildClasses(arena, io, &pool, &resolver, real_name, shared.classes, options, templates);
    const native_structures = try projectNativeStructures(arena, real_name, shared.native_structures);
    const globals = shared.globals;
    const declarations = try declaration.buildList(arena, plan.Declaration, plan.Sources, .{
        .builtin = builtins,
        .class = classes,
        .global_constant = globals.constants,
        .global_enum = globals.enums,
        .native_structure = native_structures,
        .singleton = singletons,
        .utility_function = utility_functions,
    });
    return .{
        .types = pool,
        .declarations = declarations,
        .builtins = builtins,
        .classes = classes,
        .globals = globals,
        .native_structures = native_structures,
        .singletons = singletons,
        .utility_functions = utility_functions,
    };
}

fn projectBuiltins(
    arena: Allocator,
    io: Io,
    pool: *TypePool,
    resolver: *TypeResolver,
    shared: []const lowered.Builtin,
    options: Options,
    templates: *const template_mod.Set,
) ![]const plan.Builtin {
    const builtins = try arena.alloc(plan.Builtin, shared.len);
    for (shared, 0..) |builtin, index| {
        builtins[index] = try projectBuiltin(arena, io, pool, resolver, builtin, options, templates);
    }
    return builtins;
}

fn projectBuiltinUse(
    pool: *TypePool,
    resolver: *TypeResolver,
    scope: type_resolver.Scope,
    shared: lowered.BuiltinTypeUse,
) !plan.TypeUse {
    const projected = try project.projectBuiltinTypeUse(pool, resolver, scope, shared);
    return model_plan_build.typeUseFromProjected(projected, projected.scalar);
}

// Builtins whose struct is defined by the handwritten tree rather than emitted here.
const handwritten_builtins = [_][]const u8{
    "AABB",
    "Basis",
    "Color",
    "Plane",
    "Projection",
    "Quaternion",
    "Rect2",
    "Rect2i",
    "RID",
    "Transform2D",
    "Transform3D",
    "Vector2",
    "Vector2i",
    "Vector3",
    "Vector3i",
    "Vector4",
    "Vector4i",
};

fn isHandwritten(name: []const u8) bool {
    for (handwritten_builtins) |candidate| {
        if (std.mem.eql(u8, candidate, name)) return true;
    }
    return false;
}

fn projectBuiltin(
    arena: Allocator,
    io: Io,
    pool: *TypePool,
    resolver: *TypeResolver,
    shared: lowered.Builtin,
    options: Options,
    templates: *const template_mod.Set,
) !plan.Builtin {
    const top_level = isHandwritten(shared.name);
    const layout: ?[]const plan.Member = if (shared.is_opaque)
        null
    else
        try projectBuiltinMembers(arena, pool, resolver, shared.members);

    var imports = plan.Imports{};
    if (!top_level) {
        if (layout) |layout_members| {
            for (layout_members) |member| {
                if (member.type_id) |type_id| accountResolvedImports(&imports, pool.resolved(type_id));
            }
        }
    }

    const methods = try arena.alloc(plan.Method, shared.methods.len);
    for (shared.methods, 0..) |decl, index| {
        methods[index] = .{
            .name = decl.name,
            .description = decl.description,
            .is_vararg = decl.is_vararg,
            .is_const = decl.is_const,
            .is_static = decl.is_static,
            .hash = decl.hash,
            .hash_compatibility = decl.hash_compatibility,
            .arguments = try projectArguments(arena, pool, resolver, decl.arguments),
            .returns = try projectBuiltinUse(pool, resolver, .utility_file, decl.returns),
            .has_options = !decl.is_vararg and lowered.argumentsHaveDefault(decl.arguments),
        };
        accountImports(&imports, pool, methods[index].returns);
        for (methods[index].arguments) |argument| accountImports(&imports, pool, argument.type_use);
    }

    const constructors = try arena.alloc(plan.Constructor, shared.constructors.len);
    for (shared.constructors, 0..) |decl, index| {
        const arguments = try projectArguments(arena, pool, resolver, decl.arguments);
        for (arguments) |argument| accountImports(&imports, pool, argument.type_use);
        constructors[index] = .{
            .index = decl.index,
            .description = decl.description,
            .arguments = arguments,
        };
    }

    const operators = try arena.alloc(plan.Operator, shared.operators.len);
    for (shared.operators, 0..) |decl, index| {
        const returns = try projectBuiltinUse(pool, resolver, .utility_file, decl.returns);
        accountImports(&imports, pool, returns);
        const right: ?plan.TypeUse = if (decl.right) |right_use|
            try projectBuiltinUse(pool, resolver, .utility_file, right_use)
        else
            null;
        if (right) |type_use| accountImports(&imports, pool, type_use);
        operators[index] = .{
            .name = decl.name,
            .description = decl.description,
            .right_type = decl.right_type,
            .returns = returns,
            .right = right,
        };
    }

    const enums = try arena.alloc(plan.ClassEnum, shared.enums.len);
    for (shared.enums, 0..) |shared_enum, enum_index| {
        enums[enum_index] = .{
            .name = shared_enum.name,
            .zig_name = shared_enum.zig_name,
            .is_bitfield = shared_enum.is_bitfield,
            .values = shared_enum.values,
        };
    }

    var planned_builtin: plan.Builtin = .{
        .name = shared.name,
        .file_name = try names.snake(arena, shared.name),
        .declared = shared.declared,
        .docs = shared.docs,
        .has_destructor = shared.has_destructor,
        .size = shared.size,
        .alignment = shared.alignment,
        .layout = layout,
        .top_level = top_level,
        .self_type = if (top_level)
            try std.fmt.allocPrint(arena, "builtins.{s}", .{shared.name})
        else
            shared.name,
        .methods = methods,
        .constructors = constructors,
        .operators = operators,
        .enums = enums,
        .imports = imports,
    };
    const custom_relative = try class_path.customBuiltinPath(arena, planned_builtin.file_name);
    const sections = (try custom_code.read(arena, io, options.custom_root, custom_relative, options.custom_cache)) orelse custom_code.Sections{};
    const active_templates = try templates.*.filtered(arena, .builtin, planned_builtin.name, &.{});
    try accountBuiltinFlags(arena, &planned_builtin.imports, &planned_builtin, sections, &active_templates);
    return planned_builtin;
}

pub fn projectBuiltinMembers(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    shared: []const lowered.BuiltinMember,
) ![]const plan.Member {
    return model_plan_build.projectBuiltinMembers(arena, pool, resolver, .utility_file, shared);
}

fn projectArguments(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    shared: []const lowered.BuiltinArgument,
) ![]const plan.Argument {
    const arguments = try arena.alloc(plan.Argument, shared.len);
    for (shared, 0..) |argument, index| {
        const type_use = try projectBuiltinUse(pool, resolver, .utility_file, argument.type_use);
        arguments[index] = .{
            .name = argument.name,
            .type = argument.type,
            .type_use = type_use,
            .default = if (argument.default_value) |value|
                try defaults.planDefault(arena, pool, type_use, argument.type, value)
            else
                null,
        };
    }
    return arguments;
}

fn projectNativeStructures(
    arena: Allocator,
    real_name: []const u8,
    shared: []const lowered.NativeStructure,
) ![]const plan.NativeStructure {
    const structures = try arena.alloc(plan.NativeStructure, shared.len);
    for (shared, 0..) |structure, index| {
        const native_members = try arena.alloc(plan.NativeMember, structure.members.len);
        for (structure.members, 0..) |member, member_index| {
            native_members[member_index] = .{
                .name = member.name,
                .zig = try model_plan_build.nativeMemberZig(arena, real_name, member.type),
                .type = member.type,
                .semantic_id = member.semantic_id,
                .array_len = member.array_len,
            };
        }
        structures[index] = .{
            .name = structure.name,
            .members = native_members,
        };
    }
    return structures;
}

test "hand-written builtin table matches generator-codegen.md" {
    const source = try Io.Dir.cwd().readFileAlloc(
        std.testing.io,
        "generator/docs/more/generator-codegen.md",
        std.testing.allocator,
        .unlimited,
    );
    defer std.testing.allocator.free(source);

    const marker = "These builtins are hand-written under `src/godot/builtins/`:";
    const section_index = std.mem.indexOf(u8, source, marker) orelse
        return error.DocSectionMissing;
    const block_start_rel = std.mem.indexOf(u8, source[section_index..], "```text\n") orelse
        return error.DocBlockMissing;
    const block_start = section_index + block_start_rel + "```text\n".len;
    const block_end_rel = std.mem.indexOf(u8, source[block_start..], "\n```") orelse
        return error.DocBlockMissing;

    var tokens = std.mem.tokenizeAny(
        u8,
        source[block_start .. block_start + block_end_rel],
        " \t\r\n",
    );
    var index: usize = 0;
    while (tokens.next()) |name| {
        if (index >= handwritten_builtins.len) return error.DocBuiltinListTooLong;
        try std.testing.expectEqualStrings(handwritten_builtins[index], name);
        index += 1;
    }
    try std.testing.expectEqual(handwritten_builtins.len, index);
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const benchmark = @import("../../benchmark.zig");
const model = @import("../../model.zig");
const Api = model.Api;
const declaration = model.decl;
const lowered = model.lowered;
const lowering = model.lowering;
const model_plan_build = model.plan_build;
const lowered_verify = model.verify.lowered;
const names = model.names;
const type_pool = model.types.pool;
const TypePool = type_pool.TypePool;
const project = model.types.project;
const class_path = model.class_path;
const type_resolver = model.types.resolver;
const TypeResolver = type_resolver.TypeResolver;
const plan = model.plan;
const Options = @import("../Options.zig");
const custom_code = @import("../custom.zig");
const template_mod = @import("../templates.zig");

const shared_build = @import("imports.zig");
const accountBuiltinFlags = shared_build.accountBuiltinFlags;
const accountImports = shared_build.accountImports;
const accountResolvedImports = shared_build.accountResolvedImports;
