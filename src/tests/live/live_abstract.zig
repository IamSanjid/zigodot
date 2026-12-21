//! Fixture class for the headless live abstract-class test.
//!
//! `LiveAbstract` is registered with `ClassOptions.is_abstract`, so the class has
//! no instance and declares no `Base` marker field. Only the static class
//! surface remains valid: one static method, one signal, and integer constants.
//! `godot-test/runtime/tests/abstract.gd` reads that surface back through ClassDB.

/// Abstract extension class: ClassDB knows it but cannot instantiate it while
/// its static surface still registers.
pub const LiveAbstract = struct {
    pub const Extends = godot.classes.core.Node;
    pub const GodotClassName = "LiveAbstract";

    pub const RegMethods = godot.annotations.Methods(.{
        godot.annotations.Method(.staticValue, .{ .is_static = true, .result = .take }),
    });

    /// Signal attribute surface: a GDScript class extending this class can
    /// connect to it, but the fixture itself never emits it.
    pub const Started = godot.annotations.Signal("started", .{});

    pub const ClassConstants = godot.annotations.Constants(struct {
        pub const ANSWER: i32 = 42;
    }, .{});

    /// Static method: the engine passes a null instance, so no `Base` field is
    /// needed and the adapter must not decode one.
    pub fn staticValue() i32 {
        return 41;
    }
};

const godot = @import("godot");
