pub const ValueCounts = struct {
    void: usize = 0,
    boolean: usize = 0,
    int: usize = 0,
    float: usize = 0,
    variant: usize = 0,
    typed_array: usize = 0,
    typed_dictionary: usize = 0,
    enum_ref: usize = 0,
    named: usize = 0,
};

pub const PointerCounts = struct {
    class: usize = 0,
    native: usize = 0,
    primitive: usize = 0,
    /// Raw C spellings outside the Godot semantic model; the resolver renders
    /// them as C types, not as opaque pointers.
    raw_c: usize = 0,
    unresolved: usize = 0,
};

pub const Report = struct {
    spellings: usize = 0,

    values: ValueCounts = .{},

    pointers: PointerCounts = .{},

    unresolved: []const []const u8 = &.{},
};

pub fn analyze(
    arena: Allocator,
    api: ExtensionApiJson,
    interface: interface_types.Types,
) !Report {
    var walker = Walker{
        .arena = arena,
        .api = api,
        .interface = interface,
        .report = .{},
        .unresolved = .empty,
    };
    try walker.walk();

    var report = walker.report;
    report.unresolved = try sortedUnique(arena, walker.unresolved.items);
    return report;
}

pub fn writeSummary(writer: *Io.Writer, report: Report) !void {
    const values = report.values;
    const pointers = report.pointers;
    try writer.print(
        "type coverage: spellings={d}; values[void={d} bool={d} int={d} float={d} variant={d} " ++
            "array={d} dictionary={d} enum={d} named={d}]; " ++
            "pointers[class={d} native={d} primitive={d} raw_c={d} unresolved={d}]",
        .{
            report.spellings,
            values.void,
            values.boolean,
            values.int,
            values.float,
            values.variant,
            values.typed_array,
            values.typed_dictionary,
            values.enum_ref,
            values.named,
            pointers.class,
            pointers.native,
            pointers.primitive,
            pointers.raw_c,
            pointers.unresolved,
        },
    );
}

pub fn log(report: Report) void {
    var buffer: [512]u8 = undefined;
    var writer: Io.Writer = .fixed(&buffer);
    writeSummary(&writer, report) catch return;
    std.log.info("{s}", .{writer.buffered()});
}

pub fn logReport(arena: Allocator, api: ExtensionApiJson, interface: interface_types.Types) !void {
    log(try analyze(arena, api, interface));
}

const Walker = struct {
    arena: Allocator,
    api: ExtensionApiJson,
    interface: interface_types.Types,
    report: Report,
    unresolved: std.ArrayList([]const u8),

    fn walk(self: *Walker) !void {
        for (self.api.classes) |class| {
            for (class.methods) |method| {
                if (method.return_value) |return_value| try self.add(return_value.type);
                for (method.arguments) |argument| try self.add(argument.type);
            }
            for (class.signals) |signal| {
                for (signal.arguments) |argument| try self.add(argument.type);
            }
            for (class.properties) |property| try self.add(property.type);
        }

        for (self.api.builtin_classes) |builtin| {
            for (builtin.members) |member| try self.add(member.type);
            for (builtin.methods) |method| {
                try self.add(method.return_type);
                for (method.arguments) |argument| try self.add(argument.type);
            }
            for (builtin.constructors) |constructor| {
                for (constructor.arguments) |argument| try self.add(argument.type);
            }
            for (builtin.operators) |operator| {
                if (operator.right_type) |right_type| try self.add(right_type);
                try self.add(operator.return_type);
            }
        }

        for (self.api.utility_functions) |utility| {
            if (utility.return_type) |return_type| try self.add(return_type);
            for (utility.arguments) |argument| try self.add(argument.type);
        }

        for (self.api.native_structures) |structure| {
            var members = std.mem.splitScalar(u8, structure.format, ';');
            while (members.next()) |member| {
                const raw = try nativeMemberType(self.arena, member) orelse continue;
                try self.add(raw);
            }
        }
    }

    fn add(self: *Walker, raw: []const u8) !void {
        const spelling = type_rules.split(raw);
        self.report.spellings += 1;

        if (spelling.pointer_depth == 0) {
            switch (spelling.base) {
                .void => self.report.values.void += 1,
                .boolean => self.report.values.boolean += 1,
                .int => self.report.values.int += 1,
                .float => self.report.values.float += 1,
                .variant => self.report.values.variant += 1,
                .typed_array => self.report.values.typed_array += 1,
                .typed_dictionary => self.report.values.typed_dictionary += 1,
                .enum_ref => self.report.values.enum_ref += 1,
                .named => self.report.values.named += 1,
            }
            return;
        }

        switch (spelling.base) {
            .named => |name| {
                if (self.api.hasClass(name)) {
                    self.report.pointers.class += 1;
                    return;
                }
                if (self.api.hasNativeStructure(name)) {
                    self.report.pointers.native += 1;
                    return;
                }
            },
            else => {},
        }
        if (type_rules.primitivePointerTarget(spelling) != null) {
            self.report.pointers.primitive += 1;
            return;
        }

        const trimmed = std.mem.trim(u8, raw, " ");
        // Multi-level C pointers and named interface C types are C-level
        // pointers, not Godot semantic types.
        const interface_named = switch (spelling.base) {
            .named => |name| self.interface.get(name) != null,
            else => false,
        };
        if (spelling.pointer_depth >= 2 or interface_named) {
            self.report.pointers.raw_c += 1;
            return;
        }

        self.report.pointers.unresolved += 1;
        try self.unresolved.append(self.arena, trimmed);
    }
};

fn nativeMemberType(arena: Allocator, text: []const u8) !?[]const u8 {
    var member = std.mem.trim(u8, text, " \r\n");
    if (member.len == 0) return null;
    if (std.mem.indexOfScalar(u8, member, '=')) |equals| {
        member = std.mem.trim(u8, member[0..equals], " ");
    }
    if (member.len == 0) return null;
    if (std.mem.endsWith(u8, member, "]")) {
        if (std.mem.lastIndexOfScalar(u8, member, '[')) |open| {
            member = std.mem.trim(u8, member[0..open], " ");
        }
    }
    if (member.len == 0) return null;

    if (std.mem.indexOfScalar(u8, member, '*')) |star| {
        const raw_type = std.mem.trim(u8, member[0..star], " ");
        if (raw_type.len == 0) return null;
        return try std.fmt.allocPrint(arena, "{s}*", .{raw_type});
    }

    const space = std.mem.lastIndexOfScalar(u8, member, ' ') orelse return null;
    const raw_type = std.mem.trim(u8, member[0..space], " ");
    if (raw_type.len == 0) return null;
    return raw_type;
}

fn sortedUnique(arena: Allocator, items: []const []const u8) ![]const []const u8 {
    if (items.len == 0) return &.{};
    const sorted = try arena.dupe([]const u8, items);
    std.mem.sort([]const u8, sorted, {}, stringLessThan);

    var unique_len: usize = 1;
    for (sorted[1..]) |item| {
        if (std.mem.eql(u8, item, sorted[unique_len - 1])) continue;
        sorted[unique_len] = item;
        unique_len += 1;
    }
    return sorted[0..unique_len];
}

fn stringLessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

test "analyze counts every API model type source" {
    const src =
        \\{
        \\  "classes": [
        \\    {"name": "Node",
        \\     "methods": [{"name": "get", "return_value": {"type": "const uint8_t*"},
        \\                  "arguments": [{"name": "a", "type": "Node*"}, {"name": "b", "type": "int"}]}],
        \\     "signals": [{"name": "changed", "arguments": [{"name": "c", "type": "AudioFrame*"}]}],
        \\     "properties": [{"name": "x", "type": "float"}]},
        \\    {"name": "Object"}
        \\  ],
        \\  "builtin_classes": [
        \\    {"name": "String",
        \\     "members": [{"name": "m", "type": "typedarray::String"}],
        \\     "methods": [{"name": "size", "return_type": "int",
        \\                  "arguments": [{"name": "d", "type": "enum::Error"}]}],
        \\     "constructors": [{"index": 0, "arguments": [{"name": "e", "type": "StringName"}]}],
        \\     "operators": [{"name": "==", "right_type": "String", "return_type": "bool"}]}
        \\  ],
        \\  "utility_functions": [
        \\    {"name": "u", "return_type": "float", "category": "math",
        \\     "arguments": [{"name": "f", "type": "typeddictionary::String;Variant"}]}
        \\  ],
        \\  "native_structures": [
        \\    {"name": "AudioFrame", "format": "Object *collider;int count = 0;uint8_t bytes[4];int32_t index"}
        \\  ]
        \\}
    ;

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try ExtensionApiJson.parse(arena, src);
    const report = try analyze(arena, parsed.value, .{});

    try std.testing.expectEqual(@as(usize, 17), report.spellings);
    try std.testing.expectEqual(@as(usize, 0), report.values.void);
    try std.testing.expectEqual(@as(usize, 1), report.values.boolean);
    try std.testing.expectEqual(@as(usize, 3), report.values.int);
    try std.testing.expectEqual(@as(usize, 2), report.values.float);
    try std.testing.expectEqual(@as(usize, 0), report.values.variant);
    try std.testing.expectEqual(@as(usize, 1), report.values.typed_array);
    try std.testing.expectEqual(@as(usize, 1), report.values.typed_dictionary);
    try std.testing.expectEqual(@as(usize, 1), report.values.enum_ref);
    try std.testing.expectEqual(@as(usize, 4), report.values.named);
    try std.testing.expectEqual(@as(usize, 2), report.pointers.class);
    try std.testing.expectEqual(@as(usize, 1), report.pointers.native);
    try std.testing.expectEqual(@as(usize, 1), report.pointers.primitive);
    try std.testing.expectEqual(@as(usize, 0), report.pointers.raw_c);
    try std.testing.expectEqual(@as(usize, 0), report.pointers.unresolved);
    try std.testing.expectEqual(@as(usize, 0), report.unresolved.len);
}

test "analyze separates raw C and unresolved pointer spellings" {
    const src =
        \\{
        \\  "classes": [
        \\    {"name": "Node",
        \\     "methods": [{"name": "pull", "arguments": [
        \\       {"name": "a", "type": "const uint8_t **"},
        \\       {"name": "b", "type": "const GDExtensionInitializationFunction*"},
        \\       {"name": "c", "type": "const MissingThing*"},
        \\       {"name": "d", "type": "const MissingThing*"}
        \\     ]}]}
        \\  ]
        \\}
    ;

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const interface_decls = [_]InterfaceJson.TypeDecl{
        .{ .name = "GDExtensionInitializationFunction", .data = .{ .function = .{ .arguments = &.{} } } },
    };
    const parsed = try ExtensionApiJson.parse(arena, src);
    const report = try analyze(arena, parsed.value, try interface_types.Types.init(arena, &interface_decls));

    try std.testing.expectEqual(@as(usize, 4), report.spellings);
    try std.testing.expectEqual(@as(usize, 2), report.pointers.raw_c);
    try std.testing.expectEqual(@as(usize, 2), report.pointers.unresolved);
    try std.testing.expectEqual(@as(usize, 1), report.unresolved.len);
    try std.testing.expectEqualStrings("const MissingThing*", report.unresolved[0]);
}

test "summary is one deterministic counts-only line" {
    const src =
        \\{
        \\  "classes": [{"name": "Node", "methods": [{"name": "m", "return_value": {"type": "Node*"}}]}],
        \\  "native_structures": [{"name": "AudioFrame", "format": "int x"}]
        \\}
    ;

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try ExtensionApiJson.parse(arena, src);
    const report = try analyze(arena, parsed.value, .{});

    var output: Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    try writeSummary(&output.writer, report);

    try std.testing.expectEqualStrings(
        "type coverage: spellings=2; values[void=0 bool=0 int=1 float=0 variant=0 " ++
            "array=0 dictionary=0 enum=0 named=0]; " ++
            "pointers[class=1 native=0 primitive=0 raw_c=0 unresolved=0]",
        output.writer.buffered(),
    );
}

test "native structure format members are classified best effort" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    try std.testing.expectEqualStrings("Object*", (try nativeMemberType(arena, "Object *collider")).?);
    try std.testing.expectEqualStrings(
        "PhysicsServer3DExtensionMotionCollision",
        (try nativeMemberType(arena, "PhysicsServer3DExtensionMotionCollision collisions[32]")).?,
    );
    try std.testing.expectEqualStrings("int", (try nativeMemberType(arena, "int start = -1")).?);
    try std.testing.expectEqualStrings(
        "TextServer::Direction",
        (try nativeMemberType(arena, "TextServer::Direction leading_direction")).?,
    );
    try std.testing.expectEqualStrings("uint8_t", (try nativeMemberType(arena, "uint8_t bytes[4]")).?);
    try std.testing.expect((try nativeMemberType(arena, "   ")) == null);
}

const std = @import("std");
const Allocator = std.mem.Allocator;

const InterfaceJson = @import("../input/InterfaceJson.zig");
const interface_types = @import("interface_types.zig");
const Io = std.Io;

const ExtensionApiJson = @import("../input/ExtensionApiJson.zig");
const type_rules = @import("type_rules.zig");
