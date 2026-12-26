# zigodot: Godot 4 GDExtension template in Zig

_[Usage](#usage)_ | _[Simple Explanation](#simplified-explanation)_

This project explores how much we can do with comptime without any macros like Rust.
It can be used as a zig package `zig fetch --save git+https://github.com/IamSanjid/zigodot.git`
but also as a template project, you can clone and make a template out of it, 
and then use it, `zig build template -Dname=<name> -Doutput=path/to/proj`

## Example

[godot-rust/gdext](https://github.com/godot-rust/gdext):
```rust
// Declare the Player class inheriting Sprite2D.
#[derive(GodotClass)]
#[class(init, base=Sprite2D)] // Automatic initialization, no manual init() needed.
struct Player {
    // Inheritance via composition: access to Sprite2D methods.
    base: Base<Sprite2D>,

    // #[class(init)] above allows attribute-initialization of fields.
    #[init(val = 100)]
    hitpoints: i32,

    // Access to a child node, auto-initialized when _ready() is called.
    #[init(node = "Ui/HealthBar")] // <- Path to the node in the scene tree.
    health_bar: OnReady<Gd<ProgressBar>>,
}

// Implement Godot's virtual methods via predefined trait.
#[godot_api]
impl ISprite2D for Player {
    // Override the `_ready` method.
    fn ready(&mut self) {
        godot_print!("Player ready!");

        // Health bar is already initialized and straightforward to access.
        self.health_bar.set_max(self.hitpoints as f64);
        self.health_bar.set_value(self.hitpoints as f64);

        // Connect type-safe signal: print whenever the health bar is updated.
        self.health_bar.signals().value_changed().connect(|hp| {
            godot_print!("Health changed to: {hp}");
        });
    }
}

// Implement custom methods that can be called from GDScript.
#[godot_api]
impl Player {
    #[func]
    fn take_damage(&mut self, damage: i32) {
        self.hitpoints -= damage;
        godot_print!("Player hit! HP left: {}", self.hitpoints);

        // Update health bar.
        self.health_bar.set_value(self.hitpoints as f64);

        // Call Node methods on self, via mutable base access.
        if self.hitpoints <= 0 {
            self.base_mut().queue_free();
        }
    }
}
```
This "template"'s equivalent:
```zig
pub const Player = struct {
    pub const Extends = godot.classes.core.Sprite2D;

    base: godot.annotations.Base(Extends),
    hitpoints: i32 = 100, // not exposed to the engine/gdscript too.
    health_bar: godot.annotations.OnReady(godot.classes.core.ProgressBar).Node("Ui/HealthBar"),

    // Optional not needed, but if some custom initialization was needed.
    // pub const OnInit = godot.annotations.InitCallback(TestNode, init);
    // fn init(self: *Player) void {}
    // Also supported all these:
    // fn init(self: *Player, gpa: std.mem.Allocator) void {} // gpa can be passed during `addClasses`
    // fn init(gpa: std.mem.Allocator) Player {} // can be ?Player too on null returns null to the engine too.

    // _ready overidden...
    fn _ready(self: *Player) void {
        godot.log.print("Player ready!", .{});

        // maybe getPtr() should unwrap and panic on null would be better?
        self.health_bar.getPtr().?.setMax(@floatFromInt(self.hitpoints));
        self.health_bar.getPtr().?.setValue(@floatFromInt(self.hitpoints));

        var connection = self.health_bar.getPtr().?.signal(.value_changed).connectMemberFunction(
            godot.engine_allocator,
            self,
            struct {
                fn f(t_self: *Player, hp: f64) void {
                    _ = t_self;
                    godot.log.print("Health changed to: {}", .{hp});
                } 
            }.f,
            .{},
            .{},
        );
        defer connection.detach();
    }
    //                                                                                                  .borrow when you expect the result to be borrowed and nothing to "free" it.
    pub const take_damage = godot.annotations.Method(.takeDamage, .{ .arg_names = .{"damage"}, .result = .take });
    fn takeDamage(self: *Player, damage: i32) void {
        self.hitpoints -= damage;
        godot.log.print("Player hit! HP left: {}", .{self.hitpoints});

        self.health_bar.getPtr().?.setValue(@floatFromInt(self.hitpoints));

        if (self.hitpoints <= 0) {
            self.base.get().queueFree();
        }
    }
};
```

## Usage

### As package

`zig fetch --save git+https://github.com/IamSanjid/zigodot.git`
Then in build.zig.zon:
```zig
// the commented out options can be used directly too!
// check build.zig to find what other options are available.
const zigodot_dep = b.dependency("zigodot", .{
    // .interface_header = b.option(
    //     std.Build.LazyPath,
    //     "interface_header",
    //     "Path to the GDExtension interface header file.",
    // ),
    // .interface_json = b.option(
    //     std.Build.LazyPath,
    //     "interface_json",
    //     "Path to the GDExtension interface json file.",
    // ),
    // .extension_api_json = b.option(
    //     std.Build.LazyPath,
    //     "extension_api_json",
    //     "Path to the Godot extension_api.json file.",
    // ),
    // .build_configuration = b.option(
    //     zigodot.generator.BuildConfiguration,
    //     "build_configuration",
    //     "Builtin class layout build configuration; defaults from the target pointer width.",
    // ),
    .optimize = optimize,
    .target = target,
});
const godot = zigodot_dep.module("godot");
const lib = b.addLibrary(.{
    .name = "<name>",
    .root_module = b.createModule(.{
        .root_source_file = b.path("path/to/root-source/which/exports-entrypoint"),
        .imports = &.{
            .{ .name = "godot", .module = godot },
        },
        .target = target,
        .optimize = optimize,
    }),
    .linkage = .dynamic,
});
const bundle: *std.Build.Step = zigodot.godot_build.addBundle(b, lib, .{
    .entry_symbol = "<exported_init>",
});
b.getInstallStep().dependOn(bundle);

// import zigodot directly...
// utility like zigodot.class_files.scanAndGenerate is also avaialble...
const zigodot = @import("zigodot");

// if you wish to use zigodot.class_files.scanAndGenerate in this case you would have to:
zigodot.class_files.scanAndGenerate(b, "src", .{
    // .. other configs
    .generated_module_path = "src/game_classes.gen.zig",
    .ignores = &.{ "godot/**", "**/*.gen.zig" },
    .cwd = b.path("."),
    .dependency = zigodot_dep, // but this is a must when used from a packaged dependency...
});
```

### As Template

The recommended usage would be cloning and running:
```sh
zig build template -Doutdir=/path/to/<godot-project>/zig -Dname=MyGame
cd /path/to/<godot-project>/zig
zig build gen
zig build --prefix ../extensions/<name>
```
This will generate a zig project from scratch in `/path/to/<godot-project>/zig`
using the template's own
[src/entrypoint.zig](./build/templates/default/entrypoint.zig); the package
example under `example/` is never copied. It builds the extension and will
also generate `.gdextension` in the `/path/to/<godot-project>/zig/../extensions/<name>` folder.

But you can use it however you want of course. But usally the above explained approach
is mostly what you would want from a "gdextension" project. BTW add a `.gdignore` inside
`zig/` so Godot does not import the Zig tree, or update the build.zig, current build.zig 
doesn't do it.

You can you even run `zig build template` in the generated project, you can update the 
[build/templates/](./build/templates/) to your own need an reuse as your custom template.

### But Why a "scanner"?

I wanted to expose an utility which would scan the source-directory to find registerable godot gdextension classes.
And generate a `<specified_name>.gen.zig` file which can be directly used with [Registry.addClasses](./src/registration/Registry.zig#134). </br>

If you check [build.zig](./build.zig) you will find something like this:
```zig
const scan = b.step("scan", "Generate the extension class namespace modules.");
const runtime_classes_scan = class_files.scanAndGenerate(b, "example", .{
    .generated_module_path = "example/runtime.gen.zig",
    .ignores = &.{ "**/*.gen.zig", "*Editor*.zig", "*Plugin.zig" },
    .cwd = b.path("."),
});
const editor_classes_scan = class_files.scanAndGenerate(b, "example", .{
    .generated_module_path = "example/editor.gen.zig",
    .patterns = &.{ "*Editor*.zig", "*Plugin*.zig" },
    .ignores = &.{ "**/*.gen.zig" },
    .cwd = b.path("."),
});
scan.dependOn(&runtime_classes_scan.step);
scan.dependOn(&editor_classes_scan.step);

const class_files = @import("build/class_files.zig");
```
Here one scan collects runtime classes while
excluding editor/plugin naming, and a second selects editor helpers and plugins
by file-name pattern. This will scan the [example](./example) folder for any .zig files
which might contain a “registerable type/class”. The runtime scan ignores(glob/.gitignore style ignore)
everything `**/*.gen.zig`, `*Editor*.zig` and `*Plugin.zig`; the editor scan
reads only `*Editor*.zig` and `*Plugin*.zig` and ignores `**/*.gen.zig`.
The runtime scan generates a file called `runtime.gen.zig`, so according to
[example](./example), the generated file would look like this:
```zig
// Generated by the class-file scan. Do not edit.

pub const TestNode = @import("TestNode.zig");
pub const test_node2 = @import("test_node2.zig");
```

and it can be directly used like this:

```zig
godot.registry().addClasses(
    .{example_runtime},
    .{},
    .{ .instance_allocator = godot.engine_allocator },
) catch ...;
const example_runtime = @import("runtime.gen.zig");
```

So you won't have to manually import those types/namespaces and reference inside of `addClasses`, 
And also you get the full control over the godot "automatic" layer too.


## Requirements

- Tested on zig-master commit `d4be59789`, will be updating as necessary.
- Godot 4.7 or newer. The runtime ABI is developed and tested against 4.7; the
  bundled [gd_interface/extension_api.json](./gd_interface/extension_api.json) is 4.8,
  just to keep it updated, and of course these can be re-generated by the Godot executables and 
  after generating replace the current `gd_interface/*` files, the `gdextension_interface.h` is
  not needed, was there just thought I needed it.

## Simplified Explanation

A simplified [TestNode.zig](./example/TestNode.zig) example and explanation below:
```zig
pub const Extends = godot.classes.core.Node;
const TestNode = @This();

unannotated: u8 = 67,
the_name: godot.annotations.Property(godot.builtins.String, .{
    .usage = .exported,
    .set = .best_effort,
    .deinit = .best_effort,
}).Init(.fromLatin1, .{"TheName2!"}),
base: godot.annotations.Base(Extends) = .{},
child_node: godot.annotations.OnReady(godot.classes.core.Node)
            .Node("./ChildNode"),
label: godot.annotations.OnReady(godot.builtins.String)
            .Call(.fromLatin1, .{"TestingString..."}),

pub const HealthChanged = godot.annotations.Signal("health_changed", .{
    .{ "health", i32 },
    .{ "source", ?*godot.classes.core.Node },
});

pub const OnInit = godot.annotations.InitCallback(TestNode, onInit);
pub const OnDeinit = godot.annotations.DeinitCallback(TestNode, onDeinit);

pub fn onInit(self: *@This(), allocator: std.mem.Allocator, base: *Extends) !void {}
pub fn onDeinit(self: *@This(), allocator: std.mem.Allocator) void {}

pub fn _physicsProcess(self: *TestNode, delta: f64) void {}
```

Every class/type which needs to be exposed to the engine needs to follow a certain convention
`pub const Extends = <>`
```zig
pub const Extends = godot.classes.core.Node;
const TestNode = @This();
```

Normal zig fields:
```zig
// Normal zig field, not exposed to GDScript or Godot Engine...
unannotated: u8 = 67,
```

A way to expose to the engine or GDScript:
```zig
the_name: godot.annotations.Property(godot.builtins.String, .{
    .usage = .exported,
    .set = .best_effort, // explicit wheather some "automatic" release on set is desired
    .deinit = .best_effort, // same "automatic" release, mainly works for godot engine classes.
// And classes which has an exported decleration typed
// godot.annotations.Conversion:
// https://github.com/IamSanjid/zigodot/blob/4e8cc5bd813aad7f8cda42c467a2ede2c509a8703e1c61e57aa2449537a40a88/src/godot/annotations/conversion.zig#L19
}).Init(.fromLatin1, .{"TheName2!"}), // godot.builtins.String.fromLatin1 gets called, 
// after the egine creates TestNode instance.
// but any custom method can be used here, but it has to accept 
// (*Owner) and return ?T. Here T: godot.builtins.String, Owner: TestNode
```

Another slight convention, some features like auto `OnReady`, some cleanups, conversion, the type has to "mark"
a field as `godot.annotations.Base(T)`:
```zig
base: godot.annotations.Base(Extends) = .{}, // The base.. the name doesn't matter,
// as long as the type is godot.annotations.Base(Extends)
// some of the features require a field like this, it's a borrow nothing should
// free whatever the inside value is, engine garuntees it's lifetime...
```

`OnReady` nodes? `OnReady` functions/callbacks gets called when `notification_post_enter_tree` is received
and the instance `node` is not ready or basically `_ready` override function is not called yet for that `node`.
```zig
child_node: godot.annotations.OnReady(godot.classes.core.Node).Node("./ChildNode"),
// OnReady hooks, utilizes Object.notification(instance, what, reversed) "callback".
```

What about `OnReady` custom functions?
```zig
label: godot.annotations.OnReady(godot.builtins.String).Call(.fromLatin1, .{"TestingString..."}),
// OnReady.Call is same as Property(T).Init, `.method` or any custom method the
// next parameter is basically "args" formatting, some constant values can be
// passed directly, to know more:
// https://github.com/IamSanjid/zigodot/blob/4e8cc5bd813aad7f8cda42c467a2ede2c509a8703e1c61e57aa2449537a40a88/src/godot/annotations/init.zig#L20
```

Custom signals?
```zig
// Here "health_changed" is the engine exposed name, and next are tuples { <engine_exposed_arg_name>: [:0]const u8, type }
// arg_name and their types, only supported types are scalar, godot engine types
// (exposed through bindings/codegen), or a type which has
// pub exported declaration typed `godot.annotations.Conversion(..)`
pub const HealthChanged = godot.annotations.Signal("health_changed", .{
    .{ "health", i32 },
    .{ "source", ?*godot.classes.core.Node },
});
```

What about init/deinit, there's none convention for that you mark functions basically.
```zig
// You declare a "marker"
pub const OnInit = godot.annotations.InitCallback(TestNode, onInit);
pub const OnDeinit = godot.annotations.DeinitCallback(TestNode, onDeinit);

pub fn onInit(self: *@This(), allocator: std.mem.Allocator, base: *Extends) !void {
}

pub fn onDeinit(self: *@This(), allocator: std.mem.Allocator) void {
}
```

What about virtuals override for engine-class? The game will check all the public declerations
of the type, and if a `camelCase` converted as `snake_case` matches a virtual function of the
`Extends` godot engine class, then the "registry" assumes it supposed to be overidden.
Otherwise a marker like "annotation" is there called [`Override`](https://github.com/IamSanjid/zigodot/blob/4e8cc5bd813aad7f8cda42c467a2ede2c509a8703e1c61e57aa2449537a40a88/src/godot/annotations/override.zig#L9).
```zig
pub fn _physicsProcess(self: *TestNode, delta: f64) void {}
// Overrid equivalent: pub const physics_process = godot.annotations.Override("_physics_process", _physicsProcess);
```

## How this works?

**Disclaimer**: The [`generator/`](./generator) is a slop-shot, *unslopyfying* on-process. </br>

The generator supposed to generate or more specifically convert "json-spec" into zig-code.
I wanted two layers, "bindings"/"bindgen" and "codegen". There's like duplicate typing generation happening actually.

### bindings

Something like this is generated by this layer:
```zig
/// Adds a point to the curve. For each side, if the `*_mode` is [constant TANGENT_LINEAR], the `*_tangent` angle (in degrees) uses the slope of the curve halfway to the adjacent point. Allows custom assignments to the `*_tangent` angle if `*_mode` is set to [constant TANGENT_FREE].
pub fn addPoint(self: *Curve, dispatcher: anytype, p_position: builtins.Vector2, opt: AddPointOptions) i32 {
    var args: [5]interface.ConstTypePtr = undefined;
    args[0] = @ptrCast(&p_position);
    const arg1_slot: f64 = @floatCast(opt.left_tangent);
    args[1] = @ptrCast(&arg1_slot);
    const arg2_slot: f64 = @floatCast(opt.right_tangent);
    args[2] = @ptrCast(&arg2_slot);
    const arg3_slot: i64 = @backingInt(opt.left_mode);
    args[3] = @ptrCast(&arg3_slot);
    const arg4_slot: i64 = @backingInt(opt.right_mode);
    args[4] = @ptrCast(&arg4_slot);
    var result: i64 = undefined;
    const method_bind = lazy.MethodBind("Curve", "add_point", 434072736, &.{2766148617}).get(dispatcher);
    dispatcher.dispatch(.object_method_bind_ptrcall, .{ method_bind, @ptrCast(self), @ptrCast(&args), @ptrCast(&result) });
    return @intCast(result);
}
```

This supposed to prepare the "arguments", optional/default argument auto initialization, and "convert" return values into
engine specific types in the zig space, like the builtins Vector2, Variant etc. And it doesn't directly know how the "dispatcher"
is going to call functions like `object_method_bind_ptrcall`, these are gdinterface specific function usually you'd have 
to call `get_proc("<function_name>")` get a pointer, store them somewhere reuse that and call again.

So the bindings accepts a `dispatcher: anytype`, expects to accept a comptime enum literal, and "args: anytype" tuples of 
arguments, and calls the function and the dispatcher is supposed to handle all those `get_proc` shinanigans. So this way
the `bindings` layer can be used completely isolated without depending on anything! Current `build.zig`; `zig build bindgen`
is capable of only generating that layer, you can even ditch the whole automatic `godot` layer.

### codegen

For the same `addPoint` above something like this is generated:
```zig
/// Adds a point to the curve. For each side, if the `*_mode` is [constant TANGENT_LINEAR], the `*_tangent` angle (in degrees) uses the slope of the curve halfway to the adjacent point. Allows custom assignments to the `*_tangent` angle if `*_mode` is set to [constant TANGENT_FREE].
pub inline fn addPoint(self: *Curve, p_position: builtins.Vector2, opt: AddPointOptions) i32 {
    const result = bindings.classes.core.Curve.addPoint(@ptrCast(self), dispatcher.default(), p_position.toBinding(), opt.toBinding());
    return result;
}
```
This layer works with the "automatic" layer, and expects that a global [default dispatcher](src/bindings/bindings.zig#1)
will be present, which in the current implementation gets initialized when `godot.init` gets called, which is usually called
from and `entrypoint.zig`. Basically, generates glue-code to pass that global *dispatcher* on the bindings generated functions..
Also does a few conversion here and there for convinience like *varags* functions automatically now converts "args: anytype" into
`[args.len]builtins.Variant`, so users don't have to manually construct `Variant` types manually and so forth.
<br/>
Just wanted `bindings` isolated...

---

Both `bindings` and `codegen` layer has "custom" template codes which also gets appended by relative file path match. You can check
[generator/bindgen/custom](./generator/bindgen/custom/) and [generator/codegen/custom](./generator/codegen/custom/). </br>
