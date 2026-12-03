// @expect declares no '.cleanup' conversion hook; the stored value adopts engine storage
//! Probe: `Property` of a converter that adopts an owning engine handle and
//! declares no `.cleanup` release hook.

const Probe = struct {
    content: godot.annotations.Property(Text, .{
        .usage = .none,
        .set = .best_effort,
        .deinit = .best_effort,
    }) = .init(undefined),
};

/// Owning converter over a managed engine; the stored value adopts the decoded
/// handle, so releasing it needs a `.cleanup` hook.
const Text = struct {
    content: godot.builtins.String,

    pub const GodotConversion = godot.annotations.Conversion(.{
        .engine = godot.builtins.String,
        .to_engine = toEngine,
        .take_to_engine = takeToEngine,
        .from_engine = fromEngine,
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
};

comptime {
    _ = godot.annotations.property.descriptors(Probe);
}

const godot = @import("godot");
