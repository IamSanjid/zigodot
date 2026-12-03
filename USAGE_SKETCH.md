# Usage sketch (historical)

This file is an early design sketch kept for project history. It is not current
API documentation. Use [README.md](README.md), [docs/build.md](docs/build.md),
and [docs/registration.md](docs/registration.md) instead.

Foo.zig:
```zig
some_value: OnReady(i32).Call(struct{ fn f() i32 { return 69; } }.f, .{}),
some_node: OnReady(Node).Node("<path>"),

pub const Extends = godot.classes.core.Sprit2D;

// will get converted into snake-case when looking up the actual virtual function
pub fn _ready() void {

}

// if the automatic conversion fails or you want some more control on which function to override
pub const PhysicsProcessOverride = godot.annotations.Override("_physics_process", _physicsProcessFoo);
pub fn _physicsProcessFoo(delta: f32) void {

}
```

`zig build scan` / `class_files.scanAndGenerate` finds `.zig` files containing `pub const Extends =` with configurable excludes and generates a namespace module.


the `src/godot/bindings` for internal classes and their methods + op will try to follow this format:
```zig
    pub fn getSupport(dispatcher: anytype, self: *const Aabb, p_direction: Vector3) Vector3 {
        var args: [1]c.GDExtensionConstTypePtr = undefined;
        args[0] = @ptrCast(&p_direction);
        var result: Vector3 = .zero;
        if (getSupport_ptr == null) {
            @branchHint(.cold);
            getSupport_ptr = dispatcher.dispatch(.variant_get_ptr_builtin_method, .{ @backingInt(Variant.Tag.forType(Aabb)), @ptrCast(&StringName.fromComptimeLatin1("get_support")), 2923479887 }).?;
        }
        getSupport_ptr.?(@ptrCast(@constCast(self)), @ptrCast(&args), @ptrCast(&result), args.len);
        return result;
    }
    var getSupport_ptr: c.GDExtensionPtrBuiltInMethod = null;
```
Also will expose a comptime fn to check the layout(field offsets + size).

"bindings" are a completely different module, it doesn't depend on anything else.
we will write codegen which is similar to "bindings" mainly which will wrap the bindings into our "auto" godot convention, extends, auto casting to Variant etc..
