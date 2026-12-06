pub const Field = struct {
    argument: ExtensionApiJson.Argument,
    default_value: []const u8,
    inline_default: bool,
};

pub fn hasOptions(arguments: []const ExtensionApiJson.Argument) bool {
    for (arguments) |argument| {
        if (argument.default_value != null) return true;
    }
    return false;
}

pub fn hasBuiltinOptions(arguments: anytype) bool {
    for (arguments) |argument| {
        const has_default = if (@hasField(@TypeOf(argument), "default_value"))
            argument.default_value != null
        else
            argument.default != null;
        if (has_default) return true;
    }
    return false;
}

pub fn collect(
    arena: Allocator,
    arguments: []const ExtensionApiJson.Argument,
) ![]Field {
    var fields: std.ArrayList(Field) = .empty;
    for (arguments) |argument| {
        const default_value = argument.default_value orelse continue;
        const parsed = defaults.parseDefault(argument.type, default_value);
        try fields.append(arena, .{
            .argument = argument,
            .default_value = default_value,
            .inline_default = defaults.inlineEligible(parsed),
        });
    }
    return fields.items;
}

const std = @import("std");
const Allocator = std.mem.Allocator;

const ExtensionApiJson = @import("../input/ExtensionApiJson.zig");
const defaults = @import("defaults.zig");
