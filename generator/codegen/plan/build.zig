pub fn build(
    arena: Allocator,
    io: Io,
    api: Api,
    options: Options,
    templates: *const template_mod.Set,
) !Plan {
    const config = options.api.builtin_build_conf;
    const real_name = config.realTypeName();

    var pool: TypePool = .init(arena);
    benchmark.mark("lowering");
    var resolver = api.resolver;
    const shared = try lowering.lower(arena, api.schema, config, api.catalog, &resolver, &pool.semantic);

    benchmark.mark("structural verify");
    try lowered_verify.verify(&shared, &pool.semantic);
    benchmark.mark("plan projection");
    const builtins = try projectBuiltins(arena, io, &pool, &resolver, shared.builtins, options, templates);
    const singletons = try plan_build.projectSingletons(arena, shared.singletons);
    const utility_functions = try plan_build.projectUtilityFunctions(arena, &pool, &resolver, shared.utility_functions, null);
    const classes = try buildClasses(arena, io, &pool, &resolver, real_name, shared.classes, options, templates);
    const native_structures = try projectNativeStructures(arena, shared.native_structures);
    const globals = try projectGlobals(arena, shared.globals);
    const declarations = try declaration.buildList(arena, Declaration, .{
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
) ![]const Builtin {
    const builtins = try arena.alloc(Builtin, shared.len);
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
) !TypeUse {
    const projected = try project.projectBuiltinTypeUse(pool, resolver, scope, shared);
    return plan_build.typeUseFromProjected(projected, projected.scalar);
}

fn projectBuiltin(
    arena: Allocator,
    io: Io,
    pool: *TypePool,
    resolver: *TypeResolver,
    shared: lowered.Builtin,
    options: Options,
    templates: *const template_mod.Set,
) !Builtin {
    const top_level = isHandwritten(shared.name);
    const layout: ?[]const Member = if (shared.is_opaque)
        null
    else
        try projectBuiltinMembers(arena, pool, resolver, shared.members);

    var imports = Imports{};
    if (!top_level) {
        if (layout) |members| {
            for (members) |member| {
                if (member.type_id) |type_id| accountResolvedImports(&imports, pool.resolved(type_id));
            }
        }
    }

    const methods = try arena.alloc(Method, shared.methods.len);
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

    const constructors = try arena.alloc(Constructor, shared.constructors.len);
    for (shared.constructors, 0..) |decl, index| {
        const arguments = try projectArguments(arena, pool, resolver, decl.arguments);
        for (arguments) |argument| accountImports(&imports, pool, argument.type_use);
        constructors[index] = .{
            .index = decl.index,
            .description = decl.description,
            .arguments = arguments,
        };
    }

    const operators = try arena.alloc(Operator, shared.operators.len);
    for (shared.operators, 0..) |decl, index| {
        const returns = try projectBuiltinUse(pool, resolver, .utility_file, decl.returns);
        accountImports(&imports, pool, returns);
        const right: ?TypeUse = if (decl.right) |right_use|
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

    const enums = try arena.alloc(ClassEnum, shared.enums.len);
    for (shared.enums, 0..) |shared_enum, enum_index| {
        enums[enum_index] = .{
            .name = shared_enum.name,
            .zig_name = shared_enum.zig_name,
            .is_bitfield = shared_enum.is_bitfield,
            .values = shared_enum.values,
        };
    }

    var planned_builtin: Builtin = .{
        .name = shared.name,
        .file_name = try names.snake(arena, shared.name),
        .declared = shared.declared,
        .docs = shared.docs,
        .has_destructor = shared.has_destructor,
        .size = shared.size,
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
) ![]const Member {
    return plan_build.projectBuiltinMembers(arena, pool, resolver, .utility_file, shared);
}

fn projectArguments(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    shared: []const lowered.BuiltinArgument,
) ![]const Argument {
    const arguments = try arena.alloc(Argument, shared.len);
    for (shared, 0..) |argument, index| {
        const type_use = try projectBuiltinUse(pool, resolver, .utility_file, argument.type_use);
        arguments[index] = .{
            .name = argument.name,
            .type = argument.type,
            .type_use = type_use,
            .default = if (argument.default_value) |value|
                try planDefault(arena, pool, type_use, argument.type, value)
            else
                null,
        };
    }
    return arguments;
}

fn projectGlobals(arena: Allocator, shared: lowered.Globals) !Globals {
    const constants = try arena.alloc(GlobalConstant, shared.constants.len);
    for (shared.constants, 0..) |constant, index| {
        constants[index] = .{
            .name = constant.name,
            .value = constant.value,
            .description = constant.description,
        };
    }
    const enums = try arena.alloc(GlobalEnum, shared.enums.len);
    for (shared.enums, 0..) |global_enum, index| {
        enums[index] = .{
            .name = global_enum.name,
            .is_bitfield = global_enum.is_bitfield,
            .values = global_enum.values,
        };
    }
    return .{ .constants = constants, .enums = enums };
}

fn projectNativeStructures(arena: Allocator, shared: []const lowered.NativeStructure) ![]const NativeStructure {
    const structures = try arena.alloc(NativeStructure, shared.len);
    for (shared, 0..) |structure, index| {
        const members = try arena.alloc(NativeMember, structure.members.len);
        for (structure.members, 0..) |member, member_index| {
            members[member_index] = .{
                .name = member.name,
                .type = member.type,
                .semantic_id = member.semantic_id,
                .array_len = member.array_len,
            };
        }
        structures[index] = .{
            .name = structure.name,
            .members = members,
        };
    }
    return structures;
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const benchmark = @import("../../benchmark.zig");
const model = @import("../../model/Api.zig");
const Api = model.Api;
const declaration = @import("../../model/decl.zig");
const lowered = @import("../../model/lowered.zig");
const lowering = @import("../../model/lowering.zig");
const plan_build = @import("../../model/plan_build.zig");
const lowered_verify = @import("../../model/verify/lowered.zig");
const names = @import("../../model/names.zig");
const type_pool = @import("../../model/types/pool.zig");
const TypePool = type_pool.TypePool;
const project = @import("../../model/types/project.zig");
const class_path = @import("../../model/class_path.zig");
const type_resolver = @import("../../model/types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const Options = @import("../Options.zig");
const custom_code = @import("../custom.zig");
const template_mod = @import("../templates.zig");

const plan_mod = @import("../plan.zig");
const Plan = plan_mod.Plan;
const Declaration = plan_mod.Declaration;
const Builtin = plan_mod.Builtin;
const ClassEnum = plan_mod.ClassEnum;
const Globals = plan_mod.Globals;
const GlobalConstant = plan_mod.GlobalConstant;
const GlobalEnum = plan_mod.GlobalEnum;
const NativeStructure = plan_mod.NativeStructure;
const NativeMember = plan_mod.NativeMember;
const Imports = plan_mod.Imports;
const Member = plan_mod.Member;
const Argument = plan_mod.Argument;
const Method = plan_mod.Method;
const Constructor = plan_mod.Constructor;
const Operator = plan_mod.Operator;
const TypeUse = plan_mod.TypeUse;

const shared_build = @import("imports.zig");
const accountBuiltinFlags = shared_build.accountBuiltinFlags;
const accountImports = shared_build.accountImports;
const accountResolvedImports = shared_build.accountResolvedImports;
const isHandwritten = shared_build.isHandwritten;

const build_class = @import("build/class.zig");
const buildClasses = build_class.buildClasses;

const plan_defaults = @import("build/defaults.zig");
const planDefault = plan_defaults.planDefault;
