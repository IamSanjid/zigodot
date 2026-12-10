pub const Plan = struct {
    types: TypePool,

    declarations: []const Declaration,
    builtins: []const Builtin,

    classes: []const Class,

    globals: Globals,

    native_structures: []const NativeStructure,

    singletons: []const Singleton,

    utility_functions: []const UtilityFunction,
};

pub const Declaration = declaration.DeclarationUnion(Builtin, Class, GlobalConstant, GlobalEnum, NativeStructure, Singleton, UtilityFunction);

pub const Globals = struct {
    constants: []const GlobalConstant,
    enums: []const GlobalEnum,
};

pub const GlobalConstant = struct {
    name: []const u8,

    value: i128,

    description: ?[]const u8 = null,
};

pub const GlobalEnum = struct {
    name: []const u8,

    zig_name: []const u8,

    is_bitfield: bool = false,

    values: []const lowered.GlobalEnumValue = &.{},
};

pub const NativeStructure = struct {
    name: []const u8,
    members: []const NativeMember,
};

pub const NativeMember = struct {
    name: []const u8,

    zig: []const u8,

    semantic_id: ?SemanticTypeId = null,

    array_len: ?usize = null,
};

pub const Singleton = model_plan.Singleton;

pub const UtilityFunction = model_plan.UtilityFunction;

pub const UtilityArgument = model_plan.UtilityArgument;

pub const UtilityCategory = model_plan.UtilityCategory;

pub const Builtin = struct {
    name: []const u8,

    file_name: []const u8 = "",

    declared: bool = false,

    docs: lowered.ClassDocs = .{},

    has_destructor: bool = false,

    size: usize,

    alignment: usize,

    layout: ?[]const Member = null,
    methods: []const Method = &.{},
    constructors: []const Constructor = &.{},
    operators: []const Operator = &.{},

    enums: []const ClassEnum = &.{},

    imports: Imports = .{},
};

pub const Imports = model_plan.Imports;

pub const Member = model_plan.Member;

pub const Argument = model_plan.Argument;

pub const argumentsHaveDefault = model_plan.argumentsHaveDefault;

pub const classArgumentsHaveDefault = model_plan.classArgumentsHaveDefault;

pub const Default = model_plan.Default;

pub const Method = struct {
    name: []const u8,

    description: ?[]const u8 = null,

    is_vararg: bool = false,

    is_const: bool = false,

    is_static: bool = false,

    hash: u32 = 0,

    hash_compatibility: []const u32 = &.{},
    arguments: []const Argument,
    returns: TypeUse,

    has_options: bool,

    vararg_return: ?VarargReturn = null,
};

pub const Constructor = model_plan.Constructor;

pub const Operator = model_plan.Operator;

pub const TypeUse = model_plan.TypeUse;

pub const VarargReturn = enum {
    void,
    variant,
    callable,
};

pub const ResultInit = model_plan.ResultInit;

pub fn classifyResultInit(resolved: type_resolver.ResolvedType) ResultInit {
    if (resolved.ref.isVariant()) return .nil;
    const name = resolved.ref.builtinName() orelse return .undefined;
    return if (defaults.resultNeedsInit(name)) .init else .undefined;
}

pub const ClassDocs = lowered.ClassDocs;

pub const Class = struct {
    name: []const u8,

    zig_class_name: []const u8,

    root_prefix: []const u8,

    api_type: ?[]const u8,

    inherits: ?[]const u8,

    inherits_zig: ?[]const u8,

    docs: ClassDocs,

    path: []const u8,

    custom_path: []const u8,

    ancestor_custom_paths: []const []const u8,

    is_singleton: bool,

    is_instantiable: bool,

    is_refcounted: bool,

    ancestors: []const []const u8,

    template_ancestry: []const []const u8,

    api_method_names: []const []const u8,

    reserved_method_names: []const []const u8,

    constants: []const ClassConstant,

    enums: []const ClassEnum,

    properties: []const ClassProperty,

    signals: []const ClassSignal,

    virtuals: []const ClassVirtual,

    methods: []const ClassMethod,

    method_exposures: []const ClassMethodExposure = &.{},

    constant_exposures: []const ClassConstantExposure = &.{},

    property_exposures: []const ClassPropertyExposure = &.{},

    signal_exposures: []const ClassSignalExposure = &.{},

    virtual_exposures: []const ClassVirtualExposure = &.{},

    imports: ClassImports,
};

pub const ClassMethodExposure = struct {
    ancestor_index: usize,

    owner_class_index: usize,

    member_index: usize,

    zig_name: []const u8,

    owner_has_docs: bool,

    origin: MethodOrigin,
};

pub fn exposedMethod(classes: []const Class, exposure: ClassMethodExposure) ClassMethod {
    const owner = classes[exposure.owner_class_index].methods[exposure.member_index];
    return .{
        .name = owner.name,
        .zig_name = exposure.zig_name,
        .description = null,
        .owner_has_docs = exposure.owner_has_docs,
        .is_const = owner.is_const,
        .is_vararg = owner.is_vararg,
        .is_static = owner.is_static,
        .is_virtual = owner.is_virtual,
        .hash = 0,
        .hash_compatibility = &.{},
        .arguments = owner.arguments,
        .returns = owner.returns,
        .has_options = owner.has_options,
        .options_name = owner.options_name,
        .origin = exposure.origin,
    };
}

pub const ClassImports = model_plan.ClassImports;

pub const ClassImport = model_plan.ClassImport;

pub const ClassConstant = model_plan.ClassConstant;

pub const DeclOrigin = model_plan.DeclOrigin;

pub const InheritedDecl = model_plan.InheritedDecl;

pub const ClassEnum = lowered.ClassEnum;

pub const ClassProperty = model_plan.ClassProperty;

pub const ClassConstantExposure = model_plan.ClassConstantExposure;

pub fn exposedConstant(classes: []const Class, exposure: ClassConstantExposure) ClassConstant {
    const owner = classes[exposure.owner_class_index];
    const constant = owner.constants[exposure.member_index];
    return .{
        .name = constant.name,
        .value = constant.value,
        .description = null,
        .owner_has_docs = exposure.owner_has_docs,
        .origin = .{ .inherited = .{
            .ancestor_index = exposure.ancestor_index,
            .owner = owner.zig_class_name,
        } },
    };
}

pub const ClassPropertyExposure = model_plan.ClassPropertyExposure;

pub fn exposedProperty(classes: []const Class, exposure: ClassPropertyExposure) ClassProperty {
    const owner = classes[exposure.owner_class_index];
    const property = owner.properties[exposure.member_index];
    return .{
        .name = property.name,
        .type = property.type,
        .description = null,
        .owner_has_docs = exposure.owner_has_docs,
        .setter = property.setter,
        .getter = property.getter,
        .index = property.index,
        .multi_type = property.multi_type,
        .type_use = property.type_use,
        .origin = .{ .inherited = .{
            .ancestor_index = exposure.ancestor_index,
            .owner = owner.zig_class_name,
        } },
    };
}

pub const ClassSignalExposure = model_plan.ClassSignalExposure;

pub fn exposedSignal(classes: []const Class, exposure: ClassSignalExposure) ClassSignal {
    const owner = classes[exposure.owner_class_index];
    const signal = owner.signals[exposure.member_index];
    return .{
        .name = signal.name,
        .zig_name = signal.zig_name,
        .description = null,
        .owner_has_docs = exposure.owner_has_docs,
        .class_name = exposure.class_name,
        .is_object = exposure.is_object,
        .arguments = signal.arguments,
        .origin = .{ .inherited = .{
            .ancestor_index = exposure.ancestor_index,
            .owner = owner.zig_class_name,
        } },
    };
}

pub const ClassVirtualExposure = model_plan.ClassVirtualExposure;

pub fn exposedVirtual(classes: []const Class, exposure: ClassVirtualExposure) ClassVirtual {
    const owner = classes[exposure.owner_class_index];
    const virtual = owner.virtuals[exposure.member_index];
    return .{
        .name = virtual.name,
        .zig_name = exposure.zig_name,
        .description = null,
        .owner_has_docs = exposure.owner_has_docs,
        .required = virtual.required,
        .hash = 0,
        .is_static = virtual.is_static,
        .is_const = virtual.is_const,
        .return_raw = virtual.return_raw,
        .arguments = virtual.arguments,
        .returns = virtual.returns,
        .origin = .{ .inherited = .{
            .ancestor_index = exposure.ancestor_index,
            .owner = owner.zig_class_name,
        } },
        .declaring_zig_name = exposure.declaring_zig_name,
    };
}

pub const ClassSignal = struct {
    name: []const u8,

    zig_name: []const u8,

    description: ?[]const u8 = null,

    owner_has_docs: bool = false,

    class_name: []const u8,

    is_object: bool,

    arguments: []const ClassSignalArgument,

    origin: DeclOrigin = .own,
};

pub const ClassSignalArgument = struct {
    name: []const u8,

    member_name: []const u8,

    type: []const u8,
    type_use: TypeUse,
};

pub const ClassVirtual = model_plan.ClassVirtual;

pub const ClassMethod = struct {
    name: []const u8,

    zig_name: []const u8,

    description: ?[]const u8 = null,

    owner_has_docs: bool = false,

    is_const: bool = false,

    is_vararg: bool = false,

    is_static: bool = false,

    is_virtual: bool = false,

    hash: u32 = 0,

    hash_compatibility: []const u32 = &.{},

    arguments: []const ClassArgument,

    returns: *const ClassReturn,

    has_options: bool,

    options_name: ?[]const u8 = null,

    origin: MethodOrigin,
};

pub const MethodOrigin = union(enum) {
    own,

    inherited: InheritedMethod,
};

pub const InheritedMethod = struct {
    ancestor_index: usize,

    class_name: []const u8,

    wrapper_name: ?[]const u8,

    doc_owner: []const u8 = "",

    doc_symbol: []const u8 = "",
};

pub const ClassArgument = model_plan.ClassArgument;

pub const ClassReturn = model_plan.ClassReturn;

const declaration = @import("../model/decl.zig");
const defaults = @import("../model/defaults.zig");
const lowered = @import("../model/lowered.zig");
const model_plan = @import("../model/plan.zig");
const semantic_types = @import("../model/types/semantic.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const type_pool = @import("../model/types/pool.zig");
const type_resolver = @import("../model/types/resolver.zig");
const TypePool = type_pool.TypePool;
