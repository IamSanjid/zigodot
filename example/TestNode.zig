//! Example extension class used by the generated class namespace.

pub const Extends = godot.classes.core.Node;

/// A plain field with no annotation; registration leaves it alone.
unannotated: u8 = 67,
health: godot.annotations.Property(i32, .{
    .usage = .exported,
    .hint = .range,
    .hint_string = "0,100",
}) = .init(100),
/// Node pointers derive their picker hint from the declared type; `Ref` values
/// derive it from their conversion engine representation.
the_child: godot.annotations.Property(?*godot.classes.core.Node, .{
    .usage = .exported,
}) = .init(null),
the_resource: godot.annotations.Property(godot.ownership.Ref(godot.classes.core.Resource), .{
    .usage = .exported,
    .set = .best_effort,
    .deinit = .best_effort,
}) = .init(.init(null)),
the_texture: godot.annotations.Property(godot.ownership.Ref(godot.classes.core.Texture), .{
    .usage = .exported,
    .set = .best_effort,
    .deinit = .best_effort,
}) = .init(.init(null)),
the_name: godot.annotations.Property(godot.builtins.String, .{
    .usage = .exported,
    .set = .best_effort,
    .deinit = .best_effort,
}).Init(.fromLatin1, .{"TheName2!"}),
/// Value types come from `ClassConstants`, so enum/bitfield hints auto-wire.
state: godot.annotations.Property(ClassConstants.decls.State, .{
    .usage = .exported,
}) = .init(.idle),
flags: godot.annotations.Property(ClassConstants.decls.Flags, .{
    .usage = .exported,
}) = .init(.{}),
base: godot.annotations.Base(Extends) = .{},
child_node: godot.annotations.OnReady(godot.classes.core.Node).Node("./ChildNode"),
label: godot.annotations.OnReady(godot.builtins.String).Call(.fromLatin1, .{"TestingString..."}),
answer: godot.annotations.OnReady(u32).Call(struct {
    fn f() u32 {
        return 69;
    }
}.f, .{}),
the_test_node2: godot.annotations.Property(godot.collections.Array(*test_node2.TestResource), .{
    .usage = .exported,
    .set = .best_effort,
    .deinit = .best_effort,
}).Init(.init, .{}),

const TestNode = @This();

/// Signals registered with this class. See docs/signals.md.
pub const HealthChanged = godot.annotations.Signal("health_changed", .{
    .{ "health", i32 },
    .{ "source", ?*godot.classes.core.Node },
});
pub const Pinged = godot.annotations.Signal("pinged", .{});

pub const ClassConstants = godot.annotations.Constants(struct {
    pub const MAX_HEALTH: i32 = 100;
    pub const State = enum(i32) { idle, running = 3 };
    pub const Flags = bitpack struct(u32) {
        first: bool = false,
        second: bool = false,
        _pad0: u30 = 0,
    };
}, .{
    .labels = .{
        .Flags = .{
            .first = "1st",
            .second = "2nd",
        },
    },
});

/// Inspector sections for every visible `Property` field, each listed once.
pub const Groups = godot.annotations.PropertyGroups(.{
    .{
        .name = "Combat",
        .fields = .{ "health", "state", "flags" },
        .groups = .{
            .{ .name = "Targeting", .fields = .{"the_child"} },
        },
    },
    .{
        .name = "Naming",
        .fields = .{"the_name"},
    },
    .{
        .name = "Assets",
        .fields = .{ "the_resource", "the_texture" },
    },
    .{
        .name = "Containers",
        .fields = .{"the_test_node2"},
    },
});

pub const OnInit = godot.annotations.InitCallback(@This(), onInit);
pub const OnDeinit = godot.annotations.DeinitCallback(@This(), onDeinit);

pub fn onInit(self: *@This(), allocator: std.mem.Allocator, base: *Extends) void {
    const variant = godot.builtins.Variant.borrow(TestNode, self).get();
    std.log.debug(
        "onInit: self {*}, allocator {}, base {*}, p_base {*}, unannotated {}, object id {}",
        .{ self, allocator, base, self.base.get(), self.unannotated, variant.data.object.id },
    );
    var test2 = test_node2.TestNode2.construct();
    defer if (!test2.isNull()) test2.deinit();
    if (test2.get()) |class| {
        std.log.debug("Created test2: {*}", .{class});
        return;
    }
    std.log.debug("Failed to construct test2!", .{});
}

pub fn onDeinit(self: *@This(), allocator: std.mem.Allocator) void {
    std.log.debug("onDeinit: self {*}, allocator {}, p_base {*}", .{ self, allocator, self.base.get() });
    // Deinit runs from the engine base destructor: do not call engine methods on
    // the base here, only release Zig-owned values.
    if (self.label.getPtr()) |value| value.deinit();
    godot.annotations.deinitPropertyFields(@This(), self);
}

pub fn _ready(self: *@This()) void {
    std.log.debug(
        "_ready: self {*}, answer {}, child_node {*}",
        .{ self, self.answer.get(), self.the_child.get() },
    );
    _ = TestNode.HealthChanged.emit(self, .{ self.health.get(), self });
    _ = TestNode.Pinged.emit(self, .{});

    std.log.debug("_ready: label: {any}, {}, {}", .{
        self.label.getPtrConst(),
        godot.builtins.String.fromComptimeLatin1("Something1"),
        godot.builtins.Vector2{ .x = 420, .y = 69 },
    });
    var something = godot.builtins.String.fromLatin1("Something2");
    defer something.deinit();
    godot.utility.general.print(
        godot.variant_args.toVariantBorrowed(self.the_name.getPtrConst()),
        .{ &something, godot.builtins.Vector2{ .x = 69, .y = 420 } },
    );
    // Defensive: auto OnReady already resolved this on post-enter-tree.
    if (self.child_node.value == null) return;
    std.log.debug(
        "first read: state {}, unannotated {}, child_node {*}",
        .{ self.base.safe_guard.state, self.unannotated, self.child_node.getPtrConst() },
    );
    const fmt: godot.builtins.StringName = .fromComptimeLatin1("ChildNode: ");
    godot.utility.general.print(
        godot.builtins.Variant.borrow(godot.builtins.StringName, &fmt).get(),
        .{
            godot.builtins.Variant.borrow(
                godot.classes.core.Object,
                @as(*godot.classes.core.Object, @ptrCast(self.child_node.get())),
            ).get(),
        },
    );
}

const std = @import("std");

const godot = @import("godot");

const test_node2 = @import("test_node2.zig");
