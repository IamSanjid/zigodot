pub const default_custom_root = custom_code.default_root;

api: api_options.ApiOptions,
output_dir: []const u8,

bindings_module: []const u8 = "bindings",

/// Interface declarations used to spell C types that leak into the extension
/// API; absent means those spellings fail closed.
interface_json: ?[]const u8 = null,

cache_root: []const u8 = cache.default_root,

custom_root: []const u8 = default_custom_root,

/// Run-scoped custom-file cache; null reads the tree directly (tests that
/// construct options without a run).
custom_cache: ?*custom_code.Cache = null,

pub const CodegenOptions = @This();

pub const ApiOptions = api_options.ApiOptions;
pub const MemberInitialization = api_options.MemberInitialization;

pub fn parseFromArgs(args: []const [:0]const u8) !CodegenOptions {
    return .{
        .api = try ApiOptions.parseFromArgs(args),
        .output_dir = try cli.requiredAny(args, &.{ "--output-dir", "--output_dir", "--out-dir", "--out_dir" }),
        .bindings_module = try cli.parseOptional(
            []const u8,
            args,
            &.{ "--bindings-module", "--bindings_module" },
            "bindings",
        ),
        .interface_json = try cli.parseOptional(
            ?[]const u8,
            args,
            &.{ "--interface-json", "--interface_json" },
            null,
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

pub fn format(self: CodegenOptions, writer: *Io.Writer) void {
    writer.print("Options:\n", .{}) catch {};
    writer.print("  --extension-api-json={s}\n", .{self.api.extension_api_json}) catch {};
    writer.print("  --output-dir={s}\n", .{self.output_dir}) catch {};
    writer.print("  --cache-root={s}\n", .{self.cache_root}) catch {};
    writer.print("  --custom-root={s}\n", .{self.custom_root}) catch {};
    writer.print("  --bindings-module={s}\n", .{self.bindings_module}) catch {};
    if (self.interface_json) |path| writer.print("  --interface-json={s}\n", .{path}) catch {};
    writer.print("  --builtin-build-conf={s}\n", .{@tagName(self.api.builtin_build_conf)}) catch {};
    writer.print("  --member-initialization={s}\n", .{@tagName(self.api.member_initialization)}) catch {};
    writer.print("  --strip-deprecation={}\n", .{self.api.strip_deprecation}) catch {};
}

test "codegen options parse the canonical invocation" {
    const options = try CodegenOptions.parseFromArgs(&.{
        "--extension-api-json=extension_api.json",
        "--out-dir=auto",
        "--bindings-module=bindings",
        "--cache-root=cache",
        "--custom-root=custom",
    });
    try std.testing.expectEqualStrings("auto", options.output_dir);
    try std.testing.expectEqualStrings("bindings", options.bindings_module);
    try std.testing.expectEqualStrings("cache", options.cache_root);
    try std.testing.expectEqualStrings("custom", options.custom_root);
}

test "codegen options default module names" {
    const options = try CodegenOptions.parseFromArgs(&.{
        "--extension-api-json=extension_api.json",
        "--output-dir=auto",
    });
    try std.testing.expectEqualStrings("bindings", options.bindings_module);
    try std.testing.expectEqualStrings(cache.default_root, options.cache_root);
    try std.testing.expectEqualStrings(custom_code.default_root, options.custom_root);
}

const std = @import("std");
const Io = std.Io;

const cache = @import("../cache.zig");
const cli_mod = @import("../cli.zig");
const api_options = cli_mod.api_options;
const cli = cli_mod.cli;
const custom_code = @import("custom.zig");
