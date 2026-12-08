// @expect RefCounted ownership requires a mutable object pointer; retain/release change the engine reference count, so a read-only `*const` value is not accepted: *const classes.core.ref_counted.RefCounted
//! Probe: retain/release change engine reference state, so a const object
//! pointer is rejected.

test "probe" {
    const pointer: *const godot.classes.core.RefCounted = @ptrFromInt(1);
    godot.ownership.retainRefCounted(*const godot.classes.core.RefCounted, pointer);
}

const godot = @import("godot");
