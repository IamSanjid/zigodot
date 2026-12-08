//! `std_options` logger and direct print helpers. Engine values use Godot's
//! Variant formatter unless the placeholder has a specifier; `richLogFn` falls
//! back to `std.log.defaultLog` before the dispatcher is initialized.

/// Logger for `std_options.logFn`. Formats into a 2048-byte stack buffer (256 on
/// wasm) with `engine_allocator` as overflow fallback, then prints with
/// `utility.general.printRich`; falls back to `std.log.defaultLog` before the
/// dispatcher is initialized or on failure.
pub fn richLogFn(
    comptime level: std.log.Level,
    comptime scope: @EnumLiteral(),
    comptime format: []const u8,
    p_args: anytype,
) void {
    if (!dispatcher.isDefaultInitialized()) {
        @branchHint(.unlikely);
        std.log.defaultLog(level, scope, format, p_args);
        return;
    }

    const fallibleLog = struct {
        fn f(args: anytype) !void {
            var buffer: [if (is_wasm) 256 else 2048]u8 = undefined;
            var bfa = std.heap.BufferFirstAllocator.init(&buffer, engine_allocator);
            var t: std.Io.Writer.Allocating = .init(bfa.allocator());
            defer t.deinit();

            const level_color = comptime switch (level) {
                .err => "red",
                .warn => "yellow",
                .info => "green",
                .debug => "magenta",
            };
            const level_format = comptime "[color=" ++ level_color ++ "][b]" ++ level.asText() ++ "[/b][/color]";
            _ = try t.writer.write(level_format);
            if (scope != .default) try t.writer.print("({t})", .{scope});
            try t.writer.writeAll(": ");
            // `printRich` appends the newline.
            try printGodot(&t.writer, format, args);

            var godot_string = try builtins.String.fromUtf8(t.written());
            defer godot_string.deinit();

            utility.general.printRich(variant_args.toVariantBorrowed(&godot_string), .{});
        }
    }.f;
    fallibleLog(p_args) catch {
        std.log.defaultLog(level, scope, format, p_args);
    };
}

/// Formats and writes one line with `print`; no output if formatting fails.
pub fn print(comptime fmt: [:0]const u8, args: anytype) void {
    var godot_string = printToString(fmt, args) catch return;
    defer godot_string.deinit();

    utility.general.print(variant_args.toVariantBorrowed(&godot_string), .{});
}

/// Formats and writes one line with `printRich`; no output if formatting fails.
pub fn printRich(comptime fmt: [:0]const u8, args: anytype) void {
    var godot_string = printToString(fmt, args) catch return;
    defer godot_string.deinit();

    utility.general.printRich(variant_args.toVariantBorrowed(&godot_string), .{});
}

/// Formats and writes one line with `printerr`; no output if formatting fails.
pub fn printErr(comptime fmt: [:0]const u8, args: anytype) void {
    var godot_string = printToString(fmt, args) catch return;
    defer godot_string.deinit();

    utility.general.printerr(variant_args.toVariantBorrowed(&godot_string), .{});
}

/// Formats and writes one line with `printVerbose`; no output if formatting
/// fails.
pub fn printVerbose(comptime fmt: [:0]const u8, args: anytype) void {
    var godot_string = printToString(fmt, args) catch return;
    defer godot_string.deinit();

    utility.general.printVerbose(variant_args.toVariantBorrowed(&godot_string), .{});
}

fn printToString(comptime fmt: [:0]const u8, args: anytype) !builtins.String {
    var buffer: [if (is_wasm) 256 else 2048]u8 = undefined;
    var bfa = std.heap.BufferFirstAllocator.init(&buffer, engine_allocator);
    var t: std.Io.Writer.Allocating = .init(bfa.allocator());
    defer t.deinit();

    printGodot(&t.writer, fmt, args) catch return;

    return try builtins.String.fromUtf8(t.written());
}

// Format parser adapted from `std.Io.Writer.print`; Godot values go through
// `variant_args.encodeVarArg`.
fn printGodot(w: *std.Io.Writer, comptime fmt: []const u8, args: anytype) !void {
    const ArgsType = @TypeOf(args);
    const args_type_info = @typeInfo(ArgsType);
    if (args_type_info != .@"struct") {
        @compileError("expected tuple or struct argument, found " ++ @typeName(ArgsType));
    }

    const field_names = args_type_info.@"struct".field_names;
    const max_format_args = @typeInfo(std.fmt.ArgSetType).int.bits;
    if (field_names.len > max_format_args) {
        @compileError("64 arguments max are supported per format call");
    }

    @setEvalBranchQuota(@as(comptime_int, fmt.len) * 1000); // NOTE: We're upcasting as 16-bit usize overflows.
    comptime var arg_state: std.fmt.ArgState = .{ .args_len = field_names.len };
    comptime var i = 0;
    comptime var literal: []const u8 = "";
    inline while (true) {
        const start_index = i;

        inline while (i < fmt.len) : (i += 1) {
            switch (fmt[i]) {
                '{', '}' => break,
                else => {},
            }
        }

        comptime var end_index = i;
        comptime var unescape_brace = false;

        // Handle {{ and }}, those are un-escaped as single braces
        if (i + 1 < fmt.len and fmt[i + 1] == fmt[i]) {
            unescape_brace = true;
            // Make the first brace part of the literal...
            end_index += 1;
            // ...and skip both
            i += 2;
        }

        literal = literal ++ fmt[start_index..end_index];

        // We've already skipped the other brace, restart the loop
        if (unescape_brace) continue;

        // Write out the literal
        if (literal.len != 0) {
            try w.writeAll(literal);
            literal = "";
        }

        if (i >= fmt.len) break;

        if (fmt[i] == '}') {
            @compileError("missing opening {");
        }

        // Get past the {
        comptime assert(fmt[i] == '{');
        i += 1;

        const fmt_begin = i;
        // Find the closing brace
        inline while (i < fmt.len and fmt[i] != '}') : (i += 1) {}
        const fmt_end = i;

        if (i >= fmt.len) {
            @compileError("missing closing }");
        }

        // Get past the }
        comptime assert(fmt[i] == '}');
        i += 1;

        const placeholder_array = fmt[fmt_begin..fmt_end].*;
        const placeholder = comptime std.fmt.Placeholder.parse(&placeholder_array);
        const arg_pos = comptime switch (placeholder.arg) {
            .none => null,
            .number => |pos| pos,
            .named => |arg_name| std.meta.fieldIndex(ArgsType, arg_name) orelse
                @compileError("no argument with name '" ++ arg_name ++ "'"),
        };

        const width = switch (placeholder.width) {
            .none => null,
            .number => |v| v,
            .named => |arg_name| blk: {
                const arg_i = comptime std.meta.fieldIndex(ArgsType, arg_name) orelse
                    @compileError("no argument with name '" ++ arg_name ++ "'");
                _ = comptime arg_state.nextArg(arg_i) orelse @compileError("too few arguments");
                break :blk @field(args, arg_name);
            },
        };

        const precision = switch (placeholder.precision) {
            .none => null,
            .number => |v| v,
            .named => |arg_name| blk: {
                const arg_i = comptime std.meta.fieldIndex(ArgsType, arg_name) orelse
                    @compileError("no argument with name '" ++ arg_name ++ "'");
                _ = comptime arg_state.nextArg(arg_i) orelse @compileError("too few arguments");
                break :blk @field(args, arg_name);
            },
        };

        const arg_to_print = comptime arg_state.nextArg(arg_pos) orelse
            @compileError("too few arguments");

        try printGodotValue(
            w,
            placeholder.specifier_arg,
            .{
                .fill = placeholder.fill,
                .alignment = placeholder.alignment,
                .width = width,
                .precision = precision,
            },
            @field(args, field_names[arg_to_print]),
            std.options.fmt_max_depth,
        );
    }

    if (comptime arg_state.hasUnusedArgs()) {
        const missing_count = arg_state.args_len - @popCount(arg_state.used_args);
        switch (missing_count) {
            0 => unreachable,
            1 => @compileError("unused argument in '" ++ fmt ++ "'"),
            else => @compileError(std.fmt.comptimePrint("{d}", .{missing_count}) ++ " unused arguments in '" ++ fmt ++ "'"),
        }
    }
}

fn printGodotValue(
    w: *std.Io.Writer,
    comptime fmt: []const u8,
    options: std.fmt.Options,
    value: anytype,
    max_depth: usize,
) std.Io.Writer.Error!void {
    const T = @TypeOf(value);
    if (comptime @typeInfo(T) == .optional) {
        if (value) |present| return printGodotValue(w, fmt, options, present, max_depth);
        return w.writeAll("null");
    }

    const is_any = comptime std.mem.eql(u8, fmt, "any") or fmt.len == 0;
    if (comptime is_any) {
        if (comptime builtins.Variant.typeFor(T)) |var_type| {
            switch (comptime var_type) {
                .nil => unreachable,
                .bool, .int, .float => return w.print("{}", .{value}),
                else => {
                    var encoded_var = variant_args.encodeVarArg(value);
                    defer if (comptime !variant_args.isBorrowableAsVariant(@TypeOf(value))) encoded_var.deinit();

                    var text = utility.general.str(encoded_var, .{});
                    defer text.deinit();

                    var bytes = text.toUtf8Buffer();
                    defer bytes.deinit();

                    return w.writeAll(bytes.asSliceConst());
                },
            }
        } else {
            return w.printValue(fmt, options, value, max_depth);
        }
    } else {
        return w.printValue(fmt, options, value, max_depth);
    }
}

const std = @import("std");
const assert = std.debug.assert;
const is_wasm = @import("builtin").cpu.arch.isWasm();

const builtins = @import("builtins/builtins.zig");
const dispatcher = @import("dispatcher.zig");
const engine_allocator = @import("heap.zig").engine_allocator;
const utility = @import("utility/utility.zig");
const variant_args = @import("variant_args.zig");
