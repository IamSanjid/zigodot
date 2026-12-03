//! Hand-written runtime test root.
//!
//! The test module root lives at `src/godot`, not at `src/godot/tests`, so test
//! files can import implementation modules relatively while `tests/all.zig`
//! keeps the module-layout import list.

test "runtime test module is linked" {
    _ = @import("tests/all.zig");
}
