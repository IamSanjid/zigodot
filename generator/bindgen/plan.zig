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

pub const Declaration = union(declaration.Kind) {
    builtin: *const Builtin,
    class: *const Class,
    global_constant: *const GlobalConstant,
    global_enum: *const GlobalEnum,
    native_structure: *const NativeStructure,
    singleton: *const Singleton,
    utility_function: *const UtilityFunction,
};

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

pub const Singleton = struct {
    name: []const u8,

    class_path: []const u8,
};

pub const UtilityFunction = struct {
    name: []const u8,

    description: ?[]const u8 = null,

    category: []const u8,

    is_vararg: bool = false,

    hash: u32 = 0,

    hash_compatibility: []const u32 = &.{},
    arguments: []const UtilityArgument,
    returns: TypeUse,
};

pub const UtilityArgument = struct {
    name: []const u8,
    type_use: TypeUse,
};

pub const Builtin = struct {
    name: []const u8,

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

pub const Imports = struct {
    classes: bool = false,
    enums: bool = false,
    native: bool = false,
    interface: bool = false,
};

pub const Member = struct {
    name: []const u8,

    offset: usize,

    member_type: builtin_member.Type,

    type_id: ?TypeId = null,

    semantic_id: ?SemanticTypeId = null,

    doc: ?[]const u8 = null,

    pub fn zigType(self: Member, types: *const TypePool) []const u8 {
        return self.member_type.primitiveZig() orelse types.resolved(self.type_id.?).zig;
    }
};

pub const Argument = struct {
    name: []const u8,

    type: []const u8,
    type_use: TypeUse,

    default: ?Default = null,
};

pub const Default = struct {
    value: []const u8,

    parsed: ?defaults.ParsedDefault = null,

    inline_default: bool,

    inline_zig: ?[]const u8 = null,

    needs_deinit: bool,

    empty_constructor: bool,
};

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

pub const Constructor = struct {
    index: usize,

    description: ?[]const u8 = null,
    arguments: []const Argument,
};

pub const Operator = struct {
    name: []const u8,

    description: ?[]const u8 = null,

    right_type: ?[]const u8 = null,
    returns: TypeUse,
    right: ?TypeUse = null,
};

pub const TypeUse = struct {
    type_id: TypeId,

    semantic_id: ?SemanticTypeId = null,

    scalar: ?abi.Scalar = null,

    is_enum: bool = false,

    is_bitfield: bool = false,

    bitfield_bits: u8 = 32,

    result_init: ResultInit = .undefined,

    pub fn isTypedArray(self: TypeUse, types: *const TypePool) bool {
        return switch (types.resolved(self.type_id).ref) {
            .typed_array => true,
            else => false,
        };
    }

    pub fn publicZig(self: TypeUse, types: *const TypePool) []const u8 {
        if (self.scalar) |scalar_value| return scalar_value.public_type;
        return types.resolved(self.type_id).zig;
    }
};

pub const VarargReturn = enum {
    void,
    variant,
    callable,
};

pub const ResultInit = enum {
    undefined,

    nil,

    init,
};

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
        .origin = exposure.origin,
    };
}

pub const ClassImports = struct {
    entries: []const ClassImport,

    native: bool = false,

    interface: bool = false,
};

pub const ClassImport = struct {
    name: []const u8,

    zig_name: []const u8,

    path: []const u8,
};

pub const ClassConstant = struct {
    name: []const u8,

    value: i64,

    description: ?[]const u8 = null,

    owner_has_docs: bool = false,

    origin: DeclOrigin = .own,
};

pub const DeclOrigin = union(enum) {
    own,

    inherited: InheritedDecl,
};

pub const InheritedDecl = struct {
    ancestor_index: usize,

    owner: []const u8,
};

pub const ClassEnum = lowered.ClassEnum;

pub const ClassProperty = struct {
    name: []const u8,

    type: []const u8,

    description: ?[]const u8 = null,

    owner_has_docs: bool = false,

    setter: ?[]const u8 = null,

    getter: ?[]const u8 = null,

    index: ?i64 = null,

    multi_type: bool,

    type_use: ?TypeUse = null,

    origin: DeclOrigin = .own,
};

pub const ClassConstantExposure = struct {
    ancestor_index: usize,

    owner_class_index: usize,

    member_index: usize,

    owner_has_docs: bool,
};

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

pub const ClassPropertyExposure = struct {
    ancestor_index: usize,

    owner_class_index: usize,

    member_index: usize,

    owner_has_docs: bool,
};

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

pub const ClassSignalExposure = struct {
    ancestor_index: usize,

    owner_class_index: usize,

    member_index: usize,

    owner_has_docs: bool,

    class_name: []const u8,

    is_object: bool,
};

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

pub const ClassVirtualExposure = struct {
    ancestor_index: usize,

    owner_class_index: usize,

    member_index: usize,

    zig_name: []const u8,

    declaring_zig_name: []const u8,

    owner_has_docs: bool,
};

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

    type: []const u8,
    type_use: TypeUse,
};

pub const ClassVirtual = struct {
    name: []const u8,

    zig_name: []const u8,

    description: ?[]const u8 = null,

    owner_has_docs: bool = false,

    required: bool,

    hash: u32 = 0,

    is_static: bool = false,

    is_const: bool = false,

    return_raw: []const u8 = "void",

    arguments: []const ClassArgument,

    returns: *const TypeUse,

    origin: DeclOrigin = .own,

    declaring_zig_name: ?[]const u8 = null,
};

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
};

pub const ClassArgument = struct {
    name: []const u8,

    type: []const u8,

    default_value: ?[]const u8 = null,
    type_use: TypeUse,

    default: ?Default = null,
};

pub const ClassReturn = struct {
    raw: []const u8,
    type_use: TypeUse,

    is_refcounted_class: bool = false,
};

const abi = @import("../model/abi.zig");
const builtin_member = @import("../model/builtin_member.zig");
const declaration = @import("../model/decl.zig");
const defaults = @import("../model/defaults.zig");
const lowered = @import("../model/lowered.zig");
const semantic_types = @import("../model/types/semantic.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const type_pool = @import("../model/types/pool.zig");
const type_resolver = @import("../model/types/resolver.zig");
const TypeId = type_pool.TypeId;
const TypePool = type_pool.TypePool;
