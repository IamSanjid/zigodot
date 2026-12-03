//! Public facade for the Zig GDExtension runtime.
//!
//! Process-wide state, the dispatcher, the registry, and the engine lifecycle
//! live in `runtime.zig`. Generated dispatch code imports `runtime.zig` directly;
//! user code imports this facade as `godot`.
//!
//! `godot.richLogFn` is kept here so `std_options.logFn` can reference it
//! without importing `runtime.zig` directly.

/// Process-wide runtime state. Generated code imports this directly; user code
/// can reach it as `godot.runtime`.
pub const runtime = @import("runtime.zig");
pub const registry = runtime.registry;
pub const dispatch = runtime.dispatch;
pub const library = runtime.library;
pub const init = runtime.init;
pub const richLogFn = runtime.richLogFn;
pub const initialize = runtime.initialize;
pub const deinitialize = runtime.deinitialize;
pub const engine_allocator = runtime.engine_allocator;
pub const reflect = runtime.reflect;

pub const bindings = @import("bindings");

pub const naming = @import("naming");

pub const annotations = @import("annotations/annotations.zig");

pub const ownership = @import("ownership.zig");

pub const abi = @import("abi.zig");

pub const collections = @import("collections.zig");

pub const registration = @import("registration/registration.zig");
pub const Registry = registration.Registry;

// Codegen related
pub const builtins = @import("builtins/builtins.zig");

pub const classes = @import("classes/classes.zig");

pub const constants = @import("constants.zig");

pub const enums = @import("enums.zig");

pub const native = @import("native.zig");

pub const singletons = @import("singletons.zig");

pub const utility = @import("utility/utility.zig");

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
