//! Backend-facing record vocabulary projected from lowered records.
//! Type uses are pool-addressed; records unchanged from lowering are aliased.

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

pub const Globals = lowered.Globals;

pub const GlobalConstant = lowered.GlobalConstant;

pub const GlobalEnum = lowered.GlobalEnum;

pub const NativeStructure = struct {
    name: []const u8,

    members: []const NativeMember = &.{},
};

pub const NativeMember = struct {
    name: []const u8,

    zig: []const u8,

    type: lowered.NativeMemberType,

    semantic_id: ?SemanticTypeId = null,

    array_len: ?usize = null,
};

pub const ClassEnum = struct {
    name: []const u8,

    zig_name: []const u8,

    is_bitfield: bool = false,

    values: []const lowered.GlobalEnumValue = &.{},

    /// Codegen-only `bindings.` path of the declaring class; bindgen plans leave it empty.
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

    member_type: primitive_table.BuiltinMemberType,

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

    /// Builtin constructor name.
    pub fn zigName(self: Constructor, arena: Allocator) ![]const u8 {
        var buf: [160]u8 = undefined;
        var fixed: Io.Writer = .fixed(&buf);

        for (self.arguments, 0..) |argument, index| {
            if (std.mem.eql(u8, argument.name, "from")) {
                try fixed.writeAll("from");
                naming.writeConvert(&fixed, .zig, .type, argument.type) catch return error.IdentifierTooLong;
                for (self.arguments, 0..) |other, other_index| {
                    if (other_index == index) continue;
                    const source = if (other.name.len != 0) other.name else other.type;
                    naming.writeConvert(&fixed, .zig, .type, source) catch return error.IdentifierTooLong;
                }
                return arena.dupe(u8, fixed.buffered());
            }
        }

        if (self.index == 0) {
            try fixed.writeAll("init");
        } else {
            try fixed.writeAll("init");
            for (self.arguments) |argument| {
                const source = if (argument.name.len != 0) argument.name else argument.type;
                naming.writeConvert(&fixed, .zig, .type, source) catch return error.IdentifierTooLong;
            }
        }
        return arena.dupe(u8, fixed.buffered());
    }
};

pub const Operator = struct {
    name: []const u8,

    description: ?[]const u8 = null,

    right_type: ?[]const u8 = null,
    returns: TypeUse,
    right: ?TypeUse = null,

    /// Builtin operator name.
    pub fn zigName(self: Operator, arena: Allocator) ![]const u8 {
        var buf: [160]u8 = undefined;
        var fixed: Io.Writer = .fixed(&buf);
        const row = names.operator_rows.get(self.name) orelse names.OperatorRow{};
        const base = if (self.right_type == null) row.unary else row.binary;
        try fixed.writeAll("op");
        try fixed.writeByte(std.ascii.toUpper(base[0]));
        try fixed.writeAll(base[1..]);
        if (self.right_type) |right_type| try fixed.writeAll(right_type);
        return arena.dupe(u8, fixed.buffered());
    }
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

    /// Null only when hand-built; builders copy lowered size; codegen zero-size, bindgen unwraps.
    size: ?usize = null,

    alignment: usize,

    layout: ?[]const Member = null,

    /// Codegen-only handwritten-table placement; bindgen plans leave it unset.
    top_level: bool = false,

    /// Codegen-only self spelling (`builtins.<name>` at top level); bindgen plans leave it empty.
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

    /// Codegen-only `bindings.` path of this class; bindgen plans leave it empty.
    binding_path: []const u8 = "",

    ancestor_custom_paths: []const []const u8 = &.{},

    is_singleton: bool,

    is_instantiable: bool,

    is_refcounted: bool,

    ancestors: []const []const u8,

    template_ancestry: []const []const u8,

    api_method_names: []const []const u8 = &.{},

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

pub const Declaration = declaration.DeclarationUnion(Builtin, Class, GlobalConstant, GlobalEnum, NativeStructure, Singleton, UtilityFunction);

pub const Sources = struct {
    builtin: []const Builtin,
    class: []const Class,
    global_constant: []const GlobalConstant,
    global_enum: []const GlobalEnum,
    native_structure: []const NativeStructure,
    singleton: []const Singleton,
    utility_function: []const UtilityFunction,
};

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
const Io = std.Io;

const abi = @import("abi.zig");
const declaration = @import("decl.zig");
const defaults = @import("defaults.zig");
const lowered = @import("lowered.zig");
const names = @import("names.zig");
const naming = @import("naming");
const primitive_table = @import("primitive.zig");
const semantic_types = @import("types/semantic.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const type_pool = @import("types/pool.zig");
const TypeId = type_pool.TypeId;
const TypePool = type_pool.TypePool;
