pub fn builtinAlignment(conf: BuildConfiguration, name: []const u8) usize {
    if (type_rules.isVariantName(name)) return 8;
    return conf.pointerAlign();
}

pub fn isPrimitive(raw: []const u8) bool {
    return type_rules.isTypePrimitiveName(raw);
}

test "Variant alignment is independent of pointer width" {
    try std.testing.expectEqual(@as(usize, 8), builtinAlignment(.float_32, "Variant"));
    try std.testing.expectEqual(@as(usize, 8), builtinAlignment(.float_64, "Variant"));
    try std.testing.expectEqual(@as(usize, 4), builtinAlignment(.float_32, "AABB"));
}

test {
    _ = @import("abi.zig");
}

const std = @import("std");

const BuildConfiguration = @import("build_configuration.zig").BuildConfiguration;
const type_rules = @import("type_rules.zig");
