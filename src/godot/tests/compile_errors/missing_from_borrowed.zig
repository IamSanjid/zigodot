// @expect owns decoded or engine storage and cannot be a method argument. Method arguments are call-scoped borrowed; use the borrowed direct type and wrap explicitly inside the method.
//! Probe: method argument whose converter adopts a managed engine handle but
//! declares no call-scoped `.from_borrowed` view.

const Probe = struct {
    pub const RegMethods = godot.annotations.Methods(.{
        godot.annotations.Method(.apply, .{}),
    });

    pub fn apply(self: *@This(), value: Text) void {
        _ = self;
        _ = value;
    }
};

/// Owning converter over a managed engine; method arguments need a borrowed
/// engine view instead of the owning decode.
const Text = struct {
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

comptime {
    _ = godot.annotations.findMethods(Probe);
}

const godot = @import("godot");
