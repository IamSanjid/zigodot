//! `Signal` declaration discovery and the signal annotation surface. See
//! docs/signals.md.

/// One signal descriptor: declares an engine signal name and typed arguments,
/// with typed `emit` and typed connect forms. See docs/signals.md.
pub const Signal = signal_core.Signal;

/// One erased signal connection handle; every signal stores the same type. See
/// docs/signals.md.
pub const Connection = signal_core.Connection;

/// The `Signal` markers declared directly on `T`, in declaration order.
pub fn findSignals(comptime T: type) []const type {
    comptime {
        if (@typeInfo(T) != .@"struct") @compileError("Expected a class struct, found: " ++ @typeName(T));

        const decls = std.meta.declarations(T);
        var markers: [decls.len]type = undefined;
        var count: usize = 0;
        for (decls) |decl_name| {
            const Decl = @field(T, decl_name);
            if (@TypeOf(Decl) != type or !isSignal(Decl)) continue;
            markers[count] = Decl;
            count += 1;
        }

        checkDuplicateSignals(T, markers[0..count]);
        const out = markers[0..count].*;
        return &out;
    }
}

/// True when `OtherT` is a type produced by the shared `Signal` descriptor.
fn isSignal(comptime OtherT: type) bool {
    if (!marker_kind.is(OtherT, .signal)) return false;
    if (@typeInfo(OtherT) != .@"struct") return false;
    if (!@hasDecl(OtherT, "name") or !@hasDecl(OtherT, "args")) return false;
    return OtherT == Signal(OtherT.name, OtherT.args);
}

fn checkDuplicateSignals(comptime T: type, markers: []const type) void {
    for (markers, 0..) |marker, i| {
        const decl_args = marker.args;
        inline for (decl_args, 0..) |pair, arg_index| {
            inline for (0..arg_index) |prev_index| {
                if (std.mem.eql(u8, pair[0], decl_args[prev_index][0])) {
                    @compileError(std.fmt.comptimePrint(
                        "Signal '{s}' on class '{s}' declares argument '{s}' twice.",
                        .{ marker.name, @typeName(T), pair[0] },
                    ));
                }
            }
        }
        for (markers[i + 1 ..]) |other| {
            if (std.mem.eql(u8, marker.name, other.name)) {
                @compileError(std.fmt.comptimePrint(
                    "Class '{s}' declares signal '{s}' twice.",
                    .{ @typeName(T), marker.name },
                ));
            }
        }
    }
}

const std = @import("std");

const signal_core = @import("../signal.zig");
const marker_kind = @import("marker.zig");
