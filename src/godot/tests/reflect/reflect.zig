//! Facade wiring for the `godot.reflect` compile-only checks.
//!
//! The checks and their fake fixtures live in the sibling test modules, which
//! own them. This block imports each one, so the test build analyzes them even
//! though nothing calls them at runtime.

comptime {
    _ = @import("base.zig");
    _ = @import("extension.zig");
    _ = @import("hierarchy.zig");
    _ = @import("meta.zig");
    _ = @import("objects.zig");
}
