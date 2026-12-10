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
    const shared = try lowered.lower(arena, api.schema, config, api.catalog, &resolver, &pool.semantic);

    benchmark.mark("structural verify");
    try lowered_verify.verify(&shared, &pool.semantic);
    benchmark.mark("plan projection");
    const builtins = try projectBuiltins(arena, io, &pool, &resolver, shared.builtins, options, templates);
    const singletons = try projectSingletons(arena, shared.singletons);
    const utility_functions = try projectUtilityFunctions(arena, &pool, &resolver, shared.utility_functions);
    const classes = try buildClasses(arena, io, &pool, &resolver, real_name, shared.classes, options, templates);
    const native_structures = shared.native_structures;
    const globals = shared.globals;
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
    const projected = try lowered.projectBuiltinTypeUse(pool, resolver, scope, shared);
    return .{
        .type_id = projected.type_id,
        .semantic_id = projected.semantic_id,
        .scalar = projected.scalar,
        .is_enum = projected.is_enum,
        .is_bitfield = projected.is_bitfield,
        .bitfield_bits = projected.bitfield_bits,
    };
}

fn projectUtilityFunctions(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    shared: []const lowered.UtilityFunction,
) ![]const UtilityFunction {
    const functions = try arena.alloc(UtilityFunction, shared.len);
    for (shared, 0..) |function, index| {
        const arguments = try arena.alloc(UtilityArgument, function.arguments.len);
        for (function.arguments, 0..) |argument, argument_index| {
            arguments[argument_index] = .{
                .name = argument.name,
                .type_use = try projectUtilityUse(pool, resolver, argument.type_use),
            };
        }
        functions[index] = .{
            .name = function.name,
            .description = function.description,
            .category = function.category,
            .category_file = try names.snake(arena, function.category),
            .is_vararg = function.is_vararg,
            .hash = function.hash,
            .hash_compatibility = function.hash_compatibility,
            .arguments = arguments,
            .returns = try projectUtilityUse(pool, resolver, function.returns),
        };
    }
    return functions;
}

fn projectUtilityUse(
    pool: *TypePool,
    resolver: *TypeResolver,
    shared: lowered.TypeUse,
) !TypeUse {
    const projected = try lowered.projectUtilityTypeUse(pool, resolver, shared);
    return .{
        .type_id = projected.type_id,
        .semantic_id = projected.semantic_id,
        .scalar = projected.scalar,
        .is_enum = projected.is_enum,
        .is_bitfield = projected.is_bitfield,
        .bitfield_bits = projected.bitfield_bits,
    };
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
        .enums = shared.enums,
        .imports = imports,
    };
    const custom_relative = try std.fmt.allocPrint(arena, "builtins/{s}.zig", .{planned_builtin.file_name});
    const sections = (try custom_code.read(arena, io, custom_relative, options.custom_cache)) orelse custom_code.Sections{};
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
    const members = try arena.alloc(Member, shared.len);
    for (shared, 0..) |member, index| {
        members[index] = .{
            .name = member.name,
            .offset = member.offset,
            .member_type = member.type,
            .type_id = try lowered.internBuiltinMemberType(pool, resolver, .utility_file, member),
            .semantic_id = member.semantic_id,
            .doc = member.doc,
        };
    }
    return members;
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

fn projectSingletons(arena: Allocator, shared: []const lowered.Singleton) ![]const Singleton {
    const singletons = try arena.alloc(Singleton, shared.len);
    for (shared, 0..) |singleton, index| {
        var allocating: Io.Writer.Allocating = .init(arena);
        try class_path.writeQualifiedName(&allocating.writer, singleton.class);
        singletons[index] = .{
            .name = singleton.name,
            .class_path = allocating.writer.buffered(),
        };
    }
    return singletons;
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const benchmark = @import("../../benchmark.zig");
const defaults_emit = @import("../../emit/defaults.zig");
const model = @import("../../model/Api.zig");
const Api = model.Api;
const Schema = model.Schema;
const abi = @import("../../model/abi.zig");
const builtin_catalog = @import("../../model/builtin_catalog.zig");
const declaration = @import("../../model/decl.zig");
const defaults = @import("../../model/defaults.zig");
const docs = @import("../../emit/docs.zig");
const lowered = @import("../../model/lowered.zig");
const lowered_verify = @import("../../model/verify/lowered.zig");
const names = @import("../../model/names.zig");
const plan_verify = @import("../../model/verify/plan.zig");
const semantic_types = @import("../../model/types/semantic.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const type_pool = @import("../../model/types/pool.zig");
const TypePool = type_pool.TypePool;
const class_path = @import("../../model/class_path.zig");
const type_resolver = @import("../../model/types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const Options = @import("../Options.zig");
const custom_code = @import("../custom.zig");
const template_mod = @import("../templates.zig");
const type_mapping = @import("../type_mapping.zig");

const plan_mod = @import("../plan.zig");
const Plan = plan_mod.Plan;
const Declaration = plan_mod.Declaration;
const GlobalEnum = plan_mod.GlobalEnum;
const Singleton = plan_mod.Singleton;
const UtilityFunction = plan_mod.UtilityFunction;
const UtilityArgument = plan_mod.UtilityArgument;
const Builtin = plan_mod.Builtin;
const Imports = plan_mod.Imports;
const Member = plan_mod.Member;
const Argument = plan_mod.Argument;
const Default = plan_mod.Default;
const Method = plan_mod.Method;
const Constructor = plan_mod.Constructor;
const Operator = plan_mod.Operator;
const TypeUse = plan_mod.TypeUse;
const Class = plan_mod.Class;
const ClassMethodExposure = plan_mod.ClassMethodExposure;
const exposedMethod = plan_mod.exposedMethod;
const ClassImports = plan_mod.ClassImports;
const ClassImport = plan_mod.ClassImport;
const ClassConstant = plan_mod.ClassConstant;
const ClassEnum = plan_mod.ClassEnum;
const ClassProperty = plan_mod.ClassProperty;
const ClassConstantExposure = plan_mod.ClassConstantExposure;
const exposedConstant = plan_mod.exposedConstant;
const ClassPropertyExposure = plan_mod.ClassPropertyExposure;
const exposedProperty = plan_mod.exposedProperty;
const ClassSignalExposure = plan_mod.ClassSignalExposure;
const exposedSignal = plan_mod.exposedSignal;
const ClassVirtualExposure = plan_mod.ClassVirtualExposure;
const exposedVirtual = plan_mod.exposedVirtual;
const ClassSignal = plan_mod.ClassSignal;
const ClassSignalArgument = plan_mod.ClassSignalArgument;
const ClassVirtual = plan_mod.ClassVirtual;
const ClassMethod = plan_mod.ClassMethod;
const ClassArgument = plan_mod.ClassArgument;
const ClassReturn = plan_mod.ClassReturn;
const ClassOptions = plan_mod.ClassOptions;
const OptionField = plan_mod.OptionField;

const shared_build = @import("imports.zig");
const accountBuiltinFlags = shared_build.accountBuiltinFlags;
const ClassImportBuilder = shared_build.ClassImportBuilder;
const accountClassImports = shared_build.accountClassImports;
const accountImports = shared_build.accountImports;
const accountResolvedImports = shared_build.accountResolvedImports;
const containsName = shared_build.containsName;
const isHandwritten = shared_build.isHandwritten;

const plan_class = @import("build/class.zig");
const buildClasses = plan_class.buildClasses;

const plan_defaults = @import("build/defaults.zig");
const planDefault = plan_defaults.planDefault;
