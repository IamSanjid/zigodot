extends "res://tests/test_case.gd"

## Engine methods of the LiveMethods extension class. A call on a statically
## typed instance compiles to the validated ptrcall path; `Object.call` and
## `Callable` take the Variant path. The suite pins the registered signature
## metadata, the borrowed raw and owned `Ref` results, the managed `String`
## argument and converter result paths, the borrowed typed-container argument
## view, the explicit `.borrow` field result and default wrapper result, and the
## adapter error reports for bad argument counts and types.


func run() -> void:
	if not check(ClassDB.class_exists("LiveMethods"), "ClassDB.class_exists(\"LiveMethods\")"):
		return

	var node: LiveMethods = ClassDB.instantiate("LiveMethods")
	if not check(node != null, "ClassDB.instantiate(\"LiveMethods\") returns an instance"):
		return

	_check_metadata()
	_check_calls(node)
	_check_converter(node)
	_check_resources(node)
	_check_result_modes(node)
	# A rejected GDScript call aborts only the function that made it, so every
	# bad call runs in its own helper and the fixture must stay usable.
	_check_error_reports(node)
	check(node.add(2, 3) == 5, "fixture still answers after the rejected calls")

	node.free()
	check(not is_instance_valid(node), "LiveMethods fixture is freed")


func _method_info(method_name: String) -> Dictionary:
	for method_info in ClassDB.class_get_method_list("LiveMethods", true):
		var info: Dictionary = method_info
		if String(info.get("name", "")) == method_name:
			return info
	return {}


func _check_metadata() -> void:
	for method_name in ["add", "array_sum", "borrowed_label", "echo_variant", "label", "make_numbers", "make_owned_resource", "make_resource", "make_text", "make_warnings", "shift", "text_length", "version", "wrapped_label"]:
		check(not _method_info(method_name).is_empty(), "method list has '%s'" % method_name)

	var add := _method_info("add")
	if check(not add.is_empty(), "method list has 'add'"):
		check((int(add.get("flags", 0)) & METHOD_FLAG_NORMAL) != 0, "add is a normal method")
		var args: Array = add.get("args", [])
		if check(args.size() == 2, "add declares two arguments"):
			check(String(args[0].get("name", "")) == "a", "add argument 0 is named 'a'")
			check(String(args[1].get("name", "")) == "b", "add argument 1 is named 'b'")
			check(int(args[0].get("type", TYPE_NIL)) == TYPE_INT, "add argument 'a' is TYPE_INT")
		check(int(add.get("return", {}).get("type", TYPE_NIL)) == TYPE_INT, "add returns TYPE_INT")

	var array_sum := _method_info("array_sum")
	if check(not array_sum.is_empty(), "method list has 'array_sum'"):
		var sum_args: Array = array_sum.get("args", [])
		if check(sum_args.size() == 1, "array_sum declares one argument"):
			check(String(sum_args[0].get("name", "")) == "values", "array_sum argument is named 'values'")
			check(int(sum_args[0].get("type", TYPE_NIL)) == TYPE_ARRAY, "array_sum argument registers the engine Array")
		check(int(array_sum.get("return", {}).get("type", TYPE_NIL)) == TYPE_INT, "array_sum returns TYPE_INT")

	var label := _method_info("label")
	if check(not label.is_empty(), "method list has 'label'"):
		check((int(label.get("flags", 0)) & METHOD_FLAG_CONST) != 0, "label is a const method")
		check(int(label.get("return", {}).get("type", TYPE_NIL)) == TYPE_STRING, "label returns TYPE_STRING")

	var version := _method_info("version")
	if check(not version.is_empty(), "method list has 'version'"):
		check((int(version.get("flags", 0)) & METHOD_FLAG_STATIC) != 0, "version is a static method")
		check((version.get("args", []) as Array).is_empty(), "version takes no engine argument")
		check(int(version.get("return", {}).get("type", TYPE_NIL)) == TYPE_INT, "version returns TYPE_INT")

	var make_resource := _method_info("make_resource")
	if check(not make_resource.is_empty(), "method list has 'make_resource'"):
		var resource_return: Dictionary = make_resource.get("return", {})
		check(int(resource_return.get("type", TYPE_NIL)) == TYPE_OBJECT, "make_resource returns TYPE_OBJECT")
		check(String(resource_return.get("class_name", "")) == "Resource", "make_resource returns a Resource")

	var make_owned_resource := _method_info("make_owned_resource")
	if check(not make_owned_resource.is_empty(), "method list has 'make_owned_resource'"):
		var owned_return: Dictionary = make_owned_resource.get("return", {})
		check(int(owned_return.get("type", TYPE_NIL)) == TYPE_OBJECT, "make_owned_resource returns TYPE_OBJECT")
		check(String(owned_return.get("class_name", "")) == "Resource", "make_owned_resource returns a Resource")

	var echo_variant := _method_info("echo_variant")
	if check(not echo_variant.is_empty(), "method list has 'echo_variant'"):
		# An untyped Variant slot is registered as TYPE_NIL plus
		# PROPERTY_USAGE_NIL_IS_VARIANT; without the flag GDScript reads the
		# result as void and refuses to use the return value.
		var echo_return: Dictionary = echo_variant.get("return", {})
		check(int(echo_return.get("type", -1)) == TYPE_NIL, "echo_variant return is untyped")
		check((int(echo_return.get("usage", 0)) & PROPERTY_USAGE_NIL_IS_VARIANT) != 0, "echo_variant return is marked Variant")
		var echo_args: Array = echo_variant.get("args", [])
		if check(echo_args.size() == 1, "echo_variant declares one argument"):
			check(String(echo_args[0].get("name", "")) == "value", "echo_variant argument is named 'value'")
			check((int(echo_args[0].get("usage", 0)) & PROPERTY_USAGE_NIL_IS_VARIANT) != 0, "echo_variant argument is marked Variant")

	var shift := _method_info("shift")
	if check(not shift.is_empty(), "method list has 'shift'"):
		var shift_args: Array = shift.get("args", [])
		if check(shift_args.size() == 1, "shift declares one argument"):
			check(String(shift_args[0].get("name", "")) == "duration", "shift argument is named 'duration'")
			check(int(shift_args[0].get("type", TYPE_NIL)) == TYPE_INT, "converter argument registers its engine i32")
		check(int(shift.get("return", {}).get("type", TYPE_NIL)) == TYPE_INT, "shift returns TYPE_INT")

	var text_length := _method_info("text_length")
	if check(not text_length.is_empty(), "method list has 'text_length'"):
		var text_args: Array = text_length.get("args", [])
		if check(text_args.size() == 1, "text_length declares one argument"):
			check(String(text_args[0].get("name", "")) == "text", "text_length argument is named 'text'")
			check(int(text_args[0].get("type", TYPE_NIL)) == TYPE_STRING, "text_length argument is TYPE_STRING")
		check(int(text_length.get("return", {}).get("type", TYPE_NIL)) == TYPE_INT, "text_length returns TYPE_INT")

	var make_text := _method_info("make_text")
	if check(not make_text.is_empty(), "method list has 'make_text'"):
		check((make_text.get("args", []) as Array).is_empty(), "make_text takes no engine argument")
		check(int(make_text.get("return", {}).get("type", TYPE_NIL)) == TYPE_STRING, "make_text returns TYPE_STRING through its converter")

	check(int(_method_info("make_warnings").get("return", {}).get("type", TYPE_NIL)) == TYPE_PACKED_STRING_ARRAY, "make_warnings returns TYPE_PACKED_STRING_ARRAY")
	check(int(_method_info("make_numbers").get("return", {}).get("type", TYPE_NIL)) == TYPE_ARRAY, "make_numbers returns TYPE_ARRAY")

	var borrowed_label := _method_info("borrowed_label")
	if check(not borrowed_label.is_empty(), "method list has 'borrowed_label'"):
		check(int(borrowed_label.get("return", {}).get("type", TYPE_NIL)) == TYPE_STRING, "borrowed_label returns TYPE_STRING")

	var wrapped_label := _method_info("wrapped_label")
	if check(not wrapped_label.is_empty(), "method list has 'wrapped_label'"):
		check((wrapped_label.get("args", []) as Array).is_empty(), "wrapped_label takes no engine argument")
		check(int(wrapped_label.get("return", {}).get("type", TYPE_NIL)) == TYPE_STRING, "wrapped_label returns TYPE_STRING through its MethodResult")


## `get_property_list()` includes every ClassDB member, including usage-0
## properties; the editor and serialization filter by usage bits.
func _has_raw_property(node: LiveMethods, property_name: String, expected_usage: int) -> bool:
	for info in node.get_property_list():
		if String(info.name) == property_name:
			return int(info.usage) == expected_usage
	return false


func _check_calls(node: LiveMethods) -> void:
	check(_has_raw_property(node, "borrowed_text", 0), "usage-0 property is still a raw ClassDB member")
	check(node.add(2, 3) == 5, "direct add(2, 3) via the validated ptrcall path")
	check(node.call("add", 2, 3) == 5, "Object.call add(2, 3) via the Variant path")
	check(Callable(node, "add").call(2, 3) == 5, "Callable add(2, 3) via the Variant path")
	# Generated property accessors are ordinary methods too. A direct call uses
	# the validated ptrcall path, where the setter must copy the managed String.
	node.set_borrowed_text("direct")
	check(String(node.borrowed_label()) == "direct", "generated setter owns the String from the ptrcall slot")
	node.set_borrowed_text("borrowed")

	check(node.label() == "live_methods", "direct const label() transfers the managed String into the ptrcall slot")
	check(node.call("label") == "live_methods", "Object.call label() transfers the String into the Variant")
	check(Callable(node, "label").call() == "live_methods", "Callable label() transfers the String into the Variant")

	check(node.text_length("hello") == 5, "direct text_length(\"hello\") reads the managed String ptrcall slot")
	check(node.call("text_length", "hello") == 5, "Object.call text_length(\"hello\") aliases the managed String payload")
	check(Callable(node, "text_length").call("hello") == 5, "Callable text_length(\"hello\") aliases the managed String payload")

	check(LiveMethods.version() == 7, "static version() is callable on the class name")
	check(node.version() == 7, "static version() is callable on an instance")
	check(node.call("version") == 7, "static version() dispatches through Object.call")

	var echoed: Variant = node.echo_variant(42)
	check(typeof(echoed) == TYPE_INT and echoed == 42, "direct echo_variant(42) round-trips an int Variant")
	var echoed_text: Variant = node.echo_variant("text")
	check(typeof(echoed_text) == TYPE_STRING and echoed_text == "text", "direct echo_variant(\"text\") round-trips a String Variant")
	check(node.call("echo_variant", [1, 2]) == [1, 2], "Object.call echo_variant round-trips an Array Variant")
	check(Callable(node, "echo_variant").call(42) == 42, "Callable echo_variant round-trips a Variant")

	# Direct packed/managed builtin results move their handle into the engine
	# destination.
	var warnings := node.make_warnings()
	check(warnings.size() == 1 and warnings[0] == "careful", "direct make_warnings() transfers the packed array handle")
	check(node.call("make_warnings") == warnings, "Object.call make_warnings() transfers the packed array")
	var numbers: Array = node.make_numbers()
	check(numbers == [4, 5], "direct make_numbers() transfers the Array handle")
	check(node.call("make_numbers") == [4, 5], "Object.call make_numbers() transfers the Array payload")

	# Borrowed typed-container argument: both adapters alias the engine Array
	# through the wrapper's borrowed view; the view must not steal or outlive the
	# caller's array.
	var values: Array = [1, 2, 3]
	check(node.array_sum(values) == 6, "direct array_sum([1, 2, 3]) reads the borrowed typed-array view")
	check(values == [1, 2, 3], "direct array_sum leaves the caller array untouched")
	var typed_values: Array[int] = [10, 20]
	check(node.array_sum(typed_values) == 30, "direct array_sum accepts a typed int array")
	check(typed_values == [10, 20], "direct array_sum leaves the typed caller array untouched")
	check(node.call("array_sum", [4, 5, 6]) == 15, "Object.call array_sum sums a Variant Array payload")
	check(Callable(node, "array_sum").call([7, 8]) == 15, "Callable array_sum sums a Variant Array payload")
	check(node.array_sum(values) == 6, "the borrowed view does not outlive or consume the caller array")


func _check_converter(node: LiveMethods) -> void:
	check(node.shift(7) == 8, "direct shift(7) decodes the converter on the ptrcall path")
	check(node.call("shift", 7) == 8, "Object.call shift(7) decodes the converter on the Variant path")
	check(Callable(node, "shift").call(11) == 12, "Callable shift(11) decodes the converter on the Variant path")

	# Owned converter result: both adapters move the `Text` payload into the
	# engine destination; the extension never deinits the implementation result.
	var made: String = node.make_text()
	check(made == "v2", "direct make_text() transfers the String into the ptrcall slot")
	var made_call: Variant = node.call("make_text")
	check(typeof(made_call) == TYPE_STRING and made_call == "v2", "Object.call make_text() transfers the String into the Variant payload")


func _check_resources(node: LiveMethods) -> void:
	# Borrowed raw result: the fixture's Ref owns the reference and keeps the
	# resource alive; the returned Variant/GDScript value only retains its own.
	var borrowed: Resource = node.make_resource()
	if check(borrowed != null, "direct make_resource() returns a borrowed Resource"):
		check(borrowed.get_class() == "Resource", "borrowed make_resource() result is a plain engine Resource")
	var borrowed_call: Variant = node.call("make_resource")
	if check(borrowed_call != null, "Object.call make_resource() returns a borrowed Resource"):
		check(borrowed_call is Resource, "Object.call make_resource() result is a Resource")

	# Owned Ref result: both adapters transfer the returned reference into the
	# engine destination, so nothing is left behind.
	var owned: Resource = node.make_owned_resource()
	if check(owned != null, "direct make_owned_resource() returns an owned Resource"):
		check(owned is Resource, "direct make_owned_resource() result is a Resource")
	var owned_call: Variant = node.call("make_owned_resource")
	if check(owned_call != null, "Object.call make_owned_resource() returns an owned Resource"):
		check(owned_call is Resource, "Object.call make_owned_resource() result is a Resource")
	var owned_callable: Variant = Callable(node, "make_owned_resource").call()
	if check(owned_callable != null, "Callable make_owned_resource() returns an owned Resource"):
		check(owned_callable is Resource, "Callable make_owned_resource() result is a Resource")


func _check_result_modes(node: LiveMethods) -> void:
	# `.result = .borrow` field result: both adapters copy the fixture-owned
	# String; the property keeps ownership and releases it when the node frees.
	check(node.borrowed_label() == "borrowed", "direct borrowed_label() copies the fixture-owned String into the ptrcall slot")
	check(node.call("borrowed_label") == "borrowed", "Object.call borrowed_label() copies the fixture-owned String into the Variant")
	check(Callable(node, "borrowed_label").call() == "borrowed", "Callable borrowed_label() copies the fixture-owned String into the Variant")

	# Default wrapper `.take` tag: both adapters transfer the returned String.
	check(node.wrapped_label() == "wrapped", "direct wrapped_label() transfers the MethodResult take tag into the ptrcall slot")
	check(node.call("wrapped_label") == "wrapped", "Object.call wrapped_label() transfers the MethodResult take tag into the Variant")
	check(Callable(node, "wrapped_label").call() == "wrapped", "Callable wrapped_label() transfers the MethodResult take tag into the Variant")


func _check_error_reports(node: LiveMethods) -> void:
	_call_too_few(node)
	_call_too_many(node)
	_call_wrong_type(node)
	check(is_instance_valid(node), "rejected calls leave the fixture alive")


func _call_too_few(node: LiveMethods) -> void:
	node.call("add", 2)


func _call_too_many(node: LiveMethods) -> void:
	node.call("add", 2, 3, 4)


func _call_wrong_type(node: LiveMethods) -> void:
	node.call("add", 2.5, 3.0)
