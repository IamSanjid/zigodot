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
    try std.testing.expect(std.mem.indexOf(u8, templates, "@import(\"types.zig\")") == null);
    try std.testing.expect(std.mem.indexOf(u8, templates, "@import(\"../model/type_rules.zig\")") != null);
}

const std = @import("std");
