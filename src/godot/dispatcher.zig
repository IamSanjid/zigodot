var default_instance: Default = undefined;
var default_initialized = false;

/// Initializes the process-wide dispatcher. The first call wins; later calls are
/// no-ops and keep the original dispatcher and diagnostics.
pub fn initializeDefault(
    getProcAddress: std.meta.Child(interface.InterfaceGetProcAddress),
    p_library: interface.ClassLibraryPtr,
    diags: ?*Default.Diagnostics,
) !void {
    if (default_initialized) {
        return;
    }
    default_instance = try .init(getProcAddress, p_library, diags);
    default_initialized = true;
}

pub fn default() *const Default {
    assert(default_initialized);
    return &default_instance;
}

pub inline fn dispatch(
    comptime proc: interface.ProcsTag,
    args: Default.ProcArgumentTypesAsTuple(proc),
) Default.ProcReturnAddress(proc) {
    return default().dispatch(proc, args);
}

pub fn isDefaultInitialized() bool {
    return default_initialized;
}

const std = @import("std");
const assert = std.debug.assert;

const bindings = @import("bindings");
const interface = bindings.interface;

pub const Default = bindings.Dispatcher(&.{});
