pub const default_custom_root = custom_code.default_root;

api: api_options.ApiOptions,
interface_json: []const u8,
output_dir: []const u8,

interface_import: []const u8 = "godot_interface",

cache_root: []const u8 = cache.default_root,

custom_root: []const u8 = default_custom_root,

/// Run-scoped custom-file cache; null reads the tree directly (tests that
/// construct options without a run).
custom_cache: ?*custom_code.Cache = null,

pub const BindgenOptions = @This();

pub const ApiOptions = api_options.ApiOptions;
pub const MemberInitialization = api_options.MemberInitialization;

pub fn parseFromArgs(args: []const [:0]const u8) !BindgenOptions {
    return .{
        .api = try ApiOptions.parseFromArgs(args),
        .interface_json = try cli.requiredAny(args, &.{ "--interface-json", "--interface_json" }),
        .output_dir = try cli.requiredAny(args, &.{ "--output-dir", "--output_dir", "--out-dir", "--out_dir" }),
        .interface_import = try cli.parseOptional(
            []const u8,
            args,
            &.{ "--interface-import", "--interface_import" },
            "godot_interface",
        ),
        .cache_root = try cli.parseOptional(
            []const u8,
            args,
            &.{ "--cache-root", "--cache_root" },
            cache.default_root,
        ),
        .custom_root = try cli.parseOptional(
            []const u8,
            args,
            &.{ "--custom-root", "--custom_root" },
            custom_code.default_root,
        ),
    };
}

pub fn format(self: BindgenOptions, writer: *Io.Writer) void {
    writer.print("Options:\n", .{}) catch {};
    writer.print("  --interface-json={s}\n", .{self.interface_json}) catch {};
    writer.print("  --extension-api-json={s}\n", .{self.api.extension_api_json}) catch {};
    writer.print("  --output-dir={s}\n", .{self.output_dir}) catch {};
    writer.print("  --cache-root={s}\n", .{self.cache_root}) catch {};
    writer.print("  --custom-root={s}\n", .{self.custom_root}) catch {};
    writer.print("  --builtin-build-conf={s}\n", .{@tagName(self.api.builtin_build_conf)}) catch {};
    writer.print("  --interface-import={s}\n", .{self.interface_import}) catch {};
    writer.print("  --member-initialization={s}\n", .{@tagName(self.api.member_initialization)}) catch {};
    writer.print("  --strip-deprecation={}\n", .{self.api.strip_deprecation}) catch {};
}

test "bindgen options parse a complete invocation" {
    const options = try BindgenOptions.parseFromArgs(&.{
        "--interface-json=in.json",
        "--extension-api-json=extension_api.json",
        "--out-dir=out",
        "--builtin-build-conf=double_32",
        "--member-initialization=zero",
        "--strip-deprecation=true",
        "--cache-root=cache",
    });
    try std.testing.expectEqualStrings("in.json", options.interface_json);
    try std.testing.expectEqualStrings("extension_api.json", options.api.extension_api_json);
    try std.testing.expectEqualStrings("out", options.output_dir);
    try std.testing.expectEqual(MemberInitialization.zero, options.api.member_initialization);
    try std.testing.expectEqual(BuildConfiguration.double_32, options.api.builtin_build_conf);
    try std.testing.expect(options.api.strip_deprecation);
    try std.testing.expectEqualStrings("cache", options.cache_root);
    try std.testing.expectEqualStrings("generator/bindgen/custom", options.custom_root);
}

test "bindgen options defaults and legacy underscores" {
    const options = try BindgenOptions.parseFromArgs(&.{
        "--interface_json=in.json",
        "--extension_api_json=extension_api.json",
        "--output_dir=out",
    });
    try std.testing.expectEqualStrings("godot_interface", options.interface_import);
    try std.testing.expectEqual(MemberInitialization.none, options.api.member_initialization);
    try std.testing.expectEqual(BuildConfiguration.float_64, options.api.builtin_build_conf);
    try std.testing.expectEqualStrings(cache.default_root, options.cache_root);
    try std.testing.expectEqualStrings(custom_code.default_root, options.custom_root);
}

test "bindgen option formatting uses canonical kebab-case" {
    const options = try BindgenOptions.parseFromArgs(&.{
        "--interface-json=in.json",
        "--extension-api-json=extension_api.json",
        "--output-dir=out",
    });
    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    options.format(&aw.writer);
    try std.testing.expect(std.mem.indexOf(u8, aw.writer.buffered(), "--output-dir=out") != null);
    try std.testing.expect(std.mem.indexOf(u8, aw.writer.buffered(), "--member-initialization=none") != null);
    try std.testing.expect(std.mem.indexOf(u8, aw.writer.buffered(), "--cache-root=.zig-cache") != null);
    try std.testing.expect(std.mem.indexOf(u8, aw.writer.buffered(), "--custom-root=generator/bindgen/custom") != null);
}

test "bindgen options parse an injected custom root" {
    const options = try BindgenOptions.parseFromArgs(&.{
        "--interface-json=in.json",
        "--extension-api-json=extension_api.json",
        "--output-dir=out",
        "--custom-root=/tmp/test-custom",
    });
    try std.testing.expectEqualStrings("/tmp/test-custom", options.custom_root);
}

const std = @import("std");
const Io = std.Io;

const cache = @import("../cache.zig");
const cli_mod = @import("../cli.zig");
const api_options = cli_mod.api_options;
const cli = cli_mod.cli;
const model = @import("../model.zig");
const custom_code = @import("custom.zig");
const BuildConfiguration = model.build_configuration.BuildConfiguration;
