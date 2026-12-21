//! Compile-only coverage for the class-level engine member namespace preflight.
//!
//! A collision is a compile error and therefore cannot be analyzed here; the
//! standalone `property_namespace_collision` probe pins the diagnostic. This
//! fixture pins that distinct property/accessor/method/signal/constant names
//! pass the check.

const Distinct = struct {
    pub const Extends = classes.core.Node;
    base: annotations.Base(Extends) = .{},

    health: annotations.Property(i32, .{ .usage = .exported }) = .init(100),

    pub const RegMethods = annotations.Methods(.{
        annotations.Method(.takeDamage, .{ .arg_names = .{"amount"} }),
    });

    pub const Damaged = annotations.Signal("damaged", .{.{ "health", i32 }});

    pub const ClassConstants = annotations.Constants(struct {
        pub const MAX_HEALTH: i32 = 100;
        pub const State = enum(i32) { idle, running = 3 };
    }, .{});

    pub fn takeDamage(self: *@This(), amount: i32) void {
        _ = self;
        _ = amount;
    }
};

/// Analyzed, never executed: registration constructs engine names, but the
/// preflight itself only inspects declarations.
fn checkDistinctNames() void {
    _ = classdb.postRegistrationCallback(Distinct);
}

test "distinct engine member names pass the namespace preflight" {
    _ = &checkDistinctNames;
}

const godot = @import("../../godot.zig");
const annotations = godot.annotations;
const classdb = godot.registration.classdb;
const classes = godot.classes;
