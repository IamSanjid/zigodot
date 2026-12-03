extends "res://tests/test_case.gd"

## Callable and typed signal-connect coverage of the LiveCallable extension class:
## call, signal target, debug name, cleanup, identity, object binding, validity,
## userdata, persist, engine signals. Callables borrow fixture state, so release
## before the node frees.


func run() -> void:
	if not check(ClassDB.class_exists("LiveCallable"), "ClassDB.class_exists(\"LiveCallable\")"):
		return

	var node: LiveCallable = ClassDB.instantiate("LiveCallable")
	if not check(node != null, "ClassDB.instantiate(\"LiveCallable\") returns an instance"):
		return

	_check_value_closure(node)
	_check_signal_closure(node)
	_check_identity(node)
	_check_member_callable(node)
	_check_member_cleanup(node)
	_check_member_identity(node)
	_check_member_object(node)
	_check_member_validity(node)
	_check_object_target(node)
	_check_validity_closure(node)
	_check_userdata(node)
	_check_cleanup_closure(node)
	_check_signal_connect(node)
	_check_persist(node)
	_check_typed_persist(node)

	# Engine-class signals only emit inside the SceneTree (`Node.renamed` on
	# `set_name`); every fixture method releases its connection before returning.
	var tree := Engine.get_main_loop() as SceneTree
	if check(tree != null and tree.root != null, "callable suite runs inside a SceneTree"):
		tree.root.add_child(node)
		_check_engine_signals(node)
		tree.root.remove_child(node)

	node.free()
	check(not is_instance_valid(node), "LiveCallable fixture is freed")


## Boxed context, plain result, and the debug name.
func _check_value_closure(node: LiveCallable) -> void:
	var callback: Callable = node.make_value_callable(3)
	if not check(callback.is_valid(), "value closure callable is valid"):
		callback = Callable()
		return
	check(callback.call(4) == 12, "value closure returns value * factor")
	check(node.call_count() == 1, "value closure handler ran once")
	check(callback.get_argument_count() == 1, "value closure reports one engine argument")
	check(str(callback).contains("LiveCallable.value"), "value closure to_string contains its debug name")
	callback = Callable()


## A closure connected to the fixture signal through the engine slot map.
func _check_signal_closure(node: LiveCallable) -> void:
	var callback: Callable = node.make_signal_callable()
	if not check(callback.is_valid(), "signal closure callable is valid"):
		callback = Callable()
		return
	if not check(node.connect("pinged", callback) == OK, "signal closure connects to 'pinged'"):
		callback = Callable()
		return
	var before := node.call_count()
	node.emit_signal("pinged", 6)
	check(node.call_count() == before + 6, "signal closure adds the emitted value to the call count")
	node.disconnect("pinged", callback)
	check(not node.is_connected("pinged", callback), "signal closure disconnects from 'pinged'")
	callback = Callable()


## Custom hash/equal identity: tags decide equality and hash.
func _check_identity(node: LiveCallable) -> void:
	var same_a: Callable = node.make_equal_callable(7)
	var same_b: Callable = node.make_equal_callable(7)
	var other: Callable = node.make_equal_callable(8)
	check(same_a == same_b, "closures with the same tag compare equal")
	check(same_a.hash() == same_b.hash(), "closures with the same tag hash equal")
	check(same_a != other, "closures with different tags compare unequal")
	same_a = Callable()
	same_b = Callable()
	other = Callable()


## Member callable: the method mutates the fixture; result, arity, and name.
func _check_member_callable(node: LiveCallable) -> void:
	var callback: Callable = node.make_member_add_callable()
	if not check(callback.is_valid(), "member callable is valid"):
		callback = Callable()
		return
	check(callback.get_argument_count() == 1, "member callable reports one engine argument")
	check(str(callback).contains("LiveCallable.member_add"), "member callable to_string contains its debug name")
	var before := node.call_count()
	check(callback.call(4) == before + 4, "member callable returns its method result")
	check(node.call_count() == before + 4, "member callable mutates its target")
	callback = Callable()


## Member cleanup hook runs when the last reference to the callable dies.
func _check_member_cleanup(node: LiveCallable) -> void:
	_hold_member_cleanup_callable(node)
	check(node.member_cleanup_count() == 1, "member cleanup hook runs once when the last callable reference dies")


func _hold_member_cleanup_callable(node: LiveCallable) -> void:
	var callback: Callable = node.make_member_cleanup_callable()
	check(callback.is_valid(), "member cleanup callable is valid")
	check(node.member_cleanup_count() == 0, "member cleanup hook has not run while the callable is alive")


## Member callable identity: the target instance decides hash/equal.
func _check_member_identity(node: LiveCallable) -> void:
	var same_a: Callable = node.make_member_identity_callable()
	var same_b: Callable = node.make_member_identity_callable()
	check(same_a == same_b, "member callables on the same target compare equal")
	check(same_a.hash() == same_b.hash(), "member callables on the same target hash equal")
	var other_node: LiveCallable = ClassDB.instantiate("LiveCallable")
	var other: Callable = other_node.make_member_identity_callable()
	check(same_a != other, "member callables on different targets compare unequal")
	other = Callable()
	other_node.free()
	same_a = Callable()
	same_b = Callable()


## Member callable object target: reports the fixture and dies with it.
func _check_member_object(node: LiveCallable) -> void:
	var callback: Callable = node.make_member_object_callable()
	if not check(callback.is_valid(), "object-bound member callable is valid"):
		callback = Callable()
		return
	check(callback.get_object_id() == node.get_instance_id(), "object-bound member callable reports the node instance id")
	var before := node.call_count()
	callback.call(2)
	check(node.call_count() == before + 2, "object-bound member callable runs its method")
	callback = Callable()

	# An object-bound member callable becomes invalid when its target dies.
	var dying: LiveCallable = ClassDB.instantiate("LiveCallable")
	var dead_callback: Callable = dying.make_member_object_callable()
	dying.free()
	check(not dead_callback.is_valid(), "object-bound member callable is invalid after its target dies")
	dead_callback = Callable()


## Member validity hook: the fixture field drives `is_valid()`.
func _check_member_validity(node: LiveCallable) -> void:
	var callback: Callable = node.make_member_validity_callable()
	if not check(callback.is_valid(), "member validity callable starts valid"):
		callback = Callable()
		return
	check(node.set_validity(false) == false, "set_validity(false) returns the new value")
	check(not callback.is_valid(), "member validity hook reports invalid after set_validity(false)")
	check(node.set_validity(true) == true, "set_validity(true) returns the new value")
	check(callback.is_valid(), "member validity hook reports valid after set_validity(true)")
	callback = Callable()


## Object target: the engine reports the fixture node and its instance id.
func _check_object_target(node: LiveCallable) -> void:
	var callback: Callable = node.make_object_callable()
	if not check(callback.is_valid(), "object-bound closure callable is valid"):
		callback = Callable()
		return
	check(callback.get_object_id() == node.get_instance_id(), "object-bound closure reports the node instance id")
	check(callback.get_object() == node, "object-bound closure reports the node as its object")
	var before := node.call_count()
	callback.call(5)
	check(node.call_count() == before + 5, "object-bound closure runs its handler")
	callback = Callable()

	# An object-bound callable becomes invalid when its target dies.
	var dying: LiveCallable = ClassDB.instantiate("LiveCallable")
	var dead_callback: Callable = dying.make_object_callable()
	dying.free()
	check(not dead_callback.is_valid(), "object-bound closure is invalid after its target dies")
	dead_callback = Callable()


## Custom validity hook: the fixture field drives `is_valid()`.
func _check_validity_closure(node: LiveCallable) -> void:
	var callback: Callable = node.make_validity_callable()
	if not check(callback.is_valid(), "custom validity closure starts valid"):
		callback = Callable()
		return
	check(node.set_validity(false) == false, "set_validity(false) returns the new value")
	check(not callback.is_valid(), "custom validity hook reports invalid after set_validity(false)")
	check(node.set_validity(true) == true, "set_validity(true) returns the new value")
	check(callback.is_valid(), "custom validity hook reports valid after set_validity(true)")
	callback = Callable()


## Engine userdata token resolution: our closure stores the extension library
## token; a standard engine callable is not custom and has no userdata either way.
func _check_userdata(node: LiveCallable) -> void:
	var callback: Callable = node.make_value_callable(3)
	if not check(callback.is_valid(), "userdata closure callable is valid"):
		callback = Callable()
		return
	check(node.has_callable_userdata(callback), "engine resolves our closure userdata with the extension token")
	callback = Callable()

	var engine_callback := Callable(node, "call_count")
	check(not node.has_callable_userdata(engine_callback), "standard engine callable has no extension userdata")


## Cleanup hook runs when the last reference dies. GDScript holds a method-call
## result until the frame returns, so the callable is scoped to a helper.
func _check_cleanup_closure(node: LiveCallable) -> void:
	_hold_cleanup_callable(node)
	check(node.cleanup_count() == 1, "cleanup hook runs once when the last callable reference dies")


func _hold_cleanup_callable(node: LiveCallable) -> void:
	var callback: Callable = node.make_cleanup_callable()
	check(callback.is_valid(), "cleanup closure callable is valid")
	check(node.cleanup_count() == 0, "cleanup hook has not run while the callable is alive")


## Typed `Signal.connect` forms on the fixture's `pinged(value: int)` signal: each
## case connects, observes delivery, and releases the way its form requires
## (disconnect, deinit, or an engine-consumed one-shot).
func _check_signal_connect(node: LiveCallable) -> void:
	check(node.run_connect_callable() == 500, "Signal.connect delivers once, disconnects, and stops delivery")
	check(node.run_connect_owned() == 800, "Signal.connectOwned takes ownership of the callable and its Connection.deinit releases it")
	check(node.run_connect_owned_failure(), "connectOwned releases the transferred callable when the engine rejects the missing signal")
	check(node.run_connect_closure() == 300, "Signal.connectClosure boxes and connects its handler")
	check(node.run_connect_closure_object() == 400, "Signal.connectClosure object path connects and releases")
	check(node.run_connect_member() == 600, "Signal.connectMemberFunction connects its method target")
	check(node.run_connect_member_object() == 700, "Signal.connectMemberFunctionWithObject connects, delivers, and releases")
	check(node.run_owner_death_connect() == 101, "Connection deinit after owner death releases the callable")
	check(node.run_connect_one_shot(), "a one-shot connect delivers once, then isConnected reports the engine drop and deinit is safe")
	check(node.run_connect_reference_counted(), "reference-counted connects release one engine reference unit per handle; isConnected follows the surviving unit")
	check(node.run_connect_reference_one_shot_fungible(), "reference-counted one-shot units are fungible: one emission consumes one unit and one disconnect releases the survivor")
	check(node.run_connect_append_source(), "append_source_object passes the emitting object after the signal arguments")
	check(node.run_connect_reference_one_shot(), "a reference-counted one-shot can be canceled before emission and is consumed by the engine on first emission")


## `CONNECT_PERSIST` is an engine hint: every route accepts it and connects; a
## custom callable still delivers but the shared openConnection warns once.
func _check_persist(node: LiveCallable) -> void:
	check(node.run_connect_persist() == 500, "persist connects a standard Node method callable, delivers, and deinits")
	check(node.run_connect_persist_custom(), "persist on a custom callable still connects and delivers, warns, and releases exactly the reference each form owns")


## Typed `persist` is accepted, and the handle variant still follows the remaining
## flags; the shared openConnection warns for custom callables.
func _check_typed_persist(node: LiveCallable) -> void:
	check(node.run_connect_typed_persist(), "typed connect forms accept persist, keep their plain/reference handle, deliver, and release")


## Generated engine-class signal connections on the extension fixture: `renamed`
## emits from `set_name` and from typed emit; each method releases its connection.
func _check_engine_signals(node: LiveCallable) -> void:
	check(node.run_engine_signal_closure(), "engine signal 'renamed' delivers to a closure and stops after disconnect")
	check(node.run_engine_signal_member(), "engine signal 'renamed' delivers to a member callable and stops after deinit")
	check(node.run_engine_signal_typed_emit(), "generated 'renamed' typed emit delivers to a closure and a member callable")
	check(node.run_engine_signal_child_entered(), "engine signal 'child_entered_tree' delivers its node argument")
	check(node.run_engine_signal_child_entered_typed_emit(), "generated 'child_entered_tree' typed emit delivers its node argument")
