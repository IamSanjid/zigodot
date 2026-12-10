pub const Singleton = struct {
    name: []const u8,

    class_path: []const u8,
};

pub const UtilityFunction = struct {
    name: []const u8,

    description: ?[]const u8 = null,

    category: []const u8,

    category_file: []const u8 = "",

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

pub const UtilityCategory = struct {
    name: []const u8,
    file_name: []const u8,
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

    zig_name: []const u8 = "",

    is_bitfield: bool = false,

    values: []const lowered.GlobalEnumValue = &.{},
};

pub const NativeStructure = struct {
    name: []const u8,

    members: []const NativeMember = &.{},
};

pub const NativeMember = struct {
    name: []const u8,

    zig: []const u8 = "",

    type: ?lowered.NativeMemberType = null,

    semantic_id: ?SemanticTypeId = null,

    array_len: ?usize = null,
};

pub const ClassEnum = struct {
    name: []const u8,

    zig_name: []const u8 = "",

    is_bitfield: bool = false,

    values: []const lowered.GlobalEnumValue = &.{},

    binding_path: []const u8 = "",
};

pub const ClassDocs = lowered.ClassDocs;

/// True when optional description text is present and not only whitespace.
pub fn hasText(description: ?[]const u8) bool {
    const text = description orelse return false;
    return std.mem.trim(u8, text, " \t\r\n").len != 0;
}

pub const Imports = struct {
    classes: bool = false,
    enums: bool = false,
    native: bool = false,
    interface: bool = false,
    lazy: bool = false,
    std: bool = false,
    variant_args: bool = false,
};

pub const Member = struct {
    name: []const u8,

    offset: usize,

    member_type: primitive.BuiltinMemberType,

    type_id: ?TypeId = null,

    semantic_id: ?SemanticTypeId = null,

    doc: ?[]const u8 = null,

    pub fn zigType(self: Member, types: *const TypePool) []const u8 {
        return self.member_type.primitiveZig() orelse types.resolved(self.type_id.?).zig;
    }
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

pub const ResultInit = enum {
    undefined,

    nil,

    init,
};

pub const Argument = struct {
    name: []const u8,

    type: []const u8,
    type_use: TypeUse,

    default: ?Default = null,

    pub fn hasDefault(self: Argument) bool {
        return self.default != null;
    }
};

pub fn argumentsHaveDefault(arguments: []const Argument) bool {
    for (arguments) |argument| {
        if (argument.hasDefault()) return true;
    }
    return false;
}

pub const Default = struct {
    value: []const u8,

    parsed: ?defaults.ParsedDefault = null,

    inline_default: bool,

    inline_zig: ?[]const u8 = null,

    needs_deinit: bool = false,

    empty_constructor: bool = false,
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

pub const VarargReturn = enum {
    void,
    variant,
    callable,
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

    has_options: bool = false,

    vararg_return: ?VarargReturn = null,
};

pub const Builtin = struct {
    name: []const u8,

    file_name: []const u8 = "",

    declared: bool = false,

    docs: ClassDocs = .{},

    has_destructor: bool = false,

    size: ?usize = null,

    alignment: usize = 0,

    layout: ?[]const Member = null,

    top_level: bool = false,

    self_type: []const u8 = "",
    methods: []const Method = &.{},
    constructors: []const Constructor = &.{},
    operators: []const Operator = &.{},

    enums: []const ClassEnum = &.{},

    imports: Imports = .{},
};

pub const DeclOrigin = union(enum) {
    own,

    inherited: InheritedDecl,
};

pub const InheritedDecl = struct {
    ancestor_index: usize,

    owner: []const u8,
};

pub const ClassConstant = struct {
    name: []const u8,

    value: i64,

    description: ?[]const u8 = null,

    owner_has_docs: bool = false,

    origin: DeclOrigin = .own,
};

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

pub const ClassSignal = struct {
    name: []const u8,

    zig_name: []const u8,

    description: ?[]const u8 = null,

    owner_has_docs: bool = false,

    class_name: []const u8 = "",

    is_object: bool = false,

    arguments: []const ClassSignalArgument,

    origin: DeclOrigin = .own,
};

pub const ClassSignalArgument = struct {
    name: []const u8,

    member_name: []const u8 = "",

    type: []const u8,
    type_use: TypeUse,

    borrowed_object: bool = false,
};

pub const ClassImport = struct {
    name: []const u8,

    zig_name: []const u8,

    path: []const u8,
};

pub const ClassImports = struct {
    entries: []const ClassImport,

    native: bool = false,

    interface: bool = false,

    enums: bool = false,

    lazy: bool = false,

    signal: bool = false,

    construct: bool = false,

    ownership: bool = false,

    variant_args: bool = false,
};

pub const ClassImportBuilder = struct {
    arena: Allocator,
    pool: *const TypePool,
    names: std.ArrayList([]const u8) = .empty,
    /// Insertion order is the emitted order; the set only answers membership.
    seen: std.hash_map.String(void) = .empty,
    native: bool = false,
    interface: bool = false,
    enums: bool = false,
    lazy: bool = false,
    signal: bool = false,
    construct: bool = false,
    ownership: bool = false,
    variant_args: bool = false,

    pub fn accountTypeUse(self: *ClassImportBuilder, type_use: TypeUse) !void {
        const resolved = self.pool.resolved(type_use.type_id);
        self.native = self.native or resolved.import_native;
        self.interface = self.interface or resolved.import_interface;
        self.enums = self.enums or resolved.import_enums;
        if (resolved.import_class) |name| try self.accountName(name);
    }

    pub fn accountName(self: *ClassImportBuilder, name: []const u8) !void {
        const entry = try self.seen.getOrPut(self.arena, name);
        if (entry.found_existing) return;
        try self.names.append(self.arena, name);
    }

    pub fn finish(
        self: *ClassImportBuilder,
        resolver: *const TypeResolver,
        api_type: ?[]const u8,
        owner: []const u8,
    ) !ClassImports {
        const entries = try self.arena.alloc(ClassImport, self.names.items.len);
        for (self.names.items, 0..) |name, index| {
            const path = try resolver.classImportPath(self.arena, api_type, name) orelse {
                diagnostics.note("class {s}: import `{s}` is not a declared class", .{ owner, name });
                return error.MissingImportClass;
            };
            entries[index] = .{
                .name = name,
                .zig_name = resolver.zigClassName(name),
                .path = path,
            };
        }
        return .{
            .entries = entries,
            .native = self.native,
            .interface = self.interface,
            .enums = self.enums,
            .lazy = self.lazy,
            .signal = self.signal,
            .construct = self.construct,
            .ownership = self.ownership,
            .variant_args = self.variant_args,
        };
    }
};

pub fn containsName(names_list: []const []const u8, name: []const u8) bool {
    for (names_list) |existing| {
        if (std.mem.eql(u8, existing, name)) return true;
    }
    return false;
}

pub const ClassArgument = struct {
    name: []const u8,

    zig_name: []const u8,

    member_name: []const u8,

    actual_name: []const u8,

    type: []const u8,

    default_value: ?[]const u8 = null,
    type_use: TypeUse,

    default: ?Default = null,

    pub fn hasDefault(self: ClassArgument) bool {
        return self.default_value != null;
    }
};

pub fn classArgumentsHaveDefault(arguments: []const ClassArgument) bool {
    for (arguments) |argument| {
        if (argument.hasDefault()) return true;
    }
    return false;
}

pub const ClassReturn = struct {
    raw: []const u8 = "",
    type_use: TypeUse,

    is_refcounted_class: bool = false,

    ref_class: ?[]const u8 = null,
};

pub const InheritedMethod = struct {
    ancestor_index: usize,

    owner_zig: []const u8,

    wrapper_zig: ?[]const u8 = null,

    doc_owner: []const u8 = "",

    doc_symbol: []const u8 = "",
};

pub const MethodOrigin = union(enum) {
    own,

    inherited: InheritedMethod,
};

pub const ClassMethodExposure = struct {
    ancestor_index: usize,

    owner_class_index: usize,

    member_index: usize,

    zig_name: []const u8,

    owner_has_docs: bool,

    origin: MethodOrigin,
};

pub const ClassOptions = struct {
    fields: []const OptionField,
};

pub const OptionField = struct {
    name: []const u8,

    member_name: []const u8,

    type: []const u8,

    value: []const u8,

    parsed: ?defaults.ParsedDefault = null,
    type_use: TypeUse,

    inline_default: bool,

    inline_zig: ?[]const u8 = null,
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

    has_options: bool = false,

    options: ?ClassOptions = null,

    options_name: ?[]const u8 = null,

    origin: MethodOrigin,
};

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

    binding_path: []const u8 = "",

    ancestor_custom_paths: []const []const u8 = &.{},

    is_singleton: bool,

    is_instantiable: bool,

    is_refcounted: bool,

    ancestors: []const []const u8,

    template_ancestry: []const []const u8,

    api_method_names: []const []const u8 = &.{},

    reserved_method_names: []const []const u8 = &.{},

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

    owner_zig_name: ?[]const u8 = null,

    declaring_zig_name: ?[]const u8 = null,
};

pub const ClassConstantExposure = struct {
    ancestor_index: usize,

    owner_class_index: usize,

    member_index: usize,

    owner_has_docs: bool,
};

pub const ClassPropertyExposure = struct {
    ancestor_index: usize,

    owner_class_index: usize,

    member_index: usize,

    owner_has_docs: bool,
};

pub const ClassSignalExposure = struct {
    ancestor_index: usize,

    owner_class_index: usize,

    member_index: usize,

    owner_has_docs: bool,

    class_name: []const u8 = "",

    is_object: bool = false,
};

pub const ClassVirtualExposure = struct {
    ancestor_index: usize,

    owner_class_index: usize,

    member_index: usize,

    zig_name: []const u8,

    owner_zig_name: []const u8 = "",

    declaring_zig_name: []const u8,

    owner_has_docs: bool,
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
        .options = owner.options,
        .options_name = owner.options_name,
        .origin = exposure.origin,
    };
}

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
        .owner_zig_name = if (exposure.owner_zig_name.len == 0) null else exposure.owner_zig_name,
        .declaring_zig_name = exposure.declaring_zig_name,
    };
}

pub const ExposeVirtualFn = *const fn ([]const Class, ClassVirtualExposure) ClassVirtual;

/// Own virtuals followed by exposed inherited virtuals, resolved in planned order.
pub fn mergedVirtuals(
    arena: Allocator,
    classes: []const Class,
    own: []const ClassVirtual,
    exposures: []const ClassVirtualExposure,
    expose_virtual: ExposeVirtualFn,
) ![]const ClassVirtual {
    var virtuals: std.ArrayList(ClassVirtual) = .empty;
    try virtuals.appendSlice(arena, own);
    for (exposures) |exposure| try virtuals.append(arena, expose_virtual(classes, exposure));
    return virtuals.items;
}

pub const ExposePropertyFn = *const fn ([]const Class, ClassPropertyExposure) ClassProperty;

/// Own properties followed by exposed inherited properties, resolved in planned order.
pub fn mergedProperties(
    arena: Allocator,
    classes: []const Class,
    own: []const ClassProperty,
    exposures: []const ClassPropertyExposure,
    expose_property: ExposePropertyFn,
) ![]const ClassProperty {
    var properties: std.ArrayList(ClassProperty) = .empty;
    try properties.appendSlice(arena, own);
    for (exposures) |exposure| try properties.append(arena, expose_property(classes, exposure));
    return properties.items;
}

pub const Declaration = declaration.DeclarationUnion(Builtin, Class, GlobalConstant, GlobalEnum, NativeStructure, Singleton, UtilityFunction);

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

const std = @import("std");
const Allocator = std.mem.Allocator;

const diagnostics = @import("../diagnostics.zig");
const abi = @import("abi.zig");
const declaration = @import("decl.zig");
const defaults = @import("defaults.zig");
const lowered = @import("lowered.zig");
const primitive = @import("primitive.zig");
const semantic_types = @import("types/semantic.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const type_pool = @import("types/pool.zig");
const TypeId = type_pool.TypeId;
const TypePool = type_pool.TypePool;
const type_resolver = @import("types/resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
