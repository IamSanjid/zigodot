pub fn build(arena: Allocator, io: Io, api: Api, options: Options, templates: *const template_mod.Set) !Plan {
    const config = options.api.builtin_build_conf;
    const real_name = config.realTypeName();

    var types: TypePool = .init(arena);
    benchmark.mark("lowering");
    var resolver = api.resolver;
    const shared = try lowered.lower(arena, api.schema, config, api.catalog, &resolver, &types.semantic);

    benchmark.mark("structural verify");
    try lowered_verify.verify(&shared, &types.semantic);
    benchmark.mark("plan projection");
    const planned = try projectBuiltins(arena, &types, &resolver, real_name, shared.builtins);
    const native_structures = try projectNativeStructures(arena, real_name, shared.native_structures);
    const singletons = try projectSingletons(arena, shared.singletons);
    const utility_functions = try projectUtilityFunctions(arena, &types, &resolver, shared.utility_functions);
    const classes = try buildClasses(arena, io, &types, &api, &resolver, real_name, shared.classes, options, templates);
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
        .types = types,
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
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
    real_name: []const u8,
    shared: []const lowered.Builtin,
) ![]const Builtin {
    const builtins = try arena.alloc(Builtin, shared.len);
    for (shared, 0..) |builtin, index| {
        builtins[index] = try projectBuiltin(arena, types, resolver, real_name, builtin);
    }
    return builtins;
}

fn projectBuiltin(
    arena: Allocator,
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
    real_name: []const u8,
    shared: lowered.Builtin,
) !Builtin {
    const layout: ?[]const Member = if (shared.is_opaque)
        null
    else
        try projectBuiltinMembers(arena, types, resolver, shared.members);

    var imports = Imports{};

    const methods = try arena.alloc(Method, shared.methods.len);
    for (shared.methods, 0..) |decl, index| {
        methods[index] = try buildMethod(arena, types, resolver, real_name, shared.name, decl);
        accountImports(&imports, types, methods[index].returns);
        for (methods[index].arguments) |argument| accountImports(&imports, types, argument.type_use);
    }

    const constructors = try arena.alloc(Constructor, shared.constructors.len);
    for (shared.constructors, 0..) |decl, index| {
        const arguments = try buildArguments(arena, types, resolver, real_name, decl.arguments);
        for (arguments) |argument| accountImports(&imports, types, argument.type_use);
        constructors[index] = .{
            .index = decl.index,
            .description = decl.description,
            .arguments = arguments,
        };
    }

    const operators = try arena.alloc(Operator, shared.operators.len);
    for (shared.operators, 0..) |decl, index| {
        const returns = try projectResultTypeUse(types, resolver, real_name, decl.returns);
        accountImports(&imports, types, returns);
        const right: ?TypeUse = if (decl.right) |right_use|
            try projectSignatureTypeUse(types, resolver, real_name, right_use, null)
        else
            null;
        if (right) |type_use| accountImports(&imports, types, type_use);
        operators[index] = .{
            .name = decl.name,
            .description = decl.description,
            .right_type = decl.right_type,
            .returns = returns,
            .right = right,
        };
    }

    imports.lazy = builtinUsesLazy(shared.has_destructor, constructors.len, operators.len, methods);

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
        .enums = shared.enums,
        .imports = imports,
    };
}

pub fn projectBuiltinMembers(
    arena: Allocator,
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
    shared: []const lowered.BuiltinMember,
) ![]const Member {
    const members = try arena.alloc(Member, shared.len);
    for (shared, 0..) |member, index| {
        members[index] = .{
            .name = member.name,
            .offset = member.offset,
            .member_type = member.type,
            .type_id = try lowered.internBuiltinMemberType(types, resolver, .builtin_file, member),
            .semantic_id = member.semantic_id,
            .doc = member.doc,
        };
    }
    return members;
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
            try writer.writeAll("*classes.");
            try writeNativeClassRef(writer, class);
        },
        .builtin => |name| try writer.print("builtins.{s}", .{name}),
        .native_structure => |name| try names.writeRawIdent(writer, name),
        .class_enum => |enum_ref| {
            try writer.writeAll("classes.");
            try writeNativeClassRef(writer, enum_ref.class);
            try writer.writeAll(".");
            try names.writeRawIdent(writer, enum_ref.name);
        },
        .primitive => |zig| try writer.writeAll(zig),
        .real_t => try writer.writeAll(real_name),
        .object_id => try writer.writeAll("ObjectID"),
    }
    return allocating.writer.buffered();
}

fn writeNativeClassRef(writer: *Io.Writer, class: *const model.Class) !void {
    if (class.api_type) |api_type| {
        try names.writeFile(writer, api_type);
        try writer.writeAll(".");
    }
    try names.writeRawIdent(writer, class.name);
}

fn projectSingletons(arena: Allocator, shared: []const lowered.Singleton) ![]const Singleton {
    const singletons = try arena.alloc(Singleton, shared.len);
    for (shared, 0..) |singleton, index| {
        singletons[index] = .{
            .name = singleton.name,
            .class_path = try singletonClassPath(arena, singleton.class),
        };
    }
    return singletons;
}

fn singletonClassPath(arena: Allocator, class: *const model.Class) ![]const u8 {
    var allocating: Io.Writer.Allocating = .init(arena);
    try class_path.writeQualifiedName(&allocating.writer, class);
    return allocating.writer.buffered();
}

fn projectUtilityFunctions(
    arena: Allocator,
    types: *TypePool,
    resolver: *type_resolver.TypeResolver,
    shared: []const lowered.UtilityFunction,
) ![]const UtilityFunction {
    const functions = try arena.alloc(UtilityFunction, shared.len);
    for (shared, 0..) |function, index| {
        const arguments = try arena.alloc(UtilityArgument, function.arguments.len);
        for (function.arguments, 0..) |argument, argument_index| {
            arguments[argument_index] = .{
                .name = argument.name,
                .type_use = try projectUtilityTypeUse(types, resolver, argument.type_use),
            };
        }
        var returns = try projectUtilityTypeUse(types, resolver, function.returns);
        returns.result_init = classifyResultInit(types.resolved(returns.type_id));
        functions[index] = .{
            .name = function.name,
            .description = function.description,
            .category = function.category,
            .category_file = try names.snake(arena, function.category),
            .is_vararg = function.is_vararg,
            .hash = function.hash,
            .hash_compatibility = function.hash_compatibility,
            .arguments = arguments,
            .returns = returns,
        };
    }
    return functions;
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

const diag = @import("../../diagnostics.zig");
const benchmark = @import("../../benchmark.zig");
const model = @import("../../model/Api.zig");
const Api = model.Api;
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
const TypeId = type_pool.TypeId;
const TypePool = type_pool.TypePool;
const type_ref = @import("../../model/types/ref.zig");
const class_path = @import("../../model/class_path.zig");
const type_resolver = @import("../../model/types/resolver.zig");
const Options = @import("../Options.zig");
const default_emit = @import("../default_emit.zig");
const variant_support = @import("../variant_support.zig");

const shared_build = @import("imports.zig");
const builtinUsesLazy = shared_build.builtinUsesLazy;
const ClassImportBuilder = shared_build.ClassImportBuilder;
const accountClassImports = shared_build.accountClassImports;
const accountImports = shared_build.accountImports;
const classifyResultInit = plan_mod.classifyResultInit;
const containsName = shared_build.containsName;

const plan_mod = @import("../plan.zig");
const Plan = plan_mod.Plan;
const Declaration = plan_mod.Declaration;
const Globals = plan_mod.Globals;
const GlobalConstant = plan_mod.GlobalConstant;
const GlobalEnum = plan_mod.GlobalEnum;
const NativeStructure = plan_mod.NativeStructure;
const NativeMember = plan_mod.NativeMember;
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
const VarargReturn = plan_mod.VarargReturn;
const ResultInit = plan_mod.ResultInit;
const Class = plan_mod.Class;
const ClassMethodExposure = plan_mod.ClassMethodExposure;
const exposedMethod = plan_mod.exposedMethod;
const ClassImports = plan_mod.ClassImports;
const ClassImport = plan_mod.ClassImport;
const ClassConstant = plan_mod.ClassConstant;
const ClassProperty = plan_mod.ClassProperty;
const ClassConstantExposure = plan_mod.ClassConstantExposure;
const ClassPropertyExposure = plan_mod.ClassPropertyExposure;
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

const template_mod = @import("../templates.zig");

const plan_class = @import("build/class.zig");
const buildClasses = plan_class.buildClasses;
const plan_members = @import("build/members.zig");
const buildMethod = plan_members.buildMethod;
const buildArguments = plan_members.buildArguments;
const plan_defaults = @import("build/defaults.zig");
const projectSignatureTypeUse = plan_defaults.projectSignatureTypeUse;
const projectResultTypeUse = plan_defaults.projectResultTypeUse;
const projectUtilityTypeUse = plan_defaults.projectUtilityTypeUse;
