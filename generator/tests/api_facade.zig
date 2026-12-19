test "model Api facade re-exports the schema and the nested emitter types" {
    try std.testing.expect(Api.Schema == Schema);
    try std.testing.expect(Api.Class == Schema.Class);
    try std.testing.expect(Api.BuiltinClass == Schema.BuiltinClass);
    try std.testing.expect(Api.Method == Schema.Method);
    try std.testing.expect(Api.Argument == Schema.Argument);
    try std.testing.expect(Api.Constructor == Schema.Constructor);
    try std.testing.expect(Api.Operator == Schema.Operator);
    try std.testing.expect(Api.ClassMethod == Schema.ClassMethod);
    try std.testing.expect(Api.ClassSignal == Schema.ClassSignal);
    try std.testing.expect(Api.ClassProperty == Schema.ClassProperty);
    try std.testing.expect(Api.GlobalConstant == Schema.GlobalConstant);
    try std.testing.expect(Api.GlobalEnum == Schema.GlobalEnum);
    try std.testing.expect(Api.GlobalEnumMember == Schema.GlobalEnumMember);
    try std.testing.expect(Api.Singleton == Schema.Singleton);
    try std.testing.expect(Api.UtilityFunction == Schema.UtilityFunction);
    try std.testing.expect(Api.NativeStructure == Schema.NativeStructure);
    try std.testing.expect(Api.Member == Schema.Member);
    try std.testing.expect(Api.MemberOffset == Schema.MemberOffset);
    try std.testing.expect(Api.Size == Schema.Size);
    try std.testing.expect(Api.ClassOffsets == Schema.ClassOffsets);
    try std.testing.expect(model.Api == Api);

    const class: Api.Class = .{ .name = "Node" };
    try std.testing.expectEqualStrings("Node", class.name);
}

const std = @import("std");

const input = @import("../input.zig");
const Schema = input.ExtensionApiJson;
const Api = @import("../model/Api.zig");
const model = @import("../model.zig");
