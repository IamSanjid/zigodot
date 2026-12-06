pub const ApiOptions = struct {
    extension_api_json: []const u8,

    builtin_build_conf: BuildConfiguration = .float_64,

    member_initialization: MemberInitialization = .none,

    strip_deprecation: bool = false,

    pub fn parseFromArgs(args: []const [:0]const u8) !ApiOptions {
        return .{
            .extension_api_json = try cli.requiredAny(args, &.{ "--extension-api-json", "--extension_api_json" }),
            .builtin_build_conf = try cli.parseOptional(
                BuildConfiguration,
                args,
                &.{ "--builtin-build-conf", "--builtin_build_conf" },
                .float_64,
            ),
            .member_initialization = try cli.parseOptional(
                MemberInitialization,
                args,
                &.{ "--member-initialization", "--member_initialization" },
                .none,
            ),
            .strip_deprecation = try cli.parseOptional(
                bool,
                args,
                &.{ "--strip-deprecation", "--strip_deprecation" },
                false,
            ),
        };
    }
};

pub const MemberInitialization = enum {
    none,

    undefined,

    zero,
};

test "api options parse defaults" {
    const options = try ApiOptions.parseFromArgs(&.{
        "--extension-api-json=extension_api.json",
    });
    try std.testing.expectEqualStrings("extension_api.json", options.extension_api_json);
    try std.testing.expectEqual(BuildConfiguration.float_64, options.builtin_build_conf);
    try std.testing.expectEqual(MemberInitialization.none, options.member_initialization);
    try std.testing.expect(!options.strip_deprecation);
}

test "api options accept underscore aliases and enum values" {
    const options = try ApiOptions.parseFromArgs(&.{
        "--extension_api_json=extension_api.json",
        "--builtin_build_conf=double_32",
        "--member_initialization=zero",
        "--strip_deprecation=true",
    });
    try std.testing.expectEqual(BuildConfiguration.double_32, options.builtin_build_conf);
    try std.testing.expectEqual(MemberInitialization.zero, options.member_initialization);
    try std.testing.expect(options.strip_deprecation);
}

const std = @import("std");

const build_configuration = @import("../model/build_configuration.zig");
const BuildConfiguration = build_configuration.BuildConfiguration;
const cli = @import("cli.zig");
