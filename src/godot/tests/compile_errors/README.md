# Compile-error probes

Each file is a standalone test root for one diagnostic that must stay a compile
error. `zig build test-compile-errors` compiles them with
`std.Build.Step.Compile.expect_errors`; the build step passes only when the
expected diagnostic text matches, so a deleted or reworded diagnostic fails the
build.

A file is a probe when its first line is `// @expect <diagnostic text>`.
`build/tests.zig` scans this directory at configure time, ignores files without
that first line, and reads the expectation from the probe itself. Adding a probe
needs no build-table edit; changing a diagnostic means updating the same first
line and the implementation together.

Probes are not imported by the runtime test root and produce no artifacts to run.
The probe syntax and test-step contract live in
[docs/build.md#compile-failure-probes](../../../../docs/build.md#compile-failure-probes).
