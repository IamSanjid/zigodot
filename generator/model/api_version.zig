pub const tested_major_version: u32 = 4;
pub const min_tested_minor_version: u32 = 7;
pub const max_tested_minor_version: u32 = 8;

pub const HeaderError = error{
    MissingHeader,
    UnsupportedVersion,
    UnknownPrecision,
    BuildPrecisionMismatch,
};

pub const HeaderReport = struct {
    version_outside_tested: bool = false,
};

pub fn precisionMatches(header: Header, config: BuildConfiguration) HeaderError!bool {
    const family = header.precisionFamily() orelse return error.UnknownPrecision;
    return switch (family) {
        .single => config == .float_32 or config == .float_64,
        .double => config == .double_32 or config == .double_64,
    };
}

pub fn validate(
    header: ?Header,
    config: BuildConfiguration,
    allow_newer_minor: bool,
) HeaderError!HeaderReport {
    const h = header orelse return error.MissingHeader;
    if (h.version_major != tested_major_version) return error.UnsupportedVersion;
    if (h.version_minor > max_tested_minor_version and !allow_newer_minor)
        return error.UnsupportedVersion;
    if (!try precisionMatches(h, config)) return error.BuildPrecisionMismatch;
    return .{
        .version_outside_tested = h.version_minor < min_tested_minor_version or
            h.version_minor > max_tested_minor_version,
    };
}

pub fn warnIfUntested(header: ?Header, report: HeaderReport) void {
    if (!report.version_outside_tested) return;
    const h = header orelse return;
    diagnostics.warn(
        .untested_api_version,
        .{ .input = .extension_api_json, .declaration = .{ .kind = .header } },
        "extension_api.json is Godot {d}.{d}.{d}, but this generator is tested with {d}.{d} through {d}.{d}; continuing.",
        .{
            h.version_major,
            h.version_minor,
            h.version_patch,
            tested_major_version,
            min_tested_minor_version,
            tested_major_version,
            max_tested_minor_version,
        },
    );
}

fn makeHeader(version_major: u32, version_minor: u32, precision: []const u8) Header {
    return .{
        .version_major = version_major,
        .version_minor = version_minor,
        .precision = precision,
    };
}

test "header rejects major versions other than 4" {
    try std.testing.expectError(
        error.UnsupportedVersion,
        validate(makeHeader(5, 0, "single"), .float_64, true),
    );
}

test "header rejects unknown precision" {
    try std.testing.expectError(
        error.UnknownPrecision,
        validate(makeHeader(4, 8, "half"), .float_32, true),
    );
}

test "header rejects build precision mismatch" {
    const single_header = makeHeader(4, 8, "single");
    try std.testing.expectEqual(Precision.single, single_header.precisionFamily().?);
    try std.testing.expect(try precisionMatches(single_header, .float_32));
    try std.testing.expect(try precisionMatches(single_header, .float_64));
    try std.testing.expect(!try precisionMatches(single_header, .double_64));

    const double_header = makeHeader(4, 8, "double");
    try std.testing.expectEqual(Precision.double, double_header.precisionFamily().?);
    try std.testing.expectError(
        error.BuildPrecisionMismatch,
        validate(double_header, .float_64, true),
    );
    _ = try validate(double_header, .double_32, true);
    _ = try validate(double_header, .double_64, true);
}

test "newer minor is reported and allowed only when requested" {
    const newer = makeHeader(4, 9, "single");
    const report = try validate(newer, .float_64, true);
    try std.testing.expect(report.version_outside_tested);
    try std.testing.expectError(
        error.UnsupportedVersion,
        validate(newer, .float_64, false),
    );
}

test "tested minor range is accepted without warning" {
    for (min_tested_minor_version..max_tested_minor_version + 1) |minor| {
        const report = try validate(makeHeader(4, @intCast(minor), "single"), .float_64, false);
        try std.testing.expect(!report.version_outside_tested);
    }
}

test "older minor is reported but accepted" {
    const older = makeHeader(4, min_tested_minor_version - 1, "single");
    const report = try validate(older, .float_64, false);
    try std.testing.expect(report.version_outside_tested);
}

test "missing header fails closed" {
    try std.testing.expectError(
        error.MissingHeader,
        validate(null, .float_64, true),
    );
}

const std = @import("std");

const diagnostics = @import("../diagnostics.zig");
const ExtensionApiJson = @import("../input/ExtensionApiJson.zig");
const BuildConfiguration = @import("build_configuration.zig").BuildConfiguration;

pub const Header = ExtensionApiJson.Header;

pub const Precision = ExtensionApiJson.Precision;
