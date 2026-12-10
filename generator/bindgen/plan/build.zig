pub fn build(arena: Allocator, io: Io, api: Api, options: Options, templates: *const template_mod.Set) !Plan {
    const config = options.api.builtin_build_conf;
    const real_name = config.realTypeName();

    var pool: TypePool = .init(arena);
    benchmark.mark("lowering");
    var resolver = api.resolver;
    const shared = try lowering.lower(arena, api.schema, config, api.catalog, &resolver, &pool.semantic);

    benchmark.mark("structural verify");
    try lowered_verify.verify(&shared, &pool.semantic);
    benchmark.mark("plan projection");
    const planned = try projectBuiltins(arena, &pool, &resolver, real_name, shared.builtins);
    const native_structures = try projectNativeStructures(arena, real_name, shared.native_structures);
    const singletons = try plan_build.projectSingletons(arena, shared.singletons);
    const utility_functions = try plan_build.projectUtilityFunctions(arena, &pool, &resolver, shared.utility_functions, classifyResultInit);
    const classes = try buildClasses(arena, io, &pool, &api, &resolver, real_name, shared.classes, options, templates);
    const globals = try projectGlobals(arena, shared.globals);
    const declarations = try declaration.buildList(arena, Declaration, .{
        .builtin = planned,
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
        .builtins = planned,
        .classes = classes,
        .globals = globals,
        .native_structures = native_structures,
        .singletons = singletons,
        .utility_functions = utility_functions,
    };
}

fn projectBuiltins(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    shared: []const lowered.Builtin,
) ![]const Builtin {
    const builtins = try arena.alloc(Builtin, shared.len);
    for (shared, 0..) |builtin, index| {
        builtins[index] = try projectBuiltin(arena, pool, resolver, real_name, builtin);
    }
    return builtins;
}

fn projectBuiltin(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    real_name: []const u8,
    shared: lowered.Builtin,
) !Builtin {
    const layout: ?[]const Member = if (shared.is_opaque)
        null
    else
        try projectBuiltinMembers(arena, pool, resolver, shared.members);

    var imports = Imports{};

    const methods = try arena.alloc(Method, shared.methods.len);
    for (shared.methods, 0..) |decl, index| {
        methods[index] = try buildMethod(arena, pool, resolver, real_name, shared.name, decl);
        accountImports(&imports, pool, methods[index].returns);
        for (methods[index].arguments) |argument| accountImports(&imports, pool, argument.type_use);
    }

    const constructors = try arena.alloc(Constructor, shared.constructors.len);
    for (shared.constructors, 0..) |decl, index| {
        const arguments = try buildArguments(arena, pool, resolver, real_name, decl.arguments);
        for (arguments) |argument| accountImports(&imports, pool, argument.type_use);
        constructors[index] = .{
            .index = decl.index,
            .description = decl.description,
            .arguments = arguments,
        };
    }

    const operators = try arena.alloc(Operator, shared.operators.len);
    for (shared.operators, 0..) |decl, index| {
        const returns = try projectResultTypeUse(pool, resolver, real_name, decl.returns);
        accountImports(&imports, pool, returns);
        const right: ?TypeUse = if (decl.right) |right_use|
            try projectSignatureTypeUse(pool, resolver, real_name, right_use, null)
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

    imports.lazy = builtinUsesLazy(shared.has_destructor, constructors.len, operators.len, methods);

    const enums = try arena.alloc(ClassEnum, shared.enums.len);
    for (shared.enums, 0..) |shared_enum, enum_index| {
        enums[enum_index] = .{
            .name = shared_enum.name,
            .zig_name = shared_enum.zig_name,
            .is_bitfield = shared_enum.is_bitfield,
            .values = shared_enum.values,
        };
    }

    return .{
        .name = shared.name,
        .file_name = try names.snake(arena, shared.name),
        .declared = shared.declared,
        .docs = shared.docs,
        .has_destructor = shared.has_destructor,
        .size = shared.size,
        .alignment = shared.alignment,
        .layout = layout,
        .methods = methods,
        .constructors = constructors,
        .operators = operators,
        .enums = enums,
        .imports = imports,
    };
}

pub fn projectBuiltinMembers(
    arena: Allocator,
    pool: *TypePool,
    resolver: *TypeResolver,
    shared: []const lowered.BuiltinMember,
) ![]const Member {
    return plan_build.projectBuiltinMembers(arena, pool, resolver, .builtin_file, shared);
}

fn projectNativeStructures(
    arena: Allocator,
    real_name: []const u8,
    shared: []const lowered.NativeStructure,
) ![]const NativeStructure {
    const structures = try arena.alloc(NativeStructure, shared.len);
    for (shared, 0..) |structure, index| {
        structures[index] = .{
            .name = structure.name,
            .members = try projectNativeMembers(arena, real_name, structure.members),
        };
    }
    return structures;
}

fn projectNativeMembers(
    arena: Allocator,
    real_name: []const u8,
    shared: []const lowered.NativeMember,
) ![]const NativeMember {
    const members = try arena.alloc(NativeMember, shared.len);
    for (shared, 0..) |member, index| {
        members[index] = .{
            .name = member.name,
            .zig = try nativeMemberZig(arena, real_name, member.type),
            .semantic_id = member.semantic_id,
            .array_len = member.array_len,
        };
    }
    return members;
}

fn nativeMemberZig(
    arena: Allocator,
    real_name: []const u8,
    member_type: lowered.NativeMemberType,
) ![]const u8 {
    var allocating: Io.Writer.Allocating = .init(arena);
    const writer = &allocating.writer;
    switch (member_type) {
        .class => |class| {
            try writer.writeByte('*');
            try class_path.writeBindingName(writer, class);
        },
        .builtin => |name| try writer.print("builtins.{s}", .{name}),
        .native_structure => |name| try names.writeRawIdent(writer, name),
        .class_enum => |enum_ref| {
            try class_path.writeBindingName(writer, enum_ref.class);
            try writer.writeAll(".");
            try names.writeRawIdent(writer, enum_ref.name);
        },
        .primitive => |zig| try writer.writeAll(zig),
        .real_t => try writer.writeAll(real_name),
        .object_id => try writer.writeAll("ObjectID"),
    }
    return allocating.writer.buffered();
}

pub fn projectGlobals(arena: Allocator, shared: lowered.Globals) !Globals {
    const planned_constants = try arena.alloc(GlobalConstant, shared.constants.len);
    for (shared.constants, 0..) |constant, index| {
        planned_constants[index] = .{
            .name = constant.name,
            .value = constant.value,
            .description = constant.description,
        };
    }

    const planned_enums = try arena.alloc(GlobalEnum, shared.enums.len);
    for (shared.enums, 0..) |global_enum, index| {
        planned_enums[index] = .{
            .name = global_enum.name,
            .zig_name = try names.pascal(arena, global_enum.name),
            .is_bitfield = global_enum.is_bitfield,
            .values = global_enum.values,
        };
    }
    return .{ .constants = planned_constants, .enums = planned_enums };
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
const class_path = @import("../../model/class_path.zig");
const type_resolver = @import("../../model/types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const Options = @import("../Options.zig");

const shared_build = @import("imports.zig");
const builtinUsesLazy = shared_build.builtinUsesLazy;
const accountImports = shared_build.accountImports;
const classifyResultInit = plan_mod.classifyResultInit;

const plan_mod = @import("../plan.zig");
const Plan = plan_mod.Plan;
const Declaration = plan_mod.Declaration;
const Globals = plan_mod.Globals;
const GlobalConstant = plan_mod.GlobalConstant;
const GlobalEnum = plan_mod.GlobalEnum;
const ClassEnum = plan_mod.ClassEnum;
const NativeStructure = plan_mod.NativeStructure;
const NativeMember = plan_mod.NativeMember;
const Builtin = plan_mod.Builtin;
const Imports = plan_mod.Imports;
const Member = plan_mod.Member;
const Method = plan_mod.Method;
const Constructor = plan_mod.Constructor;
const Operator = plan_mod.Operator;
const TypeUse = plan_mod.TypeUse;

const template_mod = @import("../templates.zig");

const build_class = @import("build/class.zig");
const buildClasses = build_class.buildClasses;
const plan_members = @import("build/members.zig");
const buildMethod = plan_members.buildMethod;
const buildArguments = plan_members.buildArguments;
const plan_defaults = @import("build/defaults.zig");
const projectSignatureTypeUse = plan_defaults.projectSignatureTypeUse;
const projectResultTypeUse = plan_defaults.projectResultTypeUse;
