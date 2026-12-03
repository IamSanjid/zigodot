//! Compile-time preflight for the engine member namespace: a class's property
//! names and generated accessors share one namespace with user methods,
//! signals, constants, and enums. `classdb.postRegistrationCallback` calls
//! `validateClass` before any family registration.

/// Compile-checks that no property name or generated accessor name collides
/// with another declaration's engine member name.
pub fn validateClass(comptime T: type) void {
    comptime checkClass(T);
}

/// One engine member name declared by a class. A property or generated accessor
/// name must not duplicate any other declaration.
const MemberName = struct {
    name: [:0]const u8,
    kind: Kind,
    /// Zig field name for a property or accessor; empty otherwise.
    field_name: [:0]const u8 = "",

    const Kind = enum { property, getter, setter, method, signal, constant, @"enum" };
};

fn checkClass(comptime T: type) void {
    @setEvalBranchQuota(1_000_000);
    const names = comptime MemberNameCache(T).value;
    inline for (0..names.len) |i| {
        inline for (i + 1..names.len) |j| {
            const a = names[i];
            const b = names[j];
            if (comptime std.mem.eql(u8, a.name, b.name) and
                (isPropertyMember(a) or isPropertyMember(b)))
            {
                @compileError(std.fmt.comptimePrint(
                    "Class '{s}' declares engine member name '{s}' twice: " ++
                        "{s} collides with {s}. Rename one of them.",
                    .{ @typeName(T), a.name, describeMember(a), describeMember(b) },
                ));
            }
        }
    }
}

fn isPropertyMember(comptime name: MemberName) bool {
    return switch (name.kind) {
        .property, .getter, .setter => true,
        .method, .signal, .constant, .@"enum" => false,
    };
}

fn describeMember(comptime name: MemberName) []const u8 {
    return switch (name.kind) {
        .property => std.fmt.comptimePrint("property field '{s}'", .{name.field_name}),
        .getter => std.fmt.comptimePrint(
            "the generated getter of field '{s}'",
            .{name.field_name},
        ),
        .setter => std.fmt.comptimePrint(
            "the generated setter of field '{s}'",
            .{name.field_name},
        ),
        .method => std.fmt.comptimePrint("method '{s}'", .{name.name}),
        .signal => std.fmt.comptimePrint("signal '{s}'", .{name.name}),
        .constant => std.fmt.comptimePrint("constant '{s}'", .{name.name}),
        .@"enum" => std.fmt.comptimePrint("enum '{s}'", .{name.name}),
    };
}

fn MemberNameCache(comptime T: type) type {
    return struct {
        const value = computeMemberNames(T);
    };
}

fn computeMemberNames(comptime T: type) []const MemberName {
    comptime {
        @setEvalBranchQuota(1_000_000);
        const descs = property.descriptors(T);
        const method_entries = annotations.findMethods(T);
        const signal_markers = annotations.findSignals(T);
        const constant_entries = annotations.findConstants(T);
        const max_count = descs.len * 3 + method_entries.len +
            signal_markers.len + constant_entries.len * 2;
        var out: [max_count]MemberName = undefined;
        var count: usize = 0;
        for (descs) |desc| {
            out[count] = .{
                .name = desc.godot_name,
                .kind = .property,
                .field_name = desc.field_name,
            };
            count += 1;
            out[count] = .{
                .name = property.accessorName(.get, desc.field_name),
                .kind = .getter,
                .field_name = desc.field_name,
            };
            count += 1;
            if (property.setterFn(T, desc.field_name) != null) {
                out[count] = .{
                    .name = property.accessorName(.set, desc.field_name),
                    .kind = .setter,
                    .field_name = desc.field_name,
                };
                count += 1;
            }
        }
        for (method_entries) |Entry| {
            out[count] = .{ .name = Entry.name, .kind = .method };
            count += 1;
        }
        for (signal_markers) |marker| {
            out[count] = .{ .name = marker.name, .kind = .signal };
            count += 1;
        }
        for (constant_entries) |entry| {
            out[count] = .{ .name = entry.name, .kind = .constant };
            count += 1;
            if (entry.enum_name.len != 0) {
                out[count] = .{ .name = entry.enum_name, .kind = .@"enum" };
                count += 1;
            }
        }
        const result = out[0..count].*;
        return &result;
    }
}

const std = @import("std");

const annotations = @import("../annotations/annotations.zig");
const property = annotations.property;
