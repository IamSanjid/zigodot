extends SceneTree

## Headless runtime (game-process) live tests for the extension loaded by
## `test_extension.gdextension`.
## Run with `godot --headless --path godot-test/runtime --script res://run_tests.gd`;
## the process exit code is the test result. Editor-mode coverage runs the same
## library through `test-godot-live-editor`.

const SUITES = [
	preload("res://tests/abstract.gd"),
	preload("res://tests/callable.gd"),
	preload("res://tests/classdb.gd"),
	preload("res://tests/collections.gd"),
	preload("res://tests/methods.gd"),
	preload("res://tests/ownership.gd"),
	preload("res://tests/properties.gd"),
	preload("res://tests/signals.gd"),
	preload("res://tests/virtuals.gd"),
]


func _initialize() -> void:
	# Run after the first idle frame: the scene tree root is ready then, so a
	# suite adding a node triggers `_enter_tree`/`_ready` synchronously.
	_run.call_deferred()


func _run() -> void:
	var failure_count := 0
	for suite_script in SUITES:
		var suite = suite_script.new()
		suite.run()
		for failure in suite.failures:
			printerr("LIVE TEST FAILED [%s]: %s" % [suite.suite_name(), failure])
			failure_count += 1

	if failure_count == 0:
		printerr("LIVE TESTS PASSED")
		quit(0)
		return
	quit(1)
