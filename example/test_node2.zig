//! Example namespace file discovered by the class-file scanner.

pub const TestNode2 = struct {
    pub const Extends = godot.classes.core.Node;

    base: godot.annotations.Base(Extends) = .{},
    allocator: std.mem.Allocator,
    value: godot.annotations.Property(u32, .{
        .usage = .exported,
    }) = .init(0),
    test_node: godot.annotations.OnReady(?*TestNode).Call(getTestNode, .{.base}),

    /// `name` is not usable as a field name: `Node` already owns the `name`
    /// member and the `get_name`/`set_name` accessor methods.
    display_name: godot.annotations.Property(godot.builtins.String, .{
        .usage = .exported,
        .set = .best_effort,
        .deinit = .best_effort,
    }).Init(.fromLatin1, .{"TheName2!"}),

    pub const OnInit = godot.annotations.InitCallback(@This(), onInit);
    pub const OnDeinit = godot.annotations.DeinitCallback(@This(), onDeinit);

    fn onInit(self: *TestNode2, allocator: std.mem.Allocator) void {
        self.allocator = allocator;
        std.log.debug("TestNode2 oninit, value: {}", .{self.value.get()});
    }

    fn onDeinit(self: *TestNode2) void {
        std.log.debug("TestNode2 deiniting: {*}", .{self});
        godot.annotations.deinitPropertyFields(@This(), self);
    }

    pub const construct = godot.annotations.Construct(@This());

    fn getTestNode(base: *Extends) ?*TestNode {
        const node = base.getParent() orelse return null;
        return node.asInstance(TestNode);
    }

    pub fn _ready(self: *const TestNode2) void {
        if (self.test_node.getPtrConst() == null) {
            std.log.err("Couldn't find TestNode as a parent!", .{});
            return;
        }
        std.log.debug("TestNode2! value: {}, TestNode: {*}", .{ self.value.get(), self.test_node.get() });

        godot.utility.general.printRich(godot.builtins.Variant.borrow(godot.builtins.String, self.display_name.getPtrConst()).get(), .{});

        var conn = TestNode.Pinged.connectMemberFunction(self.test_node.get().?, self.allocator, self, onPinged, .{}, .{}) catch |e| {
            std.log.err("Couldn't connect: {}", .{e});
            return;
        };
        defer conn.detach();

        var conn2 = TestNode.HealthChanged.connectMemberFunction(self.test_node.get().?, self.allocator, self, onHealthChanged, .{}, .{}) catch return;
        defer conn2.detach();
    }

    fn onPinged(self: *const TestNode2) void {
        std.log.info("Got pinged! self: {*}", .{self});
    }

    fn onHealthChanged(self: *const TestNode2, health: i32, source: ?*godot.classes.core.Node) void {
        std.log.info("Health Changed! self: {*}, health: {}, source: {any}", .{ self, health, source });
    }
};

pub const TestResource = struct {
    pub const Extends = godot.classes.core.Resource;

    base: godot.annotations.Base(Extends) = .{},
    value: godot.annotations.Property(u32, .{
        .usage = .exported,
    }) = .init(0),

    /// `Resource` already binds `get_name`/`set_name`, so the field cannot be
    /// named `name`.
    title: godot.annotations.Property(godot.builtins.String, .{
        .usage = .exported,
        .set = .best_effort,
        .deinit = .best_effort,
    }).Init(.fromLatin1, .{"TheName2!"}),

    pub const OnDeinit = godot.annotations.DeinitCallback(@This(), onDeinit);

    fn onDeinit(self: *TestResource) void {
        godot.annotations.deinitPropertyFields(@This(), self);
    }
};

const std = @import("std");

const godot = @import("godot");

const TestNode = @import("TestNode.zig");
