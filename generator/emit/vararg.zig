pub fn writeBindingBridge(writer: *Io.Writer, indent: []const u8) !void {
    try writer.print(
        "{s}var encoded_vargs = variant_args.varArgs(vargs);\n" ++
            "{s}defer encoded_vargs.deinit();\n\n" ++
            "{s}var binding_vargs: [vargs.len]bindings.builtins.Variant = undefined;\n" ++
            "{s}inline for (encoded_vargs.get(), 0..) |value, i| {{\n" ++
            "{s}    binding_vargs[i] = value.toBinding();\n" ++
            "{s}}}\n",
        .{ indent, indent, indent, indent, indent, indent },
    );
}

test "variant bridge keeps the caller indent" {
    var aw: Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();

    try writeBindingBridge(&aw.writer, "    ");
    try std.testing.expectEqualStrings(
        "    var encoded_vargs = variant_args.varArgs(vargs);\n" ++
            "    defer encoded_vargs.deinit();\n\n" ++
            "    var binding_vargs: [vargs.len]bindings.builtins.Variant = undefined;\n" ++
            "    inline for (encoded_vargs.get(), 0..) |value, i| {\n" ++
            "        binding_vargs[i] = value.toBinding();\n" ++
            "    }\n",
        aw.writer.buffered(),
    );
}

const std = @import("std");
const Io = std.Io;
