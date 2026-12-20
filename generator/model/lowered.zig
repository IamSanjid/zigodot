//! Schema-shaped records of the lowering stage, before backend plan projection.
//! Type uses carry interned semantic ids, not pool ids; provenance `site` lives here only.

pub const Lowered = struct {
    builtins: []const Builtin,
    classes: []const Class,
    globals: Globals,
    native_structures: []const NativeStructure,
    singletons: []const Singleton,
    utility_functions: []const UtilityFunction,
};

pub const Builtin = struct {
    name: []const u8,

    site: Provenance = .{},

    declared: bool,

    docs: ClassDocs,

    has_destructor: bool = false,

    size: usize,

    alignment: usize,

    is_opaque: bool,

    members: []const BuiltinMember,

    methods: []const BuiltinMethod,

    constructors: []const BuiltinConstructor,

    operators: []const BuiltinOperator,

    enums: []const ClassEnum = &.{},
};

pub const BuiltinMethod = struct {
    name: []const u8,

    description: ?[]const u8 = null,

    is_vararg: bool = false,

    is_const: bool = false,

    is_static: bool = false,

    hash: u32 = 0,

    hash_compatibility: []const u32 = &.{},
    arguments: []const BuiltinArgument,
    returns: BuiltinTypeUse,
};

pub const BuiltinConstructor = struct {
    index: usize,

    description: ?[]const u8 = null,
    arguments: []const BuiltinArgument,
};

pub const BuiltinOperator = struct {
    name: []const u8,

    description: ?[]const u8 = null,

    right_type: ?[]const u8 = null,
    returns: BuiltinTypeUse,
    right: ?BuiltinTypeUse = null,
};

pub const BuiltinArgument = struct {
    name: []const u8,

    type: []const u8,

    meta: ?[]const u8 = null,

    default_value: ?[]const u8 = null,
    type_use: BuiltinTypeUse,

    pub fn hasDefault(self: BuiltinArgument) bool {
        return self.default_value != null;
    }
};

pub fn argumentsHaveDefault(arguments: []const BuiltinArgument) bool {
    for (arguments) |argument| {
        if (argument.hasDefault()) return true;
    }
    return false;
}

pub const BuiltinTypeUse = struct {
    raw: []const u8,

    position: TypePosition,

    semantic_id: SemanticTypeId,
};

pub const BuiltinMember = struct {
    name: []const u8,

    offset: usize,

    meta: []const u8,

    type: primitive_table.BuiltinMemberType,

    semantic_id: ?SemanticTypeId = null,

    doc: ?[]const u8 = null,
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

    is_bitfield: bool = false,

    values: []const GlobalEnumValue = &.{},
};

pub const GlobalEnumValue = struct {
    name: []const u8,

    value: i64,

    description: ?[]const u8 = null,
};

pub const NativeStructure = struct {
    name: []const u8,

    members: []const NativeMember = &.{},
};

pub const NativeMember = struct {
    name: []const u8,

    type: NativeMemberType,

    semantic_id: ?SemanticTypeId = null,

    array_len: ?usize = null,
};

pub const NativeMemberType = union(enum) {
    class: *const model.Class,

    builtin: []const u8,

    native_structure: []const u8,

    class_enum: ClassEnumRef,

    primitive: []const u8,

    real_t,

    object_id,
};

pub const ClassEnumRef = struct {
    class: *const model.Class,
    name: []const u8,
};

pub const Singleton = struct {
    name: []const u8,

    class: *const model.Class,
};

pub const TypeUse = struct {
    raw: []const u8,

    position: TypePosition,

    semantic_id: SemanticTypeId,

    scalar: ?abi.Scalar = null,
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

pub const Class = struct {
    name: []const u8,

    site: Provenance = .{},

    zig_class_name: []const u8,

    root_prefix: []const u8,

    api_type: ?[]const u8,

    inherits: ?[]const u8,

    docs: ClassDocs,

    path: []const u8,

    is_singleton: bool,

    is_instantiable: bool,

    is_refcounted: bool,

    ancestors: []const []const u8,

    ancestor_indices: []const usize,

    template_ancestry: []const []const u8,

    constants: []const ClassConstant,

    enums: []const ClassEnum,

    properties: []const ClassProperty,

    signals: []const ClassSignal,

    virtuals: []const ClassVirtual,

    methods: []const ClassMethod,

    inherited: InheritedExposure = .{},
};

pub const InheritedExposure = struct {
    constants: []const InheritedRef = &.{},
    properties: []const InheritedRef = &.{},
    signals: []const InheritedRef = &.{},
    virtuals: []const InheritedRef = &.{},
    methods: []const InheritedRef = &.{},
};

pub const InheritedRef = struct {
    ancestor_index: u32,

    member_index: u32,
};

pub fn exposedOwner(classes: []const Class, class: *const Class, ref: InheritedRef) *const Class {
    return &classes[class.ancestor_indices[ref.ancestor_index]];
}

pub const ClassDocs = struct {
    brief: ?[]const u8 = null,

    description: ?[]const u8 = null,
};

pub const ClassConstant = struct {
    name: []const u8,

    value: i64,

    description: ?[]const u8 = null,
};

pub const ClassEnum = struct {
    name: []const u8,

    zig_name: []const u8,

    is_bitfield: bool = false,

    values: []const GlobalEnumValue = &.{},
};

pub const ClassProperty = struct {
    name: []const u8,

    type: []const u8,

    semantic_id: ?SemanticTypeId = null,

    description: ?[]const u8 = null,

    setter: ?[]const u8 = null,

    getter: ?[]const u8 = null,

    index: ?i64 = null,

    multi_type: bool = false,
};

pub const ClassSignal = struct {
    name: []const u8,

    zig_name: []const u8,

    description: ?[]const u8 = null,

    arguments: []const ClassSignalArgument = &.{},
};

pub const ClassSignalArgument = struct {
    name: []const u8,

    type: []const u8,

    semantic_id: SemanticTypeId,

    meta: ?[]const u8 = null,
};

pub const ClassVirtual = struct {
    name: []const u8,

    zig_name: []const u8,

    description: ?[]const u8 = null,

    required: bool = false,

    hash: u32 = 0,

    is_static: bool = false,

    is_const: bool = false,

    arguments: []const ClassMethodArgument = &.{},

    returns: ClassTypeSpec,
};

pub const ClassMethodArgument = struct {
    name: []const u8,

    type: []const u8,

    semantic_id: SemanticTypeId,

    meta: ?[]const u8 = null,

    default_value: ?[]const u8 = null,

    pub fn hasDefault(self: ClassMethodArgument) bool {
        return self.default_value != null;
    }
};

pub fn classMethodArgumentsHaveDefault(arguments: []const ClassMethodArgument) bool {
    for (arguments) |argument| {
        if (argument.hasDefault()) return true;
    }
    return false;
}

pub const ClassTypeSpec = struct {
    type: []const u8 = "void",

    semantic_id: SemanticTypeId,

    meta: ?[]const u8 = null,
};

pub const ClassMethod = struct {
    name: []const u8,

    zig_name: []const u8,

    description: ?[]const u8 = null,

    is_const: bool = false,

    is_vararg: bool = false,

    is_static: bool = false,

    is_virtual: bool = false,

    hash: u32 = 0,

    hash_compatibility: []const u32 = &.{},

    arguments: []const ClassMethodArgument = &.{},

    returns: ClassTypeSpec,
};

pub fn isMultiTypeProperty(raw: []const u8) bool {
    switch (type_rules.classifyBase(raw)) {
        .typed_array, .typed_dictionary => return false,
        else => {},
    }
    return std.mem.indexOfScalar(u8, raw, ',') != null;
}

test "multi-type property classification excludes container element lists" {
    try std.testing.expect(isMultiTypeProperty("Node,-Resource"));
    try std.testing.expect(isMultiTypeProperty("Texture2D,Texture3D"));
    try std.testing.expect(isMultiTypeProperty("Texture2D,-AnimatedTexture,-AtlasTexture"));
    try std.testing.expect(!isMultiTypeProperty("int"));
    try std.testing.expect(!isMultiTypeProperty("typedarray::Node"));
    try std.testing.expect(!isMultiTypeProperty("typedarray::24/17:InputEvent,-InputEventShortcut"));
    try std.testing.expect(!isMultiTypeProperty("typeddictionary::StringName;Variant"));
}

const std = @import("std");

const diagnostics = @import("../diagnostics.zig");
const Provenance = diagnostics.Provenance;
const model = @import("Api.zig");
const abi = @import("abi.zig");
const primitive_table = @import("primitive.zig");
const type_rules = @import("types/rules.zig");
const semantic_types = @import("types/semantic.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const type_resolver = @import("types/resolver.zig");
const TypePosition = type_resolver.TypePosition;
