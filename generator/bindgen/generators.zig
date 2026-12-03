//! Orchestrates wrapper generation.
//!
//! The interface wrapper file is written in three passes:
//! 1. enums, handles and aliases, in interface-JSON order,
//! 2. structs and function typedefs, in interface-JSON order,
//! 3. the `ProcsTag`/`ProcsTypes` interface declarations.
//!
//! Structs/functions are emitted last because they are the bulk of the file and
//! reading the low-level typedefs first makes the generated wrapper easier to
//! navigate. Declaration order does not matter in Zig containers.
//!
//! One file per builtin class goes under `output_dir/builtins/`, globals go to
//! `constants.zig` and `enums.zig`, and class bindings go under
//! `output_dir/classes/`, followed by singletons, native aliases, and utility
//! wrappers.
//!
//! All type-name analysis happens once, up front (see `Registry.zig`);
//! emitters never need to buffer partial output or retry declarations whose
//! dependencies have not been seen yet.

pub fn generateInterfaceBindings(context: *Context, options: Options) !void {
    const arena = context.arena;
    const io = context.io;

    var buffer: [4096]u8 = undefined;
    var writer_streaming = context.interface_wrapper.writerStreaming(io, &buffer);
    defer writer_streaming.flush() catch |err| {
        std.log.err("Failed to flush interface wrapper file: {}", .{err});
    };

    const writer = &writer_streaming.interface;
    const interface_json = &context.interface_json;

    try writeHeader(writer, interface_json);

    const registry = try Registry.init(arena, interface_json.types, options.api.strip_deprecation);
    // Interface custom sections are read before enum emission: `extend` targets
    // the generated Zig enum type name, exactly like global/class enums.
    const interface_custom = (try custom_code.readForOutput(arena, io, "interface.zig")) orelse custom_code.Sections{};

    for (interface_json.types) |t| {
        if (options.api.strip_deprecation and t.deprecated != null) continue;
        switch (t.data) {
            .@"enum" => {
                const zig_name = registry.get(t.name).?.zig;
                try enum_gen.emit(arena, writer, registry, t, interface_custom.extensionCode(zig_name));
                try writer.writeAll("\n");
            },
            .handle => {
                try handle_gen.emit(writer, registry, t);
                try writer.writeAll("\n");
            },
            .alias => {
                try alias_gen.emit(writer, registry, t);
                try writer.writeAll("\n");
            },
            .@"struct", .function => {},
        }
    }

    for (interface_json.types) |t| {
        if (options.api.strip_deprecation and t.deprecated != null) continue;
        switch (t.data) {
            .@"struct" => {
                try structure_gen.emit(writer, registry, options.api.member_initialization, t);
                try writer.writeAll("\n");
            },
            .function => {
                try function_gen.emit(writer, registry, t);
                try writer.writeAll("\n");
            },
            .@"enum", .handle, .alias => {},
        }
    }

    try interface_gen.emit(writer, registry, interface_json.interface, options.api.strip_deprecation);
    try writer.writeAll("\n");
    try custom_code.writeRaw(writer, interface_custom.imports);
    try writer.writeAll("\n");

    const builtin_registry = try builtin_catalog.BuiltinCatalog.init(arena, io, context.extension_api_json, options);
    const real_name = types.realTypeName(options.api.builtin_build_conf);
    const resolver = try class_resolver.ClassResolver.init(
        arena,
        context.extension_api_json,
        real_name,
        try builtinNames(arena, &builtin_registry),
    );
    const templates = try template_mod.load(arena, io);
    try templates.validate(context.extension_api_json);
    try builtin_gen.generate(arena, io, context.extension_api_json, options, &builtin_registry, &resolver, &templates);
    try global_gen.generate(arena, io, context.extension_api_json, options);

    try class_gen.generate(arena, io, context.extension_api_json, options, &resolver, &templates);
    try singleton_gen.generate(arena, io, context.extension_api_json, options, &resolver);
    try native_gen.generate(arena, io, context.extension_api_json, options, &resolver);
    try utility_gen.generate(arena, io, context.extension_api_json, options, &resolver);

    try writer.print("const gdi = @import(\"{s}\");\n", .{options.interface_import});
}

fn builtinNames(arena: Allocator, catalog: *const builtin_catalog.BuiltinCatalog) ![]const []const u8 {
    const result = try arena.alloc([]const u8, catalog.entries.len);
    for (catalog.entries, 0..) |entry, index| {
        result[index] = entry.name;
    }
    return result;
}

fn writeHeader(writer: *Io.Writer, interface_json: *const InterfaceJson) !void { // Deliberately no timestamp: regenerating with the same inputs must produce
    // a byte-identical file, otherwise every build dirties the working tree.
    try writer.writeAll("// Generated by bindgen. Do not edit.\n\n");
    for (interface_json._copyright) |line| {
        try writer.print("// {s}\n", .{line});
    }
    try writer.writeAll("\n");
}

const std = @import("std");
const Allocator = std.mem.Allocator;

const Context = @import("Context.zig");
const Options = @import("Options.zig");
const InterfaceJson = @import("../model/InterfaceJson.zig");
const Io = std.Io;

const Registry = @import("Registry.zig");
const enum_gen = @import("enum.zig");
const handle_gen = @import("handle.zig");
const alias_gen = @import("alias.zig");
const structure_gen = @import("structure.zig");
const function_gen = @import("function.zig");
const interface_gen = @import("interface.zig");
const builtin_gen = @import("builtin.zig");
const global_gen = @import("global.zig");
const class_gen = @import("class.zig");
const singleton_gen = @import("singleton.zig");
const native_gen = @import("native.zig");
const utility_gen = @import("utility.zig");
const class_resolver = @import("../model/resolver.zig");
const types = @import("../model/types.zig");
const builtin_catalog = @import("builtin_catalog.zig");
const custom_code = @import("custom.zig");

const template_mod = @import("templates.zig");
