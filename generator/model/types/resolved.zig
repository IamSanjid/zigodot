pub const ResolvedType = struct {
    ref: type_ref.TypeRef,
    zig: []const u8,

    import_class: ?[]const u8 = null,
    import_native: bool = false,
    import_enums: bool = false,
    import_interface: bool = false,
    use_classes: bool = false,
};

const type_ref = @import("ref.zig");
