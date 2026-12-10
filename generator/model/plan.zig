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

    member_type: builtin_member.Type,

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

const abi = @import("abi.zig");
const builtin_member = @import("builtin_member.zig");
const defaults = @import("defaults.zig");
const semantic_types = @import("types/semantic.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const type_pool = @import("types/pool.zig");
const TypeId = type_pool.TypeId;
const TypePool = type_pool.TypePool;
