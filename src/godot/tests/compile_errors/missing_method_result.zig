// @expect Method 'value' must return godot.annotations.MethodResult(T) when '.result' is absent or null; found 'i32'. Return the plain type with '.result = .take' or '.result = .borrow'.
//! Probe: plain non-void return with no `.result` option.

const Probe = struct {
    pub const RegMethods = godot.annotations.Methods(.{
        godot.annotations.Method(.value, .{}),
    });

    pub fn value(self: *@This()) i32 {
        _ = self;
        return 0;
    }
};

comptime {
    _ = godot.annotations.findMethods(Probe);
}

const godot = @import("godot");
