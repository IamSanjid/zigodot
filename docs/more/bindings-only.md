# Bindings only

The raw bindings layer works without the hand-written modules (`godot.zig`,
`dispatcher.zig`, `lifecycle.zig`, `log.zig`, and the rest), the codegen tree,
annotations, or registration. Use it for a project that wants its own lifecycle
and dispatch policy.

## What to keep

- `gd_interface/` and the generator (`generator/`, `build/generator.zig`) for
  regenerating ABI wrappers.
- `src/godot/bindings/bindings.zig`, `lazy.zig`, and the generated files beside
  them. Both are hand-written, not generated output, so keep them when the layer
  root changes. `lazy.zig` must stay at the root beside the generated tree:
  generated wrappers import it at a fixed relative depth for first-use
  entry-point resolution.
- `src/godot/bindings/tests.zig` only if you keep the bindings-module tests. It
  is the maintainer test root (`zig build test-bindings`) and is imported by the
  `bindings.zig` test hook, so delete that hook together with the file.
- `build.zig.zon` dependencies used by the generator, including `translate_c`
  and `casez` (the naming module is compiled into the generator).
- The `bindgen` wiring in `build.zig`.

You can remove the codegen output, `godot.zig`, `dispatcher.zig`,
`lifecycle.zig`, `log.zig`, `abi.zig`, `ptrcall.zig`, `conversion.zig`,
`ownership.zig`, `collections.zig`, `heap.zig`, `reflect/`, `annotations/`,
`registration/`, `src/example*`, and the class-file scanner/`zlob` dependency if
you do not use them. Regenerate with `zig build bindgen`, not `zig build gen`.

## Expose the module

The default `build.zig` has the raw `bindings` module import for the entrypoint
commented out. Uncomment it and replace the entrypoint module's `godot` import
with the raw one:

```zig
const bindings_module = b.createModule(.{
    .root_source_file = b.path("src/my_extension.zig"),
    .imports = &.{
        .{ .name = "bindings", .module = bindings },
    },
    .target = target,
    .optimize = optimize,
});
```

Then import it directly:

```zig
const bindings = @import("bindings");
const interface = bindings.interface;
```

The bindings module imports only `std` and the translated `godot_interface`
module, not the hand-written layer.

## Minimal entry point

```zig
const std = @import("std");

const bindings = @import("bindings");
const interface = bindings.interface;

var dispatcher: bindings.Dispatcher(&.{}) = undefined;

fn initialize(_: ?*anyopaque, _: interface.InitializationLevel) callconv(.c) void {}

fn deinitialize(_: ?*anyopaque, _: interface.InitializationLevel) callconv(.c) void {}

export fn my_game_init(
    get_proc_address: interface.InterfaceGetProcAddress,
    library: interface.ClassLibraryPtr,
    initialization: *interface.Initialization,
) callconv(.c) bool {
    dispatcher = .init(get_proc_address.?, library, null) catch |err| {
        std.log.err("dispatcher initialization failed: {t}", .{err});
        return false;
    };

    initialization.* = .{
        .minimum_initialization_level = .scene,
        .userdata = null,
        .initialize = &initialize,
        .deinitialize = &deinitialize,
    };
    return true;
}
```

Every generated raw wrapper takes a `dispatcher` parameter and calls
`dispatcher.dispatch(...)`; pass `&dispatcher`. The layer provides no
`godot.engine_allocator`, class registration, annotations, or hand-written
`Variant` layer (all optional hand-written pieces), but it does include the raw
binding Variant and its `bindings.builtins.Variant.borrow` helper, which is
separate from the codegen `Variant.Borrowed` view.

## Caveats

- `Dispatcher(&.{})` resolves every proc in the bundled interface JSON during
  initialization. It fails on an engine missing any proc, so regenerate from
  the version you actually target.
- Generated wrappers resolve proc and method pointers lazily through
  `bindings/lazy.zig`, which publishes each entry point with an atomic release
  store and reads it with an acquire load. First-use races are allowed and
  publish the same process-lifetime pointer, so those caches need no warm-up.
  Generated binding files import it by relative path and declare no mutable
  entry-point caches; `bindings.zig` does not re-export it.
- The bindings module still needs `translate_c`, the GDExtension header, and the
  generated interface module at build time.
- Method results of `RefCounted` classes carry an owning reference but are raw
  pointers here; this mode has no `godot.ownership.Ref`/`Owned`, and
  `construct()`/`constructLegacy()` return the raw creation pointer. Manage
  results with the generated `RefCounted.reference`/`unreference` and
  `Object.destroy`, or use the hand-written layer, which wraps results and
  constructors in typed handles ([ownership.md](ownership.md)).
