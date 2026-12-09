pub const Api = struct {
    schema: Schema,

    config: BuildConfiguration,

    catalog: []const BuiltinCatalog.Entry,

    resolver: TypeResolver,

    header_report: api_version.HeaderReport,

    pub fn init(
        arena: Allocator,
        schema: Schema,
        config: BuildConfiguration,
        catalog: []const BuiltinCatalog.Entry,
    ) !Api {
        return initWithInterface(arena, schema, config, catalog, .{});
    }

    /// `resolver_config` supplies the backend's import namespace and the C
    /// declarations of `gdextension_interface.json`.
    pub fn initWithInterface(
        arena: Allocator,
        schema: Schema,
        config: BuildConfiguration,
        catalog: []const BuiltinCatalog.Entry,
        resolver_config: TypeResolver.Config,
    ) !Api {
        const header_report = api_version.validate(schema.header, config, true) catch |err| {
            diagnostics.emit(.{
                .code = .header_rejected,
                .detail = std.fmt.allocPrint(
                    arena,
                    "extension_api.json header rejected: {s}",
                    .{@errorName(err)},
                ) catch "extension_api.json header rejected",
                .provenance = .{
                    .input = .extension_api_json,
                    .schema_path = "header",
                    .declaration = .{ .kind = .header },
                },
                .err_name = @errorName(err),
            });
            return err;
        };
        api_version.warnIfUntested(schema.header, header_report);
        try type_coverage.logReport(arena, schema, resolver_config.interface);

        return .{
            .schema = schema,
            .config = config,
            .catalog = catalog,
            .resolver = try TypeResolver.initFor(
                arena,
                schema,
                config.realTypeName(),
                try BuiltinCatalog.names(arena, catalog),
                resolver_config,
            ),
            .header_report = header_report,
        };
    }
};

test "init assembles schema, config, catalog, and resolver" {
    const src =
        \\{
        \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
        \\  "builtin_class_sizes": [
        \\    {
        \\      "build_configuration": "float_64",
        \\      "sizes": [
        \\        { "name": "String", "size": 8 },
        \\        { "name": "StringName", "size": 8 },
        \\        { "name": "Array", "size": 0 }
        \\      ]
        \\    }
        \\  ],
        \\  "builtin_classes": [
        \\    { "name": "String" },
        \\    { "name": "StringName" },
        \\    { "name": "Array" }
        \\  ]
        \\}
    ;

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try Schema.parse(arena, src);
    const catalog = try BuiltinCatalog.collect(arena, parsed.value, .float_64);

    const api = try Api.init(arena, parsed.value, .float_64, catalog);

    try std.testing.expectEqual(BuildConfiguration.float_64, api.config);
    try std.testing.expectEqual(@as(usize, 2), api.catalog.len);
    try std.testing.expectEqualStrings("String", api.catalog[0].name);
    try std.testing.expectEqualStrings("StringName", api.catalog[1].name);
    try std.testing.expectEqualStrings("f32", api.resolver.real_type);
    try std.testing.expectEqual(@as(usize, 2), api.resolver.builtin_names.len);
    try std.testing.expectEqualStrings("String", api.resolver.builtin_names[0]);
    try std.testing.expectEqualStrings("StringName", api.resolver.builtin_names[1]);
    try std.testing.expect(!api.header_report.version_outside_tested);
    try std.testing.expectEqualStrings("single", api.schema.header.?.precision);
}

test "init accepts an untested newer minor and records the header report" {
    const src =
        \\{
        \\  "header": { "version_major": 4, "version_minor": 9, "precision": "single" },
        \\  "builtin_class_sizes": [
        \\    { "build_configuration": "float_64", "sizes": [] }
        \\  ]
        \\}
    ;

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try Schema.parse(arena, src);

    const api = try Api.init(arena, parsed.value, .float_64, &.{});

    try std.testing.expect(api.header_report.version_outside_tested);
    try std.testing.expectEqual(@as(usize, 0), api.catalog.len);
    try std.testing.expectEqual(@as(usize, 0), api.resolver.builtin_names.len);
}

const std = @import("std");
const Allocator = std.mem.Allocator;

const diagnostics = @import("../diagnostics.zig");
const api_version = @import("api_version.zig");
const BuildConfiguration = @import("build_configuration.zig").BuildConfiguration;
const BuiltinCatalog = @import("builtin_catalog.zig");
const type_coverage = @import("types/coverage.zig");
const TypeResolver = @import("types/resolver.zig").TypeResolver;

pub const Schema = @import("../input/ExtensionApiJson.zig");

pub const Class = Schema.Class;
pub const BuiltinClass = Schema.BuiltinClass;
pub const Method = Schema.Method;
pub const Argument = Schema.Argument;
pub const Constructor = Schema.Constructor;
pub const Operator = Schema.Operator;
pub const ClassMethod = Schema.ClassMethod;
pub const ReturnSpec = Schema.ReturnSpec;
pub const ClassSignal = Schema.ClassSignal;
pub const ClassProperty = Schema.ClassProperty;
pub const ClassConstant = Schema.ClassConstant;
pub const GlobalConstant = Schema.GlobalConstant;
pub const GlobalEnum = Schema.GlobalEnum;
pub const GlobalEnumMember = Schema.GlobalEnumMember;
pub const Singleton = Schema.Singleton;
pub const UtilityFunction = Schema.UtilityFunction;
pub const NativeStructure = Schema.NativeStructure;
pub const Member = Schema.Member;
pub const MemberOffset = Schema.MemberOffset;
pub const Size = Schema.Size;
pub const ClassOffsets = Schema.ClassOffsets;
