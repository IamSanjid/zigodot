header: ?Header = null,
builtin_class_sizes: []const BuildConfigurationSizes = &.{},
builtin_class_member_offsets: []const BuildConfigurationOffsets = &.{},
builtin_classes: []const BuiltinClass = &.{},
classes: []const Class = &.{},
singletons: []const Singleton = &.{},
native_structures: []const NativeStructure = &.{},
utility_functions: []const UtilityFunction = &.{},
global_constants: []const GlobalConstant = &.{},
global_enums: []const GlobalEnum = &.{},

const ExtensionApiJson = @This();

pub const Precision = enum { single, double };

pub const Header = struct {
    version_major: u32 = 0,
    version_minor: u32 = 0,
    version_patch: u32 = 0,
    version_status: []const u8 = "",
    version_build: []const u8 = "",
    version_full_name: []const u8 = "",
    precision: []const u8 = "",

    pub fn precisionFamily(self: Header) ?Precision {
        if (std.mem.eql(u8, self.precision, "single")) return .single;
        if (std.mem.eql(u8, self.precision, "double")) return .double;
        return null;
    }
};

pub const BuildConfigurationSizes = struct {
    build_configuration: []const u8,
    sizes: []const Size,
};

pub const Size = struct {
    name: []const u8,
    size: usize,
};

pub const BuildConfigurationOffsets = struct {
    build_configuration: []const u8,
    classes: []const ClassOffsets,
};

pub const ClassOffsets = struct {
    name: []const u8,
    members: []const MemberOffset = &.{},
};

pub const MemberOffset = struct {
    member: []const u8,
    offset: usize,
    meta: []const u8,
};

pub const BuiltinClass = struct {
    name: []const u8,
    is_keyed: bool = false,
    has_destructor: bool = false,
    brief_description: ?[]const u8 = null,
    description: ?[]const u8 = null,
    members: []const Member = &.{},
    methods: []const Method = &.{},
    enums: []const GlobalEnum = &.{},
    constructors: []const Constructor = &.{},
    operators: []const Operator = &.{},
};

pub const Member = struct {
    name: []const u8,
    type: []const u8,
    description: ?[]const u8 = null,
};

pub const Method = struct {
    name: []const u8,
    return_type: []const u8 = "void",
    is_vararg: bool = false,
    is_const: bool = false,
    is_static: bool = false,
    hash: u32 = 0,
    hash_compatibility: []const u32 = &.{},
    arguments: []const Argument = &.{},
    description: ?[]const u8 = null,
};

pub const Argument = struct {
    name: []const u8 = "",
    type: []const u8,
    default_value: ?[]const u8 = null,
    meta: ?[]const u8 = null,
};

pub const Constructor = struct {
    index: usize,
    arguments: []const Argument = &.{},
    description: ?[]const u8 = null,
};

pub const Operator = struct {
    name: []const u8,
    right_type: ?[]const u8 = null,
    return_type: []const u8,
    description: ?[]const u8 = null,
};

pub const GlobalConstant = struct {
    name: []const u8,
    value: i128,
    is_bitfield: bool = false,
    description: ?[]const u8 = null,
};

pub const GlobalEnum = struct {
    name: []const u8,
    is_bitfield: bool = false,
    values: []const GlobalEnumMember = &.{},
};

pub const GlobalEnumMember = struct {
    name: []const u8,
    value: i64,
    description: ?[]const u8 = null,
};

pub const Class = struct {
    name: []const u8,
    api_type: ?[]const u8 = null,
    is_refcounted: bool = false,
    is_instantiable: bool = false,
    inherits: ?[]const u8 = null,
    brief_description: ?[]const u8 = null,
    description: ?[]const u8 = null,
    methods: []const ClassMethod = &.{},
    enums: []const GlobalEnum = &.{},
    constants: []const ClassConstant = &.{},
    signals: []const ClassSignal = &.{},
    properties: []const ClassProperty = &.{},
};

pub const Singleton = struct {
    name: []const u8,
    type: []const u8,
};

pub const NativeStructure = struct {
    name: []const u8,
    format: []const u8,
};

pub const UtilityFunction = struct {
    name: []const u8,
    return_type: ?[]const u8 = null,
    category: []const u8,
    is_vararg: bool = false,
    hash: u32 = 0,
    hash_compatibility: []const u32 = &.{},
    arguments: []const Argument = &.{},
    description: ?[]const u8 = null,
};

pub const ClassConstant = struct {
    name: []const u8,
    value: i64,
    description: ?[]const u8 = null,
};

pub const ClassSignal = struct {
    name: []const u8,
    arguments: []const Argument = &.{},
    description: ?[]const u8 = null,
};

pub const ClassProperty = struct {
    type: []const u8,
    name: []const u8,
    setter: ?[]const u8 = null,
    getter: ?[]const u8 = null,
    index: ?i64 = null,
    description: ?[]const u8 = null,
};

pub const ClassMethod = struct {
    name: []const u8,
    is_const: bool = false,
    is_vararg: bool = false,
    is_static: bool = false,
    is_virtual: bool = false,
    is_required: bool = false,
    hash: u32 = 0,
    hash_compatibility: []const u32 = &.{},
    return_value: ?ReturnSpec = null,
    arguments: []const Argument = &.{},
    description: ?[]const u8 = null,
};

pub const ReturnSpec = struct {
    type: []const u8,

    meta: ?[]const u8 = null,
};

pub fn parse(gpa: Allocator, bytes: []const u8) !json.Parsed(ExtensionApiJson) {
    return json.parseFromSlice(ExtensionApiJson, gpa, bytes, .{
        .allocate = .alloc_always,
        .ignore_unknown_fields = true,
    });
}

pub fn sizesFor(self: ExtensionApiJson, config_name: []const u8) ?[]const Size {
    for (self.builtin_class_sizes) |entry| {
        if (std.mem.eql(u8, entry.build_configuration, config_name)) return entry.sizes;
    }
    return null;
}

pub fn offsetsFor(self: ExtensionApiJson, config_name: []const u8) ?[]const ClassOffsets {
    for (self.builtin_class_member_offsets) |entry| {
        if (std.mem.eql(u8, entry.build_configuration, config_name)) return entry.classes;
    }
    return null;
}

pub fn findClass(self: ExtensionApiJson, name: []const u8) ?*const Class {
    for (self.classes) |*class| {
        if (std.mem.eql(u8, class.name, name)) return class;
    }
    return null;
}

pub fn hasClass(self: ExtensionApiJson, name: []const u8) bool {
    return self.findClass(name) != null;
}

pub fn findBuiltin(self: ExtensionApiJson, name: []const u8) ?*const BuiltinClass {
    for (self.builtin_classes) |*builtin| {
        if (std.mem.eql(u8, builtin.name, name)) return builtin;
    }
    return null;
}

pub fn hasBuiltin(self: ExtensionApiJson, name: []const u8) bool {
    return self.findBuiltin(name) != null;
}

pub fn findNativeStructure(self: ExtensionApiJson, name: []const u8) ?*const NativeStructure {
    for (self.native_structures) |*structure| {
        if (std.mem.eql(u8, structure.name, name)) return structure;
    }
    return null;
}

pub fn hasNativeStructure(self: ExtensionApiJson, name: []const u8) bool {
    return self.findNativeStructure(name) != null;
}

pub fn findSingleton(self: ExtensionApiJson, name: []const u8) ?*const Singleton {
    for (self.singletons) |*singleton| {
        if (std.mem.eql(u8, singleton.type, name)) return singleton;
    }
    return null;
}

pub fn hasSingleton(self: ExtensionApiJson, name: []const u8) bool {
    return self.findSingleton(name) != null;
}

pub fn findGlobalEnum(self: ExtensionApiJson, name: []const u8) ?*const GlobalEnum {
    for (self.global_enums) |*global_enum| {
        if (std.mem.eql(u8, global_enum.name, name)) return global_enum;
    }
    return null;
}

pub fn hasGlobalEnum(self: ExtensionApiJson, name: []const u8) bool {
    return self.findGlobalEnum(name) != null;
}

test "parse extension api builtin data" {
    const src =
        \\{
        \\  "builtin_class_sizes": [
        \\    {"build_configuration": "float_32", "sizes": [{"name": "AABB", "size": 24}]}
        \\  ],
        \\  "builtin_class_member_offsets": [
        \\    {"build_configuration": "float_32", "classes": [
        \\      {"name": "AABB", "members": [
        \\        {"member": "position", "offset": 0, "meta": "Vector3"},
        \\        {"member": "size", "offset": 12, "meta": "Vector3"}
        \\      ]}
        \\    ]}
        \\  ],
        \\  "builtin_classes": [
        \\    {"name": "AABB", "members": [{"name": "position", "type": "Vector3"}],
        \\     "methods": [{"name": "get_center", "return_type": "Vector3", "hash": 1}],
        \\     "constructors": [{"index": 0}],
        \\     "operators": [{"name": "==", "right_type": "AABB", "return_type": "bool"}]}
        \\  ],
        \\  "classes": [
        \\    {"name": "Node",
        \\     "methods": [{"name": "get_process_delta_time", "hash": 3,
        \\                  "return_value": {"type": "float", "meta": "double"}}]}
        \\  ]
        \\}
    ;

    const parsed = try parse(std.testing.allocator, src);
    defer parsed.deinit();

    const value = parsed.value;
    try std.testing.expectEqual(@as(usize, 24), value.sizesFor("float_32").?[0].size);
    try std.testing.expectEqual(@as(usize, 12), value.offsetsFor("float_32").?[0].members[1].offset);
    try std.testing.expectEqualStrings("get_center", value.builtin_classes[0].methods[0].name);
    try std.testing.expectEqualStrings("AABB", value.builtin_classes[0].operators[0].right_type.?);
    const return_value = value.classes[0].methods[0].return_value.?;
    try std.testing.expectEqualStrings("float", return_value.type);
    try std.testing.expectEqualStrings("double", return_value.meta.?);
}

test "parse extension api header" {
    const src =
        \\{
        \\  "header": {
        \\    "version_major": 4,
        \\    "version_minor": 8,
        \\    "version_patch": 0,
        \\    "version_status": "beta2",
        \\    "version_build": "official",
        \\    "version_full_name": "Godot Engine v4.8.beta2.official",
        \\    "precision": "single"
        \\  }
        \\}
    ;

    const parsed = try parse(std.testing.allocator, src);
    defer parsed.deinit();

    const header = parsed.value.header.?;
    try std.testing.expectEqual(@as(u32, 4), header.version_major);
    try std.testing.expectEqual(@as(u32, 8), header.version_minor);
    try std.testing.expectEqual(@as(u32, 0), header.version_patch);
    try std.testing.expectEqualStrings("beta2", header.version_status);
    try std.testing.expectEqualStrings("official", header.version_build);
    try std.testing.expectEqualStrings("Godot Engine v4.8.beta2.official", header.version_full_name);
    try std.testing.expectEqual(Precision.single, header.precisionFamily().?);
}

test "header precision family is null for unknown spellings" {
    const header: Header = .{ .precision = "half" };
    try std.testing.expect(header.precisionFamily() == null);
}

test "top-level lookups match exact names and return slice pointers" {
    const src =
        \\{
        \\  "classes": [{"name": "Node"}, {"name": "Node2D"}],
        \\  "builtin_classes": [{"name": "String"}],
        \\  "native_structures": [{"name": "AudioFrame", "format": ""}],
        \\  "singletons": [{"name": "Engine", "type": "Engine"}],
        \\  "global_enums": [{"name": "Error"}]
        \\}
    ;
    const parsed = try parse(std.testing.allocator, src);
    defer parsed.deinit();
    const api = parsed.value;

    try std.testing.expectEqual(&api.classes[0], api.findClass("Node").?);
    try std.testing.expect(api.findClass("Node2") == null);
    try std.testing.expect(api.hasClass("Node2D"));
    try std.testing.expect(!api.hasClass("node"));

    try std.testing.expectEqual(&api.builtin_classes[0], api.findBuiltin("String").?);
    try std.testing.expect(!api.hasBuiltin("string"));

    try std.testing.expectEqual(&api.native_structures[0], api.findNativeStructure("AudioFrame").?);
    try std.testing.expect(!api.hasNativeStructure("Audio"));

    try std.testing.expectEqual(&api.singletons[0], api.findSingleton("Engine").?);
    try std.testing.expect(!api.hasSingleton("Performance"));

    try std.testing.expectEqual(&api.global_enums[0], api.findGlobalEnum("Error").?);
    try std.testing.expect(!api.hasGlobalEnum("Errors"));
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const json = std.json;
