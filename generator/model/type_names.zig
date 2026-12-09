//! Module roots the type resolver uses when it spells a declaration. One value
//! describes a backend's import namespace, so a spelling family is
//! configuration instead of a per-family special case.
//!
//! Only the roots the resolver actually writes live here. Relative depth stays
//! in `Scope`: a class file references a sibling class bare, other files
//! qualify it.

pub const TypeNames = struct {
    builtins: []const u8 = "builtins",
    classes: []const u8 = "classes",
    enums: []const u8 = "enums",
    native: []const u8 = "native",
    interface: []const u8 = "interface",

    /// Bindgen output imports `interface.zig` relatively in the files that use it.
    pub const bindgen: TypeNames = .{};

    /// Codegen output reaches the interface through the bindings module.
    pub const codegen: TypeNames = .{ .interface = "bindings.interface" };
};

test "presets differ only in where the interface lives" {
    try std.testing.expectEqualStrings("interface", TypeNames.bindgen.interface);
    try std.testing.expectEqualStrings("bindings.interface", TypeNames.codegen.interface);
    try std.testing.expectEqualStrings(TypeNames.bindgen.builtins, TypeNames.codegen.builtins);
    try std.testing.expectEqualStrings(TypeNames.bindgen.classes, TypeNames.codegen.classes);
}

const std = @import("std");
