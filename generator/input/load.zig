pub fn loadExtensionApi(arena: Allocator, io: Io, path: []const u8) !ExtensionApiJson {
    const bytes = Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited) catch |err| {
        diagnostics.emit(.{
            .code = .input_read_failed,
            .detail = std.fmt.allocPrint(arena, "Failed to read extension api json file: {}", .{err}) catch
                "Failed to read extension api json file",
            .provenance = .{ .input = .extension_api_json, .path = path },
        });
        return err;
    };
    return parseExtensionApi(arena, path, stripBom(bytes));
}

pub fn loadInterface(arena: Allocator, io: Io, path: []const u8) !InterfaceJson {
    const bytes = Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited) catch |err| {
        diagnostics.emit(.{
            .code = .input_read_failed,
            .detail = std.fmt.allocPrint(arena, "Failed to read interface json file: {}", .{err}) catch
                "Failed to read interface json file",
            .provenance = .{ .input = .gdextension_interface_json, .path = path },
        });
        return err;
    };
    return parseInterface(arena, path, stripBom(bytes));
}

fn parseExtensionApi(arena: Allocator, path: []const u8, bytes: []const u8) !ExtensionApiJson {
    const parsed = ExtensionApiJson.parse(arena, bytes) catch |err| {
        diagnostics.emit(.{
            .code = .input_parse_failed,
            .detail = std.fmt.allocPrint(arena, "Failed to parse extension api json file: {}", .{err}) catch
                "Failed to parse extension api json file",
            .provenance = .{ .input = .extension_api_json, .path = path },
        });
        return err;
    };
    return parsed.value;
}

fn parseInterface(arena: Allocator, path: []const u8, bytes: []const u8) !InterfaceJson {
    const parsed = InterfaceJson.parse(arena, bytes) catch |err| {
        diagnostics.emit(.{
            .code = .input_parse_failed,
            .detail = std.fmt.allocPrint(arena, "Failed to parse interface json file: {}", .{err}) catch
                "Failed to parse interface json file",
            .provenance = .{ .input = .gdextension_interface_json, .path = path },
        });
        return err;
    };
    return parsed.value;
}

fn stripBom(bytes: []const u8) []const u8 {
    return if (std.mem.startsWith(u8, bytes, "\xEF\xBB\xBF")) bytes[3..] else bytes;
}

test "strip BOM only drops a leading UTF-8 BOM" {
    try std.testing.expectEqualStrings("{}", stripBom("\xEF\xBB\xBF{}"));
    try std.testing.expectEqualStrings("{}", stripBom("{}"));
    try std.testing.expectEqualStrings("", stripBom(""));
    try std.testing.expectEqualStrings("\xEF", stripBom("\xEF"));
}

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const diagnostics = @import("../diagnostics.zig");
const ExtensionApiJson = @import("ExtensionApiJson.zig");
const InterfaceJson = @import("InterfaceJson.zig");
