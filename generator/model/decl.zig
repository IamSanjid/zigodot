pub const Kind = enum {
    builtin,
    class,
    global_constant,
    global_enum,
    native_structure,
    singleton,
    utility_function,
};

pub fn DeclarationUnion(
    comptime Builtin: type,
    comptime Class: type,
    comptime GlobalConstant: type,
    comptime GlobalEnum: type,
    comptime NativeStructure: type,
    comptime Singleton: type,
    comptime UtilityFunction: type,
) type {
    return union(Kind) {
        builtin: *const Builtin,
        class: *const Class,
        global_constant: *const GlobalConstant,
        global_enum: *const GlobalEnum,
        native_structure: *const NativeStructure,
        singleton: *const Singleton,
        utility_function: *const UtilityFunction,
    };
}

pub fn buildList(
    arena: Allocator,
    comptime Declaration: type,
    comptime Sources: type,
    sources: Sources,
) ![]const Declaration {
    assertDeclarationUnion(Declaration);
    assertSources(Declaration, Sources);

    const tag_names = @typeInfo(Kind).@"enum".field_names;
    var total: usize = 0;
    inline for (tag_names) |tag_name| total += @field(sources, tag_name).len;

    const declarations = try arena.alloc(Declaration, total);
    var index: usize = 0;
    inline for (tag_names) |tag_name| {
        for (@field(sources, tag_name)) |*element| {
            declarations[index] = @unionInit(Declaration, tag_name, element);
            index += 1;
        }
    }
    return declarations;
}

pub fn verifyList(
    comptime Declaration: type,
    comptime Sources: type,
    declarations: []const Declaration,
    sources: Sources,
) plan_verify.Error!void {
    assertDeclarationUnion(Declaration);
    assertSources(Declaration, Sources);

    const tag_names = @typeInfo(Kind).@"enum".field_names;
    var counts: [tag_names.len]usize = @splat(0);
    var previous: ?Kind = null;
    for (declarations) |declaration| {
        const kind: Kind = std.meta.activeTag(declaration);
        if (previous) |previous_kind| {
            if (@backingInt(kind) < @backingInt(previous_kind)) {
                common_verify.report(
                    "plan declarations leave emission order: `{s}` follows `{s}`",
                    .{ @tagName(kind), @tagName(previous_kind) },
                );
                return error.DeclarationMismatch;
            }
        }
        previous = kind;

        switch (declaration) {
            inline else => |pointer, tag| {
                const source = @field(sources, @tagName(tag));
                const index = counts[@backingInt(tag)];
                if (index >= source.len) {
                    common_verify.report(
                        "plan declarations: `{s}` entry {d} has no planned element",
                        .{ @tagName(tag), index },
                    );
                    return error.DeclarationMismatch;
                }
                if (pointer != &source[index]) {
                    common_verify.report(
                        "plan declarations: `{s}` entry {d} does not point at the planned element",
                        .{ @tagName(tag), index },
                    );
                    return error.DeclarationMismatch;
                }
                counts[@backingInt(tag)] = index + 1;
            },
        }
    }

    var expected_total: usize = 0;
    inline for (tag_names) |tag_name| {
        const kind: Kind = @field(Kind, tag_name);
        const source = @field(sources, tag_name);
        expected_total += source.len;
        if (counts[@backingInt(kind)] != source.len) {
            common_verify.report(
                "plan declarations: {d} `{s}` entries, planned array has {d}",
                .{ counts[@backingInt(kind)], tag_name, source.len },
            );
            return error.PlanCoverageMismatch;
        }
    }
    if (declarations.len != expected_total) {
        common_verify.report(
            "plan declarations: {d} entries, planned arrays have {d}",
            .{ declarations.len, expected_total },
        );
        return error.PlanCoverageMismatch;
    }
}

fn assertDeclarationUnion(comptime Declaration: type) void {
    comptime {
        switch (@typeInfo(Declaration)) {
            .@"union" => |info| {
                const tag_type = info.tag_type orelse
                    @compileError("declaration lists must be tagged unions over model.decl.Kind");
                if (tag_type != Kind) {
                    @compileError("declaration lists must be tagged unions over model.decl.Kind");
                }
            },
            else => @compileError("declaration lists must be tagged unions over model.decl.Kind"),
        }
    }
}

fn assertSources(comptime Declaration: type, comptime Sources: type) void {
    comptime {
        const tag_names = @typeInfo(Kind).@"enum".field_names;
        const source_struct = switch (@typeInfo(Sources)) {
            .@"struct" => |info| info,
            else => @compileError("plan sources must be a struct with one slice field per model.decl.Kind"),
        };
        const declaration_union = switch (@typeInfo(Declaration)) {
            .@"union" => |info| info,
            else => @compileError("declaration lists must be tagged unions over model.decl.Kind"),
        };
        if (source_struct.field_names.len != tag_names.len or
            declaration_union.field_names.len != tag_names.len)
        {
            @compileError("plan sources and declaration lists must cover every model.decl.Kind tag");
        }
        for (tag_names, 0..) |tag_name, index| {
            if (!std.mem.eql(u8, source_struct.field_names[index], tag_name) or
                !std.mem.eql(u8, declaration_union.field_names[index], tag_name))
            {
                @compileError("plan sources and declaration lists must match model.decl.Kind tags in order");
            }
            const source_pointer = switch (@typeInfo(source_struct.field_types[index])) {
                .pointer => |info| info,
                else => @compileError("plan sources fields must be const slices of declaration payloads"),
            };
            const declaration_pointer = switch (@typeInfo(declaration_union.field_types[index])) {
                .pointer => |info| info,
                else => @compileError("declaration lists must hold pointers to planned records"),
            };
            if (source_pointer.size != .slice or
                !source_pointer.attrs.@"const" or
                source_pointer.sentinel_ptr != null or
                declaration_pointer.size != .one or
                !declaration_pointer.attrs.@"const" or
                declaration_pointer.sentinel_ptr != null or
                source_pointer.child != declaration_pointer.child)
            {
                @compileError("plan sources fields must be const slices of the declaration payload types");
            }
        }
    }
}

test "declaration kinds name the generated declaration categories" {
    const expected = [_][]const u8{
        "builtin",
        "class",
        "global_constant",
        "global_enum",
        "native_structure",
        "singleton",
        "utility_function",
    };
    const field_names = @typeInfo(Kind).@"enum".field_names;
    try std.testing.expectEqual(expected.len, field_names.len);
    for (expected, field_names) |name, field_name| {
        try std.testing.expectEqualStrings(name, field_name);
    }
}

const TestPayload = struct {
    name: []const u8,
};

const TestDeclaration = union(Kind) {
    builtin: *const TestPayload,
    class: *const TestPayload,
    global_constant: *const TestPayload,
    global_enum: *const TestPayload,
    native_structure: *const TestPayload,
    singleton: *const TestPayload,
    utility_function: *const TestPayload,
};

const TestSources = struct {
    builtin: []const TestPayload,
    class: []const TestPayload,
    global_constant: []const TestPayload,
    global_enum: []const TestPayload,
    native_structure: []const TestPayload,
    singleton: []const TestPayload,
    utility_function: []const TestPayload,
};

test "declaration lists cover planned arrays in emission order" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const builtins: []const TestPayload = try arena.dupe(TestPayload, &.{ .{ .name = "a" }, .{ .name = "b" } });
    const classes: []const TestPayload = try arena.dupe(TestPayload, &.{.{ .name = "c" }});
    const constants: []const TestPayload = try arena.dupe(TestPayload, &.{.{ .name = "constant" }});
    const enums: []const TestPayload = &.{};
    const native_structures: []const TestPayload = try arena.dupe(TestPayload, &.{.{ .name = "native" }});
    const singletons: []const TestPayload = try arena.dupe(TestPayload, &.{.{ .name = "singleton" }});
    const utilities: []const TestPayload = try arena.dupe(TestPayload, &.{.{ .name = "utility" }});

    const sources: TestSources = .{
        .builtin = builtins,
        .class = classes,
        .global_constant = constants,
        .global_enum = enums,
        .native_structure = native_structures,
        .singleton = singletons,
        .utility_function = utilities,
    };

    const declarations = try buildList(arena, TestDeclaration, TestSources, sources);
    try std.testing.expectEqual(@as(usize, 7), declarations.len);
    try verifyList(TestDeclaration, TestSources, declarations, sources);

    var counts: [@typeInfo(Kind).@"enum".field_names.len]usize = @splat(0);
    for (declarations) |declaration| {
        const kind: Kind = switch (declaration) {
            .builtin => .builtin,
            .class => .class,
            .global_constant => .global_constant,
            .global_enum => .global_enum,
            .native_structure => .native_structure,
            .singleton => .singleton,
            .utility_function => .utility_function,
        };
        counts[@backingInt(kind)] += 1;
    }
    try std.testing.expectEqual(@as(usize, 2), counts[@backingInt(Kind.builtin)]);
    try std.testing.expectEqual(@as(usize, 1), counts[@backingInt(Kind.class)]);
    try std.testing.expectEqual(@as(usize, 1), counts[@backingInt(Kind.global_constant)]);
    try std.testing.expectEqual(@as(usize, 0), counts[@backingInt(Kind.global_enum)]);
    try std.testing.expectEqual(@as(usize, 1), counts[@backingInt(Kind.native_structure)]);
    try std.testing.expectEqual(@as(usize, 1), counts[@backingInt(Kind.singleton)]);
    try std.testing.expectEqual(@as(usize, 1), counts[@backingInt(Kind.utility_function)]);

    const missing = try arena.dupe(TestDeclaration, declarations);
    try std.testing.expectError(
        error.PlanCoverageMismatch,
        verifyList(TestDeclaration, TestSources, missing[0 .. missing.len - 1], sources),
    );

    const repeated = try arena.dupe(TestDeclaration, declarations);
    repeated[1] = repeated[0];
    try std.testing.expectError(error.DeclarationMismatch, verifyList(TestDeclaration, TestSources, repeated, sources));

    const reordered = try arena.dupe(TestDeclaration, declarations);
    reordered[0] = reordered[2];
    reordered[2] = declarations[0];
    try std.testing.expectError(error.DeclarationMismatch, verifyList(TestDeclaration, TestSources, reordered, sources));
}

const std = @import("std");
const Allocator = std.mem.Allocator;

const common_verify = @import("verify/common.zig");
const plan_verify = @import("verify/plan.zig");
