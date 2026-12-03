extends "res://tests/test_case.gd"

## Runtime behavior of the manual ownership handles. `Node` is not
## `RefCounted`, so `Node.construct()` returns `ownership.Owned(Node)`; the
## `LiveOwnedNode` fixture destroys one constructed node with `Owned.deinit()`
## and hands another to itself with `Owned.take()`. This suite checks both
## outcomes, the indexed-property accessor paths, and that freeing the fixture
## also frees the taken child.


func run() -> void:
	if not check(ClassDB.class_exists("LiveOwnedNode"), "ClassDB.class_exists(\"LiveOwnedNode\")"):
		return

	var node: LiveOwnedNode = ClassDB.instantiate("LiveOwnedNode")
	if not check(node != null, "ClassDB.instantiate(\"LiveOwnedNode\") returns an instance"):
		return

	_check_deinit(node)
	_check_indexed(node)
	var child := _check_take(node)

	if is_instance_valid(node):
		node.free()
	check(not is_instance_valid(node), "LiveOwnedNode fixture is freed")
	if child != null:
		check(not is_instance_valid(child), "Owned.take child is freed together with its parent")


## `Owned.deinit` destroyed the unparented constructed node: its recorded
## instance id must no longer resolve to a live object.
func _check_deinit(node: LiveOwnedNode) -> void:
	var destroyed_id := int(node.get("destroyed_id"))
	if not check(destroyed_id != 0, "Owned.deinit recorded the constructed node's instance id"):
		return
	check(instance_from_id(destroyed_id) == null, "Owned.deinit destroyed the unparented constructed Node")


## Indexed properties use static ClassDB registration. Engine property access
## passes the fixed `.index` to the generated accessor; the generated methods
## expose the same index as their first argument.
func _check_indexed(node: LiveOwnedNode) -> void:
	if not check(int(node.get("indexed_value")) == 0, "indexed property starts at its field default"):
		return
	node.set("indexed_value", 17)
	check(int(node.get("indexed_value")) == 17, "indexed property set/get round-trips through the engine")
	check(int(node.call("get_indexed_value", 9)) == 17, "indexed getter method takes the fixed index")
	node.call("set_indexed_value", 9, 23)
	check(int(node.get("indexed_value")) == 23, "indexed setter method stores the value it is given")
	node.set_indexed_value(9, 29)
	check(int(node.get("indexed_value")) == 29, "direct indexed setter call uses the validated ptrcall path")
	node.indexed_value = 31
	check(int(node.indexed_value) == 31, "indexed property syntax round-trips")


## `Owned.take` handed the second constructed node to the fixture as a child.
func _check_take(node: LiveOwnedNode) -> Node:
	if not check(node.get_child_count() == 1, "Owned.take handed exactly one constructed Node to the fixture"):
		return null

	var child: Node = node.get_child(0)
	check(child.get_class() == "Node", "taken child is a plain engine Node")
	check(child.get_parent() == node, "taken child is parented to the LiveOwnedNode fixture")
	check(String(child.name) == "owned_child", "taken child keeps the name set before the handoff")
	return child
