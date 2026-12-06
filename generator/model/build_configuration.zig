pub const BuildConfiguration = enum {
    float_32,
    float_64,
    double_32,
    double_64,

    pub fn realTypeName(self: BuildConfiguration) []const u8 {
        return switch (self) {
            .float_32, .float_64 => "f32",
            .double_32, .double_64 => "f64",
        };
    }

    pub fn pointerAlign(self: BuildConfiguration) usize {
        return switch (self) {
            .float_32, .double_32 => 4,
            .float_64, .double_64 => 8,
        };
    }
};

test "build configuration real type and pointer alignment" {
    const cases = [_]struct {
        config: BuildConfiguration,
        real_type: []const u8,
        pointer_align: usize,
    }{
        .{ .config = .float_32, .real_type = "f32", .pointer_align = 4 },
        .{ .config = .float_64, .real_type = "f32", .pointer_align = 8 },
        .{ .config = .double_32, .real_type = "f64", .pointer_align = 4 },
        .{ .config = .double_64, .real_type = "f64", .pointer_align = 8 },
    };
    for (cases) |case| {
        try std.testing.expectEqualStrings(case.real_type, case.config.realTypeName());
        try std.testing.expectEqual(case.pointer_align, case.config.pointerAlign());
    }
}

test "build configuration real precision is independent of pointer width" {
    try std.testing.expectEqualStrings("f32", BuildConfiguration.float_32.realTypeName());
    try std.testing.expectEqualStrings("f32", BuildConfiguration.float_64.realTypeName());
    try std.testing.expectEqualStrings("f64", BuildConfiguration.double_32.realTypeName());
    try std.testing.expectEqualStrings("f64", BuildConfiguration.double_64.realTypeName());
}

test "build configuration tags spell the extension_api.json configuration names" {
    const names = [_][]const u8{ "float_32", "float_64", "double_32", "double_64" };
    const configs = [_]BuildConfiguration{ .float_32, .float_64, .double_32, .double_64 };
    for (names, configs) |name, config| {
        try std.testing.expectEqualStrings(name, @tagName(config));
    }
}

const std = @import("std");
