test "version policy depends on the schema, never the reverse" {
    const schema = @embedFile("../input/ExtensionApiJson.zig");
    const policy = @embedFile("../model/api_version.zig");

    try std.testing.expect(std.mem.indexOf(u8, schema, "@import(\"api_version.zig\")") == null);
    try std.testing.expect(std.mem.indexOf(u8, schema, "@import(\"../model/api_version.zig\")") == null);
    try std.testing.expect(std.mem.indexOf(u8, schema, "precisionMatches") == null);
    try std.testing.expect(std.mem.indexOf(u8, schema, "warnIfUntested") == null);

    try std.testing.expect(std.mem.indexOf(u8, policy, "@import(\"../input/ExtensionApiJson.zig\")") != null);
    try std.testing.expect(std.mem.indexOf(u8, policy, "@import(\"build_configuration.zig\")") != null);
}

test "tested version range spans 4.7.2 through 4.8.0 and warns just outside" {
    const cases = [_]struct { version: api_version.Header, tested: bool }{
        .{ .version = .{ .version_major = 4, .version_minor = 6, .version_patch = 9, .precision = "single" }, .tested = false },
        .{ .version = .{ .version_major = 4, .version_minor = 7, .version_patch = 2, .precision = "single" }, .tested = true },
        .{ .version = .{ .version_major = 4, .version_minor = 8, .version_patch = 0, .precision = "single" }, .tested = true },
        .{ .version = .{ .version_major = 4, .version_minor = 9, .version_patch = 0, .precision = "single" }, .tested = false },
    };
    for (cases) |case| {
        const report = try api_version.validate(case.version, .float_64, true);
        try std.testing.expectEqual(case.tested, !report.version_outside_tested);
    }
}

test "build configuration alias and shared-template type shim stay removed" {
    const files = [_][]const u8{
        @embedFile("../cli/api_options.zig"),
        @embedFile("../bindgen/Options.zig"),
        @embedFile("../codegen/Options.zig"),
        @embedFile("../bindgen/traits.zig"),
    };
    for (files) |source| {
        try std.testing.expect(std.mem.indexOf(u8, source, "BuiltinBuildConf") == null);
    }

    const templates = @embedFile("../overlay/templates.zig");
    try std.testing.expect(std.mem.indexOf(u8, templates, "@import(\"../model.zig\")") != null);
}

const std = @import("std");

const api_version = @import("../model/api_version.zig");
