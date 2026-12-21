//! Fixture `Node` for the live engine-method test.
//!
//! One method per adapter shape: instance and const instance methods, a static
//! method, scalar arguments and returns, managed `String` arguments and results,
//! direct packed/managed builtin results, borrowed and owned `RefCounted`
//! results, an untyped `Variant`, a local converter argument, an owned converter
//! result, and a borrowed typed-container argument. Result ownership is
//! explicit: `.result = .take` transfers a plain result, `.result = .borrow`
//! copies a fixture-owned field, and the default `MethodResult` form is covered
//! by a `.take` wrapper result. `godot-test/runtime/tests/methods.gd` calls each through
//! a statically typed variable (the validated ptrcall path) and through
//! `Object.call`/`Callable` (the Variant path).

/// Node whose registered methods exercise both method call paths.
pub const LiveMethods = struct {
    pub const Extends = godot.classes.core.Node;
    pub const GodotClassName = "LiveMethods";

    base: godot.annotations.Base(Extends) = .{},

    /// Engine resource owned by the fixture and hidden from the engine property
    /// list; `make_resource` lends it out as a borrowed raw pointer.
    resource: godot.annotations.Property(ResourceRef, .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(ResourceRef.empty),

    /// Fixture-owned managed builtin lent to `borrowed_label`; the property
    /// cleanup releases it.
    borrowed_text: godot.annotations.Property(godot.builtins.String, .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
    }).Init(.fromLatin1, .{"borrowed"}),

    pub const RegMethods = godot.annotations.Methods(.{
        godot.annotations.Method(.add, .{ .arg_names = .{ "a", "b" }, .result = .take }),
        godot.annotations.Method(.label, .{ .result = .take }),
        godot.annotations.Method(.version, .{ .is_static = true, .result = .take }),
        godot.annotations.Method(.makeResource, .{ .result = .borrow }),
        godot.annotations.Method(.makeOwnedResource, .{ .result = .take }),
        godot.annotations.Method(.echoVariant, .{ .arg_names = .{"value"}, .result = .take }),
        godot.annotations.Method(.shift, .{ .arg_names = .{"duration"}, .result = .take }),
        godot.annotations.Method(.textLength, .{ .arg_names = .{"text"}, .result = .take }),
        godot.annotations.Method(.makeText, .{ .result = .take }),
        godot.annotations.Method(.makeWarnings, .{ .result = .take }),
        godot.annotations.Method(.makeNumbers, .{ .result = .take }),
        godot.annotations.Method(.arraySum, .{ .arg_names = .{"values"}, .result = .take }),
        godot.annotations.Method(.borrowedLabel, .{ .result = .borrow }),
        godot.annotations.Method(.wrappedLabel, .{}),
    });

    pub const OnInit = godot.annotations.InitCallback(@This(), onInit);
    pub const OnDeinit = godot.annotations.DeinitCallback(@This(), onDeinit);

    /// Creates the resource that `make_resource` lends out.
    pub fn onInit(self: *@This(), allocator: std.mem.Allocator, base: *Extends) void {
        _ = allocator;
        _ = base;
        self.resource.value = godot.classes.core.Resource.construct();
    }

    /// Releases the owned resource through the field's `.best_effort` cleanup.
    pub fn onDeinit(self: *@This(), allocator: std.mem.Allocator) void {
        _ = allocator;
        godot.annotations.deinitPropertyFields(@This(), self);
    }

    /// Plain scalar instance method.
    pub fn add(self: *@This(), a: i32, b: i32) i32 {
        _ = self;
        return a + b;
    }

    /// Const method returning a fresh managed `String`: both adapters transfer
    /// the result handle into the engine destination.
    pub fn label(self: *const @This()) godot.builtins.String {
        _ = self;
        return godot.builtins.String.fromLatin1("live_methods");
    }

    /// Static method: the engine passes a null instance and the adapter must not
    /// decode one.
    pub fn version() i32 {
        return 7;
    }

    /// Borrowed raw `RefCounted` result: the `resource` field owns the only
    /// reference; `.result = .borrow` copies/retains into the engine
    /// destination and GDScript Variant.
    pub fn makeResource(self: *@This()) ?*godot.classes.core.Resource {
        return self.resource.value.get();
    }

    /// Owned `RefCounted` result: the `Ref` transfer hands its reference to the
    /// engine destination.
    pub fn makeOwnedResource(self: *@This()) ResourceRef {
        _ = self;
        return godot.classes.core.Resource.construct();
    }

    /// Untyped `Variant` argument and result: the argument is a borrowed decode,
    /// while the cloned result transfers into the destination.
    pub fn echoVariant(self: *@This(), value: godot.builtins.Variant) godot.builtins.Variant {
        _ = self;
        return value.clone();
    }

    /// Local converter argument: both adapters decode a borrowed engine `i32`
    /// through `from_engine`; arguments are call-scoped and nothing is released.
    pub fn shift(self: *@This(), duration: Duration) i32 {
        _ = self;
        return duration.millis + 1;
    }

    /// Managed builtin argument: the ptrcall adapter reads the slot and the
    /// Variant adapter aliases the payload through `Variant.getInternalPtrConst`.
    pub fn textLength(self: *@This(), text: godot.builtins.String) i64 {
        _ = self;
        return text.length();
    }

    /// Owned converter result: both adapters move the `Text` payload into the
    /// engine destination; the adapter never deinits the result.
    pub fn makeText(self: *@This()) Text {
        _ = self;
        return .{ .content = godot.builtins.String.fromLatin1("v2") };
    }

    /// Direct packed-builtin result: both adapters transfer the `CowData` handle.
    pub fn makeWarnings(self: *@This()) godot.builtins.PackedStringArray {
        _ = self;
        var warnings = godot.builtins.PackedStringArray.init();
        var text = godot.builtins.String.fromLatin1("careful");
        defer text.deinit();
        _ = warnings.append(text);
        return warnings;
    }

    /// Direct managed-builtin result: both adapters move the `Array` handle.
    pub fn makeNumbers(self: *@This()) godot.builtins.Array {
        _ = self;
        var numbers = godot.builtins.Array.init();
        numbers.append(godot.builtins.Variant.borrow(i32, @as(i32, 4)).get());
        numbers.append(godot.builtins.Variant.borrow(i32, @as(i32, 5)).get());
        return numbers;
    }

    /// Borrowed typed-container argument: both adapters alias the engine `Array`
    /// through the wrapper's `.from_borrowed` view. The view is call-scoped and
    /// must not be stored or released.
    pub fn arraySum(self: *@This(), values: godot.collections.Array(i32)) i64 {
        _ = self;
        var total: i64 = 0;
        var index: usize = 0;
        while (index < values.len()) : (index += 1) {
            total += values.get(index) orelse 0;
        }
        return total;
    }

    /// Borrowed field result: `.result = .borrow` copies the fixture-owned
    /// `String` into the engine destination; the property keeps ownership.
    pub fn borrowedLabel(self: *@This()) godot.builtins.String {
        return self.borrowed_text.value;
    }

    /// Default wrapper result: the `.take` tag transfers the fresh `String`
    /// into the engine destination through both adapters.
    pub fn wrappedLabel(self: *@This()) godot.annotations.MethodResult(godot.builtins.String) {
        _ = self;
        return .{ .take = godot.builtins.String.fromLatin1("wrapped") };
    }

    /// Engine representation is a scalar, so it supports both paths.
    pub const Duration = struct {
        millis: i32,

        pub const GodotConversion = godot.annotations.Conversion(.{
            .engine = i32,
            .to_engine = toEngine,
            .take_to_engine = takeToEngine,
            .from_engine = fromEngine,
        });

        fn toEngine(self: *const Duration) i32 {
            return self.millis;
        }

        fn takeToEngine(self: *Duration) i32 {
            return self.millis;
        }

        fn fromEngine(millis: i32) Duration {
            return .{ .millis = millis };
        }
    };

    /// Owned converter over a managed engine `String`: `take_to_engine` moves
    /// the handle out and `from_engine` adopts the owned handle.
    pub const Text = struct {
        content: godot.builtins.String,

        pub const GodotConversion = godot.annotations.Conversion(.{
            .engine = godot.builtins.String,
            .to_engine = toEngine,
            .take_to_engine = takeToEngine,
            .from_engine = fromEngine,
            .cleanup = deinit,
        });

        fn toEngine(self: *const Text) *const godot.builtins.String {
            return &self.content;
        }

        fn takeToEngine(self: *Text) godot.builtins.String {
            return self.content;
        }

        fn fromEngine(content: godot.builtins.String) Text {
            return .{ .content = content };
        }

        pub fn deinit(self: *Text) void {
            self.content.deinit();
        }
    };
};

const std = @import("std");

const godot = @import("godot");

const ResourceRef = godot.ownership.Ref(godot.classes.core.Resource);
