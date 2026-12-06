pub const ContainerKind = enum {
    array,
    dictionary,
};

pub const EnumRef = struct {
    owner: ?[]const u8 = null,

    name: []const u8,

    bitfield: bool = false,
};

pub const Spelling = struct {
    base: Base,

    pointer_depth: u8,
};

pub const Base = union(enum) {
    void,
    boolean,
    int,
    float,
    variant,
    typed_array: []const u8,
    typed_dictionary: []const u8,
    enum_ref: EnumRef,
    named: []const u8,
};

pub fn split(raw: []const u8) Spelling {
    const trimmed = trimSpelling(raw);
    return .{
        .base = classifyTrimmed(trimmed.name),
        .pointer_depth = trimmed.pointer_depth,
    };
}

pub fn classifyBase(raw: []const u8) Base {
    return classifyTrimmed(trimSpelling(raw).name);
}

pub fn parseEnumRef(base: Base) ?EnumRef {
    return switch (base) {
        .enum_ref => |ref| ref,
        else => null,
    };
}

pub fn isVoidName(raw: []const u8) bool {
    return switch (classifyBase(raw)) {
        .void => true,
        else => false,
    };
}

pub fn isVariantName(raw: []const u8) bool {
    return switch (classifyBase(raw)) {
        .variant => true,
        else => false,
    };
}

pub fn isTypedArrayName(raw: []const u8) bool {
    return switch (classifyBase(raw)) {
        .typed_array => true,
        else => false,
    };
}

pub fn isTypedDictionaryName(raw: []const u8) bool {
    return switch (classifyBase(raw)) {
        .typed_dictionary => true,
        else => false,
    };
}

pub fn isPrimitiveName(name: []const u8) bool {
    return std.mem.eql(u8, name, "bool") or
        std.mem.eql(u8, name, "int") or
        std.mem.eql(u8, name, "float");
}

pub fn isBuiltinPrimitiveName(name: []const u8) bool {
    return isPrimitiveName(name) or std.mem.eql(u8, name, "Nil");
}

pub fn isTypePrimitiveName(name: []const u8) bool {
    return isBuiltinPrimitiveName(name) or std.mem.eql(u8, name, "void");
}

pub fn primitivePointerType(name: []const u8) ?[]const u8 {
    const primitives = [_]struct { name: []const u8, zig: []const u8 }{
        .{ .name = "bool", .zig = "bool" },
        .{ .name = "char", .zig = "u8" },
        .{ .name = "double", .zig = "f64" },
        .{ .name = "float", .zig = "f32" },
        .{ .name = "int", .zig = "i64" },
        .{ .name = "int8_t", .zig = "i8" },
        .{ .name = "int16_t", .zig = "i16" },
        .{ .name = "int32_t", .zig = "i32" },
        .{ .name = "int64_t", .zig = "i64" },
        .{ .name = "uint8_t", .zig = "u8" },
        .{ .name = "uint16_t", .zig = "u16" },
        .{ .name = "uint32_t", .zig = "u32" },
        .{ .name = "uint64_t", .zig = "u64" },
        .{ .name = "uintptr_t", .zig = "usize" },
        .{ .name = "void", .zig = "anyopaque" },
    };
    for (primitives) |entry| {
        if (std.mem.eql(u8, name, entry.name)) return entry.zig;
    }
    return null;
}

pub fn primitivePointerName(spelling: Spelling) ?[]const u8 {
    if (spelling.pointer_depth != 1) return null;
    const name = switch (spelling.base) {
        .named => |name| name,
        .boolean => "bool",
        .int => "int",
        .float => "float",
        .void => "void",
        else => return null,
    };
    return if (primitivePointerType(name) != null) name else null;
}

pub fn primitivePointerTarget(spelling: Spelling) ?[]const u8 {
    return primitivePointerType(primitivePointerName(spelling) orelse return null);
}

pub const opaque_pointer_allowlist = [_][]const u8{
    "const uint8_t **",
    "const GDExtensionInitializationFunction*",
};

pub fn isAllowedOpaquePointer(raw: []const u8) bool {
    const trimmed = std.mem.trim(u8, raw, " ");
    for (opaque_pointer_allowlist) |allowed| {
        if (std.mem.eql(u8, trimmed, allowed)) return true;
    }
    return false;
}

const Trimmed = struct {
    name: []const u8,
    pointer_depth: u8,
};

fn trimSpelling(raw: []const u8) Trimmed {
    var name = std.mem.trim(u8, raw, " ");
    if (std.mem.startsWith(u8, name, "const ")) {
        name = std.mem.trim(u8, name["const ".len..], " ");
    }

    var pointer_depth: u8 = 0;
    while (std.mem.endsWith(u8, name, "*")) {
        pointer_depth += 1;
        name = std.mem.trimEnd(u8, name[0 .. name.len - 1], " ");
    }

    return .{ .name = name, .pointer_depth = pointer_depth };
}

fn classifyTrimmed(name: []const u8) Base {
    if (std.mem.eql(u8, name, "void") or std.mem.eql(u8, name, "Nil")) return .void;
    if (std.mem.eql(u8, name, "bool")) return .boolean;
    if (std.mem.eql(u8, name, "int")) return .int;
    if (std.mem.eql(u8, name, "float")) return .float;
    if (std.mem.eql(u8, name, "Variant")) return .variant;
    if (classifyContainer(name)) |container| return container;
    if (parseEnumSpelling(name)) |enum_ref| return .{ .enum_ref = enum_ref };
    return .{ .named = name };
}

fn classifyContainer(name: []const u8) ?Base {
    const container_prefixes = [_]struct { prefix: []const u8, kind: ContainerKind }{
        .{ .prefix = "typedarray::", .kind = .array },
        .{ .prefix = "typeddictionary::", .kind = .dictionary },
    };
    for (container_prefixes) |entry| {
        if (!std.mem.startsWith(u8, name, entry.prefix)) continue;
        const element = name[entry.prefix.len..];
        return switch (entry.kind) {
            .array => .{ .typed_array = element },
            .dictionary => .{ .typed_dictionary = element },
        };
    }
    return null;
}

fn parseEnumSpelling(name: []const u8) ?EnumRef {
    if (std.mem.startsWith(u8, name, "enum::")) {
        return splitEnumRest(name["enum::".len..], false);
    }
    if (std.mem.startsWith(u8, name, "bitfield::")) {
        return splitEnumRest(name["bitfield::".len..], true);
    }
    return null;
}

fn splitEnumRest(rest: []const u8, bitfield: bool) EnumRef {
    if (std.mem.indexOfScalar(u8, rest, '.')) |dot| {
        return .{ .owner = rest[0..dot], .name = rest[dot + 1 ..], .bitfield = bitfield };
    }
    return .{ .name = rest, .bitfield = bitfield };
}

fn expectRef(expected: EnumRef, actual: EnumRef) !void {
    if (expected.owner) |owner| {
        try std.testing.expectEqualStrings(owner, actual.owner orelse return error.MissingOwner);
    } else {
        try std.testing.expect(actual.owner == null);
    }
    try std.testing.expectEqualStrings(expected.name, actual.name);
    try std.testing.expectEqual(expected.bitfield, actual.bitfield);
}

fn expectBase(expected: Base, actual: Base) !void {
    try std.testing.expectEqual(std.meta.activeTag(expected), std.meta.activeTag(actual));
    switch (expected) {
        .void, .boolean, .int, .float, .variant => {},
        .typed_array => |element| try std.testing.expectEqualStrings(element, actual.typed_array),
        .typed_dictionary => |element| try std.testing.expectEqualStrings(element, actual.typed_dictionary),
        .enum_ref => |ref| try expectRef(ref, actual.enum_ref),
        .named => |name| try std.testing.expectEqualStrings(name, actual.named),
    }
}

fn expectSpelling(expected: Spelling, actual: Spelling) !void {
    try std.testing.expectEqual(expected.pointer_depth, actual.pointer_depth);
    try expectBase(expected.base, actual.base);
}

test "classifyBase primitive, void and variant spellings" {
    try expectBase(.void, classifyBase("void"));
    try expectBase(.void, classifyBase("Nil"));
    try expectBase(.boolean, classifyBase("bool"));
    try expectBase(.int, classifyBase("int"));
    try expectBase(.float, classifyBase("float"));
    try expectBase(.variant, classifyBase("Variant"));
}

test "classifyBase container spellings" {
    try expectBase(.{ .typed_array = "Node2D" }, classifyBase("typedarray::Node2D"));
    try expectBase(.{ .typed_array = "Array" }, classifyBase("typedarray::Array"));
    try expectBase(.{ .typed_dictionary = "StringName;Variant" }, classifyBase("typeddictionary::StringName;Variant"));
    try expectBase(.{ .typed_dictionary = "int;String" }, classifyBase("typeddictionary::int;String"));
}

test "classifyBase enum and bitfield spellings" {
    try expectBase(
        .{ .enum_ref = .{ .owner = "Node", .name = "Mode" } },
        classifyBase("enum::Node.Mode"),
    );
    try expectBase(
        .{ .enum_ref = .{ .owner = null, .name = "Error" } },
        classifyBase("enum::Error"),
    );
    try expectBase(
        .{ .enum_ref = .{ .owner = "Mesh", .name = "ArrayFormat", .bitfield = true } },
        classifyBase("bitfield::Mesh.ArrayFormat"),
    );
    try expectBase(
        .{ .enum_ref = .{ .owner = null, .name = "MouseButtonMask", .bitfield = true } },
        classifyBase("bitfield::MouseButtonMask"),
    );
}

test "classifyBase named spellings" {
    try expectBase(.{ .named = "Node" }, classifyBase("Node"));
    try expectBase(.{ .named = "AudioFrame" }, classifyBase("AudioFrame"));
    try expectBase(.{ .named = "int32_t" }, classifyBase("int32_t"));
    try expectBase(.{ .named = "GDExtensionInitializationFunction" }, classifyBase("GDExtensionInitializationFunction"));
}

test "split trims const and pointer suffixes" {
    const cases = [_]struct { raw: []const u8, name: []const u8, depth: u8 }{
        .{ .raw = "Node", .name = "Node", .depth = 0 },
        .{ .raw = " Node ", .name = "Node", .depth = 0 },
        .{ .raw = "const Node", .name = "Node", .depth = 0 },
        .{ .raw = "Node*", .name = "Node", .depth = 1 },
        .{ .raw = "Node *", .name = "Node", .depth = 1 },
        .{ .raw = "const Node*", .name = "Node", .depth = 1 },
        .{ .raw = "const uint8_t **", .name = "uint8_t", .depth = 2 },
        .{ .raw = "const void*", .name = "void", .depth = 1 },
        .{ .raw = "int32_t*", .name = "int32_t", .depth = 1 },
        .{ .raw = "AudioFrame*", .name = "AudioFrame", .depth = 1 },
        .{ .raw = "typedarray::Node", .name = "typedarray::Node", .depth = 0 },
        .{ .raw = "enum::Node.Mode", .name = "enum::Node.Mode", .depth = 0 },
    };
    for (cases) |case| {
        const spelling = split(case.raw);
        try std.testing.expectEqual(case.depth, spelling.pointer_depth);
        try expectBase(classifyBase(case.name), spelling.base);
    }
}

test "split classifies the pointer-free base" {
    try expectSpelling(
        .{ .base = .void, .pointer_depth = 1 },
        split("const void*"),
    );
    try expectSpelling(
        .{ .base = .{ .named = "uint8_t" }, .pointer_depth = 2 },
        split("const uint8_t **"),
    );
    try expectSpelling(
        .{ .base = .{ .named = "Node" }, .pointer_depth = 1 },
        split("Node*"),
    );
    try expectSpelling(
        .{ .base = .{ .typed_array = "Node" }, .pointer_depth = 0 },
        split("typedarray::Node"),
    );
    try expectSpelling(
        .{ .base = .{ .enum_ref = .{ .owner = "Node", .name = "Mode" } }, .pointer_depth = 0 },
        split("enum::Node.Mode"),
    );
}

test "parseEnumRef" {
    const class_ref = parseEnumRef(classifyBase("enum::Node.Mode")) orelse return error.MissingEnumRef;
    try expectRef(.{ .owner = "Node", .name = "Mode" }, class_ref);

    const global_ref = parseEnumRef(classifyBase("enum::Error")) orelse return error.MissingEnumRef;
    try expectRef(.{ .owner = null, .name = "Error" }, global_ref);

    const bitfield_ref = parseEnumRef(classifyBase("bitfield::MouseButtonMask")) orelse return error.MissingEnumRef;
    try expectRef(.{ .owner = null, .name = "MouseButtonMask", .bitfield = true }, bitfield_ref);

    try std.testing.expect(parseEnumRef(classifyBase("Node")) == null);
    try std.testing.expect(parseEnumRef(classifyBase("int")) == null);
}

test "primitive name predicates" {
    try std.testing.expect(isPrimitiveName("bool"));
    try std.testing.expect(isPrimitiveName("int"));
    try std.testing.expect(isPrimitiveName("float"));
    try std.testing.expect(!isPrimitiveName("Nil"));
    try std.testing.expect(!isPrimitiveName("void"));
    try std.testing.expect(!isPrimitiveName("Node"));

    try std.testing.expect(isBuiltinPrimitiveName("Nil"));
    try std.testing.expect(isBuiltinPrimitiveName("bool"));
    try std.testing.expect(!isBuiltinPrimitiveName("void"));

    try std.testing.expect(isTypePrimitiveName("void"));
    try std.testing.expect(isTypePrimitiveName("Nil"));
    try std.testing.expect(isTypePrimitiveName("float"));
    try std.testing.expect(!isTypePrimitiveName("Node"));
    try std.testing.expect(!isTypePrimitiveName("Variant"));
}

test "classified name predicates" {
    try std.testing.expect(isVoidName("void"));
    try std.testing.expect(isVoidName("Nil"));
    try std.testing.expect(!isVoidName("Variant"));
    try std.testing.expect(!isVoidName("Node"));

    try std.testing.expect(isVariantName("Variant"));
    try std.testing.expect(!isVariantName("Nil"));
    try std.testing.expect(!isVariantName("typeddictionary::String;Variant"));

    try std.testing.expect(isTypedArrayName("typedarray::Node"));
    try std.testing.expect(!isTypedArrayName("typeddictionary::String;Variant"));
    try std.testing.expect(!isTypedArrayName("Array"));

    try std.testing.expect(isTypedDictionaryName("typeddictionary::String;Variant"));
    try std.testing.expect(!isTypedDictionaryName("typedarray::Node"));
    try std.testing.expect(!isTypedDictionaryName("Dictionary"));
}

test "primitivePointerType table" {
    const cases = [_]struct { name: []const u8, zig: []const u8 }{
        .{ .name = "bool", .zig = "bool" },
        .{ .name = "char", .zig = "u8" },
        .{ .name = "double", .zig = "f64" },
        .{ .name = "float", .zig = "f32" },
        .{ .name = "int", .zig = "i64" },
        .{ .name = "int8_t", .zig = "i8" },
        .{ .name = "int16_t", .zig = "i16" },
        .{ .name = "int32_t", .zig = "i32" },
        .{ .name = "int64_t", .zig = "i64" },
        .{ .name = "uint8_t", .zig = "u8" },
        .{ .name = "uint16_t", .zig = "u16" },
        .{ .name = "uint32_t", .zig = "u32" },
        .{ .name = "uint64_t", .zig = "u64" },
        .{ .name = "uintptr_t", .zig = "usize" },
        .{ .name = "void", .zig = "anyopaque" },
    };
    for (cases) |case| {
        try std.testing.expectEqualStrings(case.zig, primitivePointerType(case.name) orelse return error.MissingPrimitivePointer);
    }
    try std.testing.expect(primitivePointerType("Node") == null);
    try std.testing.expect(primitivePointerType("Variant") == null);
    try std.testing.expect(primitivePointerType("Nil") == null);
}

test "primitivePointerTarget only maps one-level primitive pointers" {
    const cases = [_]struct { raw: []const u8, zig: []const u8 }{
        .{ .raw = "const uint8_t*", .zig = "u8" },
        .{ .raw = "int32_t*", .zig = "i32" },
        .{ .raw = "float*", .zig = "f32" },
        .{ .raw = "bool*", .zig = "bool" },
        .{ .raw = "void*", .zig = "anyopaque" },
    };
    for (cases) |case| {
        try std.testing.expectEqualStrings(
            case.zig,
            primitivePointerTarget(split(case.raw)) orelse return error.MissingPrimitivePointer,
        );
    }

    try std.testing.expect(primitivePointerTarget(split("const uint8_t **")) == null);

    try std.testing.expect(primitivePointerTarget(split("Node*")) == null);
    try std.testing.expect(primitivePointerTarget(split("AudioFrame*")) == null);

    try std.testing.expect(primitivePointerTarget(split("uint8_t")) == null);
}

test "primitivePointerName keeps the C primitive spelling" {
    const cases = [_]struct { raw: []const u8, name: []const u8 }{
        .{ .raw = "const uint8_t*", .name = "uint8_t" },
        .{ .raw = "int32_t*", .name = "int32_t" },
        .{ .raw = "float*", .name = "float" },
        .{ .raw = "int*", .name = "int" },
        .{ .raw = "bool*", .name = "bool" },
        .{ .raw = "void*", .name = "void" },
    };
    for (cases) |case| {
        try std.testing.expectEqualStrings(
            case.name,
            primitivePointerName(split(case.raw)) orelse return error.MissingPrimitivePointer,
        );
    }

    try std.testing.expect(primitivePointerName(split("const uint8_t **")) == null);
    try std.testing.expect(primitivePointerName(split("Node*")) == null);
    try std.testing.expect(primitivePointerName(split("uint8_t")) == null);
}

test "opaque pointer allowlist names real untyped pointer spellings" {
    try std.testing.expect(isAllowedOpaquePointer("const uint8_t **"));
    try std.testing.expect(isAllowedOpaquePointer(" const GDExtensionInitializationFunction* "));
    try std.testing.expect(!isAllowedOpaquePointer("const uint8_t*"));
    try std.testing.expect(!isAllowedOpaquePointer("void*"));
    try std.testing.expect(!isAllowedOpaquePointer("Node*"));
    try std.testing.expect(!isAllowedOpaquePointer("const MissingThing*"));
}

const std = @import("std");
