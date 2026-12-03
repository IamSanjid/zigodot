//! Compile-only coverage for class-level ClassDB registration (constants,
//! signals, methods, and static properties), moved from
//! `registration/classdb.zig`.
//!
//! The runtime registration calls below are analyzed, never executed: the
//! engine must be initialized before `StringName` construction.

const Fixture = struct {
    pub const HealthChanged = annotations.Signal("health_changed", .{
        .{ "health", i32 },
        .{ "source", ?*classes.core.Node },
    });
    pub const Pinged = annotations.Signal("pinged", .{});

    pub const ClassConstants = annotations.Constants(struct {
        pub const MAX_HEALTH = 100;
        pub const State = enum(i32) { idle, running = 3 };
        pub const Flags = bitpack struct(u32) {
            first: bool = false,
            _pad0: u31 = 0,
        };
    }, .{});
};

/// A class whose only class-level metadata is a `Property` field: the
/// post-registration callback still has to register its accessors and property.
const PropertyOnly = struct {
    pub const Extends = classes.core.Node;
    base: annotations.Base(Extends) = .{},
    health: annotations.Property(i32, .{ .usage = .exported }) = .init(100),
};

/// A class with no class-level metadata must not build a callback.
const NoSurface = struct {};

/// Instantiates constant, signal, and property registration for the fixtures.
/// Never called: every path constructs engine `StringName`/`String` values.
fn checkRegistrationPaths() void {
    _ = classdb.postRegistrationCallback(Fixture);
    _ = classdb.postRegistrationCallback(PropertyOnly);
}

test "a class without class-level metadata gets no post-registration callback" {
    comptime {
        if (classdb.postRegistrationCallback(NoSurface) != null) {
            @compileError("a class without class-level metadata must get no post-registration callback");
        }
    }
}

test "class constants, signals, methods, and properties get a post-registration callback" {
    comptime {
        if (classdb.postRegistrationCallback(Fixture) == null) {
            @compileError("a class with class-level metadata must get a post-registration callback");
        }
        if (classdb.postRegistrationCallback(PropertyOnly) == null) {
            @compileError("a class with only Property fields must get a post-registration callback");
        }
    }
    _ = &checkRegistrationPaths;
}

const godot = @import("../../godot.zig");
const annotations = godot.annotations;
const classdb = godot.registration.classdb;
const classes = godot.classes;
