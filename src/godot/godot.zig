//! Public facade for the Zig GDExtension layer. User code imports this file as
//! `godot`; generated code imports the hand-written modules directly.
//!
//! Process-wide state lives in `dispatcher.zig` (default dispatcher) and
//! `lifecycle.zig` (registry and class-registration lifecycle callbacks). This
//! facade re-exports the modules and owns the process bootstrap entry point.

/// Initializes the process-wide default dispatcher and registry, then installs
/// the engine lifecycle callbacks.
pub fn init(
    allocator: std.mem.Allocator,
    get_proc_address: interface.InterfaceGetProcAddress,
    p_library: interface.ClassLibraryPtr,
    initialization: *interface.Initialization,
) bool {
    var diags: dispatcher.Default.Diagnostics = .{};
    dispatcher.initializeDefault(get_proc_address.?, p_library, &diags) catch |e| {
        std.log.err("Initializing dispatch failed, error: {}, {f}", .{ e, diags });
        return false;
    };
    lifecycle.initializeRegistry(allocator);

    const min_init_level = @backingInt(build_options.minimum_initialization_level);
    initialization.* = .{
        .minimum_initialization_level = @fromBackingInt(@intCast(min_init_level)),
        .userdata = null,
        .initialize = &lifecycle.initialize,
        .deinitialize = &lifecycle.deinitialize,
    };

    return true;
}

const std = @import("std");

pub const bindings = @import("bindings");
const interface = bindings.interface;
const build_options = @import("build_options");
pub const naming = @import("naming");

pub const abi = @import("abi.zig");
pub const annotations = @import("annotations/annotations.zig");
pub const builtins = @import("builtins/builtins.zig");
pub const classes = @import("classes/classes.zig");
pub const collections = @import("collections.zig");
pub const constants = @import("constants.zig");
pub const dispatcher = @import("dispatcher.zig");
pub const dispatch = dispatcher.dispatch;
pub const enums = @import("enums.zig");
pub const heap = @import("heap.zig");
pub const engine_allocator = heap.engine_allocator;
pub const lifecycle = @import("lifecycle.zig");
pub const registry = lifecycle.registry;
pub const log = @import("log.zig");
pub const native = @import("native.zig");
pub const ownership = @import("ownership.zig");
pub const registration = @import("registration/registration.zig");
pub const Registry = registration.Registry;
pub const reflect = @import("reflect/reflect.zig");
pub const singletons = @import("singletons.zig");
pub const utility = @import("utility/utility.zig");
pub const variant_args = @import("variant_args.zig");

/// Read-only conversion query facade: declared-type classification only. The
/// capability checks, decode/encode entry points, release path, borrowed encode,
/// and marker internals stay internal to `conversion.zig`.
pub const conversion = struct {
    const internal = @import("conversion.zig");

    pub const Path = internal.Path;
    pub const Support = internal.Support;
    pub const support = internal.support;
    pub const engineType = internal.engineType;
    pub const variantType = internal.variantType;
    pub const engineClassName = internal.engineClassName;
    pub const canBorrowVariant = internal.canBorrowVariant;
    pub const requiresOwnership = internal.requiresOwnership;
    pub const canReleaseValue = internal.canReleaseValue;
    pub const supportsCallScoped = internal.supportsCallScoped;
};

pub const construct = @import("construct.zig").construct;
pub const signal = @import("signal.zig").signal;
