# Editor-mode live test

Editor-mode coverage has no GDScript runner: the assertions run from the Zig
fixture at `src/godot/tests/live/live_editor_plugin.zig`, loaded through
`godot-test/editor/test_extension.gdextension`. `godot-test/editor/` is a
standalone Godot project: `project.godot` and the extension descriptor are
committed, and only the gitignored `lib/` and `.godot/` are written by the
build.

`zig build test-godot-live-editor` installs the fixture library into the
gitignored `godot-test/editor/lib/`, seeds the ignored
`godot-test/editor/.godot/extension_list.cfg`, and runs
`godot --headless --editor --path godot-test/editor --quit-after 60`. The
fixture's `_enter_tree` override checks the editor surface and prints
`EDITOR TESTS PASSED` to stderr; the build step requires that marker and exit
code 0, so a plugin that never enters the editor tree fails the run.

The editor project has no GDScript. Game-process (runtime) suites are a separate
project under `godot-test/runtime/`, run by `zig build test-godot-live-runtime`.
