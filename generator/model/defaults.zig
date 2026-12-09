const max_math_arity = 16;

pub const MathKind = enum {
    color,
    vector2,
    vector2i,
    vector3,
    vector3i,
    vector4,
    vector4i,
    rect2,
    rect2i,
    transform2d,
    transform3d,

    pub fn name(self: MathKind) []const u8 {
        return switch (self) {
            .color => "Color",
            .vector2 => "Vector2",
            .vector2i => "Vector2i",
            .vector3 => "Vector3",
            .vector3i => "Vector3i",
            .vector4 => "Vector4",
            .vector4i => "Vector4i",
            .rect2 => "Rect2",
            .rect2i => "Rect2i",
            .transform2d => "Transform2D",
            .transform3d => "Transform3D",
        };
    }

    pub fn inlineable(self: MathKind) bool {
        return switch (self) {
            .transform2d, .transform3d => false,
            else => true,
        };
    }
};

pub const MathLiteral = struct {
    kind: MathKind,

    elements: [max_math_arity][]const u8 = undefined,
    count: usize = 0,
};

pub const ScalarKind = enum { boolean, integer, float };

pub const Scalar = struct {
    kind: ScalarKind,

    spelling: []const u8,
};

pub const StringKind = enum {
    string,
    string_name,

    pub fn name(self: StringKind) []const u8 {
        return switch (self) {
            .string => "String",
            .string_name => "StringName",
        };
    }
};

pub const StringLiteral = struct {
    kind: StringKind,

    contents: ?[]const u8,
};

pub const ParsedDefault = union(enum) {
    scalar: Scalar,

    enum_backing: []const u8,

    string: StringLiteral,

    node_path: ?[]const u8,

    math: MathLiteral,

    variant_null,

    variant_integer: []const u8,

    null_pointer,

    empty_array,

    empty_dictionary,

    typed_array_empty,

    empty_constructor,
};

pub fn parseDefault(raw_type: []const u8, value: []const u8) ?ParsedDefault {
    if (type_rules.isVariantName(raw_type)) {
        if (std.mem.eql(u8, value, "null")) return .variant_null;
        if (isInteger(value)) return .{ .variant_integer = value };
        return null;
    }
    if (std.mem.eql(u8, raw_type, "bool")) return .{ .scalar = .{ .kind = .boolean, .spelling = value } };
    if (std.mem.eql(u8, raw_type, "int")) return .{ .scalar = .{ .kind = .integer, .spelling = value } };
    if (std.mem.eql(u8, raw_type, "float")) return .{ .scalar = .{ .kind = .float, .spelling = value } };
    if (std.mem.startsWith(u8, raw_type, "enum::") or std.mem.startsWith(u8, raw_type, "bitfield::")) {
        if (!isInteger(value)) return null;
        return .{ .enum_backing = value };
    }
    if (parseMathLiteral(raw_type, value)) |literal| return .{ .math = literal };
    if (std.mem.eql(u8, raw_type, "String") or std.mem.eql(u8, raw_type, "StringName")) {
        const kind: StringKind = if (std.mem.eql(u8, raw_type, "StringName")) .string_name else .string;
        if (unquote(value)) |contents| return .{ .string = .{ .kind = kind, .contents = contents } };
        if (isEmptyConstructorText(raw_type, value)) return .{ .string = .{ .kind = kind, .contents = null } };
        return null;
    }
    if (std.mem.eql(u8, raw_type, "NodePath")) {
        const call = parseCall(value) orelse return null;
        if (!std.mem.eql(u8, call.name, "NodePath")) return null;
        if (call.count == 0) return .{ .node_path = null };
        if (call.count != 1) return null;
        const contents = unquote(call.args[0]) orelse return null;
        return .{ .node_path = contents };
    }
    if (std.mem.eql(u8, raw_type, "Array") and std.mem.eql(u8, value, "[]")) return .empty_array;
    if (std.mem.eql(u8, raw_type, "Dictionary") and std.mem.eql(u8, value, "{}")) return .empty_dictionary;
    if (type_rules.isTypedArrayName(raw_type) and std.mem.indexOf(u8, value, "[]") != null) return .typed_array_empty;
    if (std.mem.eql(u8, value, "null")) return .null_pointer;
    if (isEmptyConstructorText(raw_type, value)) return .empty_constructor;
    return null;
}

pub fn inlineEligible(parsed: ?ParsedDefault) bool {
    const facts = parsed orelse return false;
    return switch (facts) {
        .scalar, .enum_backing => true,
        .math => |literal| literal.kind.inlineable(),
        else => false,
    };
}

pub fn isEmptyConstructor(parsed: ?ParsedDefault) bool {
    const facts = parsed orelse return false;
    return switch (facts) {
        .empty_constructor => true,
        .string => |literal| literal.contents == null,
        .node_path => |contents| contents == null,
        else => false,
    };
}

pub fn needsDeinit(raw_type: []const u8, parsed: ?ParsedDefault) bool {
    if (std.mem.eql(u8, raw_type, "StringName") or std.mem.eql(u8, raw_type, "String")) {
        const facts = parsed orelse return true;

        return switch (facts) {
            .string => false,
            else => true,
        };
    }
    if (std.mem.eql(u8, raw_type, "NodePath")) {
        const facts = parsed orelse return true;
        return switch (facts) {
            .node_path => false,
            else => true,
        };
    }
    return resultNeedsInit(raw_type);
}

pub fn spelling(parsed: ?ParsedDefault) ?[]const u8 {
    const facts = parsed orelse return null;
    return switch (facts) {
        .scalar => |scalar| scalar.spelling,
        .enum_backing => |backing| backing,
        .variant_integer => |backing| backing,
        else => null,
    };
}

pub fn isFact(parsed: ?ParsedDefault, tag: std.meta.Tag(ParsedDefault)) bool {
    const facts = parsed orelse return false;
    return std.meta.activeTag(facts) == tag;
}

pub fn factsMatchDeclaration(raw_type: []const u8, parsed: ?ParsedDefault, declared: []const u8) bool {
    const facts = parsed orelse return true;
    return switch (facts) {
        .scalar => |scalar| scalarMatches(raw_type, scalar, declared),
        .enum_backing => |backing| enumBackingMatches(raw_type, backing, declared),
        .string => |literal| stringMatches(raw_type, literal, declared),
        .node_path => |contents| nodePathMatches(raw_type, contents, declared),
        .math => |literal| mathMatches(raw_type, literal, declared),
        .variant_null => type_rules.isVariantName(raw_type) and std.mem.eql(u8, declared, "null"),
        .variant_integer => |backing| type_rules.isVariantName(raw_type) and
            isInteger(backing) and std.mem.eql(u8, backing, declared),
        .null_pointer => nullPointerMatches(raw_type, declared),
        .empty_array => std.mem.eql(u8, raw_type, "Array") and std.mem.eql(u8, declared, "[]"),
        .empty_dictionary => std.mem.eql(u8, raw_type, "Dictionary") and std.mem.eql(u8, declared, "{}"),
        .typed_array_empty => typedArrayMatches(raw_type, declared),
        .empty_constructor => emptyConstructorMatches(raw_type, declared),
    };
}

fn scalarMatches(raw_type: []const u8, scalar: Scalar, declared: []const u8) bool {
    const expected: ScalarKind =
        if (std.mem.eql(u8, raw_type, "bool")) .boolean else if (std.mem.eql(u8, raw_type, "int")) .integer else if (std.mem.eql(u8, raw_type, "float")) .float else return false;
    return scalar.kind == expected and std.mem.eql(u8, scalar.spelling, declared);
}

fn enumBackingMatches(raw_type: []const u8, backing: []const u8, declared: []const u8) bool {
    if (!std.mem.startsWith(u8, raw_type, "enum::") and
        !std.mem.startsWith(u8, raw_type, "bitfield::")) return false;
    return isInteger(backing) and std.mem.eql(u8, backing, declared);
}

fn stringMatches(raw_type: []const u8, literal: StringLiteral, declared: []const u8) bool {
    const expected: StringKind =
        if (std.mem.eql(u8, raw_type, "String")) .string else if (std.mem.eql(u8, raw_type, "StringName")) .string_name else return false;
    if (literal.kind != expected) return false;
    const contents = literal.contents orelse return isEmptyCallText(raw_type, declared);
    const declared_contents = unquote(declared) orelse return false;
    return std.mem.eql(u8, declared_contents, contents);
}

fn nodePathMatches(raw_type: []const u8, contents: ?[]const u8, declared: []const u8) bool {
    if (!std.mem.eql(u8, raw_type, "NodePath")) return false;
    const declared_contents = contents orelse return isEmptyCallText(raw_type, declared);
    const call = callTextParts(declared) orelse return false;
    if (!std.mem.eql(u8, call.name, raw_type)) return false;
    const argument = std.mem.trim(u8, call.body, " ");
    const unquoted = unquote(argument) orelse return false;
    return std.mem.eql(u8, unquoted, declared_contents);
}

fn mathArity(kind: MathKind) usize {
    return switch (kind) {
        .color, .vector4, .vector4i, .rect2, .rect2i => 4,
        .vector2, .vector2i => 2,
        .vector3, .vector3i => 3,
        .transform2d => 6,
        .transform3d => 12,
    };
}

fn mathMatches(raw_type: []const u8, literal: MathLiteral, declared: []const u8) bool {
    if (!std.mem.eql(u8, literal.kind.name(), raw_type)) return false;
    if (literal.count > max_math_arity or literal.count != mathArity(literal.kind)) return false;
    const call = callTextParts(declared) orelse return false;
    if (!std.mem.eql(u8, call.name, raw_type)) return false;
    var index: usize = 0;
    for (literal.elements[0..literal.count], 0..) |element, element_index| {
        index = skipSpaces(call.body, index);
        if (!std.mem.startsWith(u8, call.body[index..], element)) return false;
        index += element.len;
        index = skipSpaces(call.body, index);
        if (element_index + 1 == literal.count) return index == call.body.len;
        if (index == call.body.len or call.body[index] != ',') return false;
        index += 1;
    }
    return false;
}

fn skipSpaces(text: []const u8, start: usize) usize {
    var index = start;
    while (index < text.len and text[index] == ' ') index += 1;
    return index;
}

const CallText = struct {
    name: []const u8,
    body: []const u8,
};

fn callTextParts(declared: []const u8) ?CallText {
    const open = std.mem.indexOfScalar(u8, declared, '(') orelse return null;
    if (!std.mem.endsWith(u8, declared, ")")) return null;
    return .{
        .name = std.mem.trim(u8, declared[0..open], " "),
        .body = declared[open + 1 .. declared.len - 1],
    };
}

fn isEmptyCallText(raw_type: []const u8, declared: []const u8) bool {
    const call = callTextParts(declared) orelse return false;
    return std.mem.eql(u8, call.name, raw_type) and std.mem.trim(u8, call.body, " ").len == 0;
}

fn nullPointerMatches(raw_type: []const u8, declared: []const u8) bool {
    if (!std.mem.eql(u8, declared, "null")) return false;
    return switch (type_rules.classifyBase(raw_type)) {
        .named => !std.mem.eql(u8, raw_type, "String") and
            !std.mem.eql(u8, raw_type, "StringName") and
            !std.mem.eql(u8, raw_type, "NodePath"),
        else => false,
    };
}

fn typedArrayMatches(raw_type: []const u8, declared: []const u8) bool {
    const element = switch (type_rules.classifyBase(raw_type)) {
        .typed_array => |name| name,
        else => return false,
    };
    if (std.mem.eql(u8, declared, "[]")) return true;
    const prefix = "Array[";
    const suffix = "]([])";
    if (declared.len < prefix.len + suffix.len) return false;
    if (!std.mem.startsWith(u8, declared, prefix)) return false;
    if (!std.mem.endsWith(u8, declared, suffix)) return false;
    return std.mem.eql(u8, declared[prefix.len .. declared.len - suffix.len], element);
}

fn emptyConstructorMatches(raw_type: []const u8, declared: []const u8) bool {
    if (!isEmptyCallText(raw_type, declared)) return false;
    if (type_rules.isVariantName(raw_type)) return false;
    if (std.mem.eql(u8, raw_type, "bool") or
        std.mem.eql(u8, raw_type, "int") or
        std.mem.eql(u8, raw_type, "float")) return false;
    if (std.mem.startsWith(u8, raw_type, "enum::") or
        std.mem.startsWith(u8, raw_type, "bitfield::")) return false;
    if (std.mem.eql(u8, raw_type, "String") or
        std.mem.eql(u8, raw_type, "StringName") or
        std.mem.eql(u8, raw_type, "NodePath")) return false;
    return true;
}

pub const Call = struct {
    name: []const u8,

    args: [max_math_arity][]const u8 = undefined,
    count: usize = 0,
};

fn parseCall(value: []const u8) ?Call {
    const open = std.mem.indexOfScalar(u8, value, '(') orelse return null;
    if (!std.mem.endsWith(u8, value, ")")) return null;
    const name = std.mem.trim(u8, value[0..open], " ");
    const body = value[open + 1 .. value.len - 1];
    var call = Call{ .name = name };
    var args = std.mem.splitScalar(u8, body, ',');
    while (args.next()) |arg| {
        if (call.count == call.args.len) return null;
        call.args[call.count] = std.mem.trim(u8, arg, " ");
        call.count += 1;
    }
    if (call.count == 1 and call.args[0].len == 0) call.count = 0;
    return call;
}

fn parseMathLiteral(raw_type: []const u8, value: []const u8) ?MathLiteral {
    const call = parseCall(value) orelse return null;
    if (!std.mem.eql(u8, call.name, raw_type)) return null;

    const kind: MathKind =
        if (std.mem.eql(u8, raw_type, "Color")) .color else if (std.mem.eql(u8, raw_type, "Vector2")) .vector2 else if (std.mem.eql(u8, raw_type, "Vector2i")) .vector2i else if (std.mem.eql(u8, raw_type, "Vector3")) .vector3 else if (std.mem.eql(u8, raw_type, "Vector3i")) .vector3i else if (std.mem.eql(u8, raw_type, "Vector4")) .vector4 else if (std.mem.eql(u8, raw_type, "Vector4i")) .vector4i else if (std.mem.eql(u8, raw_type, "Rect2")) .rect2 else if (std.mem.eql(u8, raw_type, "Rect2i")) .rect2i else if (std.mem.eql(u8, raw_type, "Transform2D")) .transform2d else if (std.mem.eql(u8, raw_type, "Transform3D")) .transform3d else return null;

    const expected = mathArity(kind);
    if (call.count != expected) return null;
    var literal = MathLiteral{ .kind = kind, .count = call.count };
    for (0..call.count) |index| literal.elements[index] = call.args[index];
    return literal;
}

fn isEmptyConstructorText(raw_type: []const u8, value: []const u8) bool {
    const call = parseCall(value) orelse return false;
    return call.count == 0 and std.mem.eql(u8, call.name, raw_type);
}

fn unquote(value: []const u8) ?[]const u8 {
    if (std.mem.startsWith(u8, value, "&\"") and std.mem.endsWith(u8, value, "\"")) {
        return value[2 .. value.len - 1];
    }
    if (std.mem.startsWith(u8, value, "\"") and std.mem.endsWith(u8, value, "\"")) {
        return value[1 .. value.len - 1];
    }
    return null;
}

fn isInteger(value: []const u8) bool {
    if (value.len == 0) return false;
    var index: usize = 0;
    if (value[0] == '-') index = 1;
    if (index == value.len) return false;
    while (index < value.len) : (index += 1) {
        if (!std.ascii.isDigit(value[index])) return false;
    }
    return true;
}

pub fn resultNeedsInit(raw: []const u8) bool {
    if (type_rules.isTypedArrayName(raw) or type_rules.isTypedDictionaryName(raw)) return true;

    const names_needing_init = [_][]const u8{
        "String",
        "StringName",
        "NodePath",
        "Callable",
        "Signal",
        "Dictionary",
        "Array",
        "PackedByteArray",
        "PackedInt32Array",
        "PackedInt64Array",
        "PackedFloat32Array",
        "PackedFloat64Array",
        "PackedStringArray",
        "PackedVector2Array",
        "PackedVector3Array",
        "PackedVector4Array",
        "PackedColorArray",
    };
    for (names_needing_init) |name| {
        if (std.mem.eql(u8, raw, name)) return true;
    }
    return false;
}

test "parseDefault covers the literal grammar once" {
    try std.testing.expectEqual(ScalarKind.boolean, parseDefault("bool", "true").?.scalar.kind);
    try std.testing.expectEqualStrings("0", parseDefault("int", "0").?.scalar.spelling);
    try std.testing.expectEqual(ScalarKind.float, parseDefault("float", "0.5").?.scalar.kind);
    try std.testing.expectEqualStrings("-1", parseDefault("enum::Node.Mode", "-1").?.enum_backing);
    try std.testing.expect(parseDefault("bitfield::Node.Flags", "0") != null);
    try std.testing.expect(parseDefault("enum::Node.Mode", "Node.MODE_A") == null);

    const math = parseDefault("Vector2", "Vector2(1, 2)").?.math;
    try std.testing.expectEqual(MathKind.vector2, math.kind);
    try std.testing.expectEqual(@as(usize, 2), math.count);
    try std.testing.expectEqualStrings("1", math.elements[0]);
    try std.testing.expect(parseDefault("Vector2", "Vector2(1, 2, 3)") == null);

    try std.testing.expectEqualStrings("hello", parseDefault("String", "&\"hello\"").?.string.contents.?);
    try std.testing.expectEqual(StringKind.string_name, parseDefault("StringName", "\"\"").?.string.kind);
    try std.testing.expect(parseDefault("String", "String()").?.string.contents == null);
    try std.testing.expect(parseDefault("NodePath", "NodePath()").?.node_path == null);
    try std.testing.expectEqualStrings("a/b", parseDefault("NodePath", "NodePath(\"a/b\")").?.node_path.?);
    try std.testing.expect(isFact(parseDefault("Variant", "null"), .variant_null));
    try std.testing.expectEqualStrings("42", parseDefault("Variant", "42").?.variant_integer);
    try std.testing.expect(isFact(parseDefault("Node", "null"), .null_pointer));
    try std.testing.expect(isFact(parseDefault("Array", "[]"), .empty_array));
    try std.testing.expect(isFact(parseDefault("Dictionary", "{}"), .empty_dictionary));
    try std.testing.expect(isFact(parseDefault("typedarray::Node", "Array[Node]([])"), .typed_array_empty));
    try std.testing.expect(isFact(parseDefault("RID", "RID()"), .empty_constructor));
    try std.testing.expect(isFact(parseDefault("AABB", "AABB()"), .empty_constructor));
    try std.testing.expect(parseDefault("NodePath", "NodePath.fromString(x)") == null);
}

test "parsed facts drive the shared policy" {
    try std.testing.expect(inlineEligible(parseDefault("bool", "true")));
    try std.testing.expect(inlineEligible(parseDefault("int", "0")));
    try std.testing.expect(inlineEligible(parseDefault("float", "0.0")));
    try std.testing.expect(inlineEligible(parseDefault("enum::Node.InternalMode", "0")));
    try std.testing.expect(inlineEligible(parseDefault("bitfield::ResourceSaver.SaverFlags", "0")));
    try std.testing.expect(inlineEligible(parseDefault("Color", "Color(1, 1, 1, 1)")));
    try std.testing.expect(inlineEligible(parseDefault("Vector2", "Vector2(0, 0)")));
    try std.testing.expect(inlineEligible(parseDefault("Rect2", "Rect2(0, 0, 1, 1)")));
    try std.testing.expect(!inlineEligible(parseDefault("String", "&\"\"")));
    try std.testing.expect(!inlineEligible(parseDefault("RID", "RID()")));
    try std.testing.expect(!inlineEligible(parseDefault("Transform2D", "Transform2D(1, 0, 0, 1, 0, 0)")));

    try std.testing.expect(!needsDeinit("String", parseDefault("String", "&\"hello\"")));
    try std.testing.expect(!needsDeinit("String", parseDefault("String", "String()")));
    try std.testing.expect(needsDeinit("String", parseDefault("String", "String(\"hello\")")));
    try std.testing.expect(!needsDeinit("StringName", parseDefault("StringName", "&\"hello\"")));
    try std.testing.expect(!needsDeinit("StringName", parseDefault("StringName", "StringName()")));
    try std.testing.expect(!needsDeinit("NodePath", parseDefault("NodePath", "NodePath()")));
    try std.testing.expect(!needsDeinit("NodePath", parseDefault("NodePath", "NodePath(\"Path/To/Node\")")));
    try std.testing.expect(needsDeinit("NodePath", parseDefault("NodePath", "NodePath.fromString(x)")));
    try std.testing.expect(needsDeinit("String", parseDefault("String", "String(\"temp\")")));

    try std.testing.expect(isEmptyConstructor(parseDefault("NodePath", "NodePath()")));
    try std.testing.expect(isEmptyConstructor(parseDefault("String", "String()")));
    try std.testing.expect(!isEmptyConstructor(parseDefault("String", "&\"x\"")));
    try std.testing.expect(!isEmptyConstructor(parseDefault("Vector2", "Vector2(1, 2)")));
}

test "math literal validation matches constructor arity" {
    try expectFactsOfMath("Vector2", "Vector2(1, 2)", .vector2, 2);
    try std.testing.expect(parseMathLiteral("Vector2", "Vector2(1, 2, 3)") == null);
    try std.testing.expect(parseMathLiteral("Vector2", "Vector3(1, 2)") == null);
    try std.testing.expect(parseMathLiteral("Color", "Color(1, 1, 1)") == null);
    try expectFactsOfMath("Transform2D", "Transform2D(1, 0, 0, 1, 0, 0)", .transform2d, 6);
    try expectFactsOfMath("Rect2i", "Rect2i(0, 0, 1, 1)", .rect2i, 4);
}

fn expectFactsOfMath(
    raw_type: []const u8,
    value: []const u8,
    kind: MathKind,
    count: usize,
) !void {
    const literal = parseDefault(raw_type, value).?.math;
    try std.testing.expectEqual(kind, literal.kind);
    try std.testing.expectEqual(count, literal.count);
}

test "stored facts match their raw type and declaration literal" {
    try std.testing.expect(factsMatchDeclaration("bool", parseDefault("bool", "true"), "true"));
    try std.testing.expect(factsMatchDeclaration("int", parseDefault("int", "-3"), "-3"));
    try std.testing.expect(factsMatchDeclaration("float", parseDefault("float", "1e-05"), "1e-05"));
    try std.testing.expect(factsMatchDeclaration("enum::Node.Mode", parseDefault("enum::Node.Mode", "3"), "3"));
    try std.testing.expect(factsMatchDeclaration("bitfield::Node.Flags", parseDefault("bitfield::Node.Flags", "0"), "0"));
    try std.testing.expect(factsMatchDeclaration("String", parseDefault("String", "&\"hello\""), "&\"hello\""));
    try std.testing.expect(factsMatchDeclaration("StringName", parseDefault("StringName", "\"x\""), "\"x\""));
    try std.testing.expect(factsMatchDeclaration("String", parseDefault("String", "String()"), "String()"));
    try std.testing.expect(factsMatchDeclaration("NodePath", parseDefault("NodePath", "NodePath()"), "NodePath()"));
    try std.testing.expect(factsMatchDeclaration("NodePath", parseDefault("NodePath", "NodePath(\"a/b\")"), "NodePath(\"a/b\")"));
    try std.testing.expect(factsMatchDeclaration("Vector2", parseDefault("Vector2", "Vector2(1, 2)"), "Vector2(1, 2)"));
    try std.testing.expect(factsMatchDeclaration("Rect2i", parseDefault("Rect2i", "Rect2i(0, 0, 1, 1)"), "Rect2i(0, 0, 1, 1)"));
    try std.testing.expect(factsMatchDeclaration("Variant", parseDefault("Variant", "null"), "null"));
    try std.testing.expect(factsMatchDeclaration("Variant", parseDefault("Variant", "42"), "42"));
    try std.testing.expect(factsMatchDeclaration("Node", parseDefault("Node", "null"), "null"));
    try std.testing.expect(factsMatchDeclaration("OpenXRStructureBase", parseDefault("OpenXRStructureBase", "null"), "null"));
    try std.testing.expect(factsMatchDeclaration("Array", parseDefault("Array", "[]"), "[]"));
    try std.testing.expect(factsMatchDeclaration("Dictionary", parseDefault("Dictionary", "{}"), "{}"));
    try std.testing.expect(factsMatchDeclaration("typedarray::Node", parseDefault("typedarray::Node", "Array[Node]([])"), "Array[Node]([])"));
    try std.testing.expect(factsMatchDeclaration("typedarray::StringName", parseDefault("typedarray::StringName", "[]"), "[]"));
    try std.testing.expect(factsMatchDeclaration("RID", parseDefault("RID", "RID()"), "RID()"));
    try std.testing.expect(factsMatchDeclaration("AABB", parseDefault("AABB", "AABB()"), "AABB()"));
    try std.testing.expect(factsMatchDeclaration("Vector2", parseDefault("Vector2", "Vector2()"), "Vector2()"));
    try std.testing.expect(factsMatchDeclaration("unsupported", null, "unsupported"));
}

test "corrupted default facts fail verification" {
    try std.testing.expect(!factsMatchDeclaration("int", .{ .scalar = .{ .kind = .integer, .spelling = "1" } }, "0"));

    try std.testing.expect(!factsMatchDeclaration("int", .{ .scalar = .{ .kind = .boolean, .spelling = "0" } }, "0"));

    try std.testing.expect(!factsMatchDeclaration("StringName", .{ .string = .{ .kind = .string, .contents = "hello" } }, "&\"hello\""));
    try std.testing.expect(!factsMatchDeclaration("String", .{ .string = .{ .kind = .string_name, .contents = "hello" } }, "&\"hello\""));

    try std.testing.expect(!factsMatchDeclaration("String", .{ .string = .{ .kind = .string, .contents = "other" } }, "&\"hello\""));

    try std.testing.expect(!factsMatchDeclaration("int", .{ .enum_backing = "3" }, "3"));
    try std.testing.expect(!factsMatchDeclaration("enum::Node.Mode", .{ .enum_backing = "3" }, "4"));
    try std.testing.expect(!factsMatchDeclaration("enum::Node.Mode", .{ .enum_backing = "Node.MODE_A" }, "Node.MODE_A"));

    try std.testing.expect(!factsMatchDeclaration("Vector2", testMath(.vector3, &.{ "1", "2", "3" }), "Vector2(1, 2, 3)"));
    try std.testing.expect(!factsMatchDeclaration("Vector2", testMath(.vector2, &.{ "2", "1" }), "Vector2(1, 2)"));
    try std.testing.expect(!factsMatchDeclaration("Vector2", testMath(.vector2, &.{ "1", "2" }), "Vector2(1, 2, 3)"));

    try std.testing.expect(!factsMatchDeclaration("int", .{ .variant_integer = "7" }, "7"));
    try std.testing.expect(!factsMatchDeclaration("Variant", .{ .variant_integer = "8" }, "7"));
    try std.testing.expect(!factsMatchDeclaration("int", .variant_null, "null"));

    try std.testing.expect(!factsMatchDeclaration("Variant", .null_pointer, "null"));
    try std.testing.expect(!factsMatchDeclaration("String", .null_pointer, "null"));
    try std.testing.expect(!factsMatchDeclaration("NodePath", .null_pointer, "null"));
    try std.testing.expect(!factsMatchDeclaration("enum::Node.Mode", .null_pointer, "null"));

    try std.testing.expect(!factsMatchDeclaration("Dictionary", .empty_array, "[]"));
    try std.testing.expect(!factsMatchDeclaration("Array", .empty_array, "[ ]"));
    try std.testing.expect(!factsMatchDeclaration("Array", .empty_dictionary, "{}"));
    try std.testing.expect(!factsMatchDeclaration("Array", .typed_array_empty, "Array[Node]([])"));
    try std.testing.expect(!factsMatchDeclaration("typedarray::Node", .typed_array_empty, "Array[Resource]([])"));

    try std.testing.expect(!factsMatchDeclaration("NodePath", .{ .node_path = "other" }, "NodePath(\"a/b\")"));
    try std.testing.expect(!factsMatchDeclaration("NodePath", .{ .node_path = null }, "NodePath(\"a/b\")"));

    try std.testing.expect(!factsMatchDeclaration("String", .empty_constructor, "String()"));
    try std.testing.expect(!factsMatchDeclaration("NodePath", .empty_constructor, "NodePath()"));
    try std.testing.expect(!factsMatchDeclaration("Variant", .empty_constructor, "Variant()"));
    try std.testing.expect(!factsMatchDeclaration("enum::Node.Mode", .empty_constructor, "enum::Node.Mode()"));
    try std.testing.expect(!factsMatchDeclaration("int", .empty_constructor, "int()"));

    try std.testing.expect(!factsMatchDeclaration("RID", .empty_constructor, "AABB()"));
}

fn testMath(kind: MathKind, elements: []const []const u8) ParsedDefault {
    var literal = MathLiteral{ .kind = kind, .count = elements.len };
    for (elements, 0..) |element, index| literal.elements[index] = element;
    return .{ .math = literal };
}

test "result initialization policy" {
    try std.testing.expect(resultNeedsInit("String"));
    try std.testing.expect(resultNeedsInit("typedarray::Node"));
    try std.testing.expect(!resultNeedsInit("int"));
    try std.testing.expect(!resultNeedsInit("Vector2"));
}

const std = @import("std");

const type_rules = @import("types/rules.zig");
