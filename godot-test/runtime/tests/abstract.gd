extends "res://tests/test_case.gd"

## Abstract-mode surface of the LiveAbstract extension class: ClassDB knows the
## class, refuses to instantiate it, exposes no properties, and still registers
## the static surface (one static method, one signal, integer constants).


## GDScript subclass of the abstract extension class: static surface is
## inherited, but the class itself remains non-instantiable.
class Derived extends LiveAbstract:
	pass


func run() -> void:
	if not check(ClassDB.class_exists("LiveAbstract"), "ClassDB.class_exists(\"LiveAbstract\")"):
		return

	check(not ClassDB.can_instantiate("LiveAbstract"), "ClassDB.can_instantiate(\"LiveAbstract\") is false")

	_check_no_properties()
	_check_static_method()
	_check_signal()
	_check_constants()
	_check_script_subclass()


func _check_no_properties() -> void:
	check(ClassDB.class_get_property_list("LiveAbstract", true).is_empty(), "abstract class registers no properties")
	check(ClassDB.class_get_method_list("LiveAbstract", true).size() == 1, "abstract class registers only its static method")
	check(ClassDB.class_get_signal_list("LiveAbstract", true).size() == 1, "abstract class registers only its 'started' signal")


func _check_static_method() -> void:
	var found := {}
	for method_info in ClassDB.class_get_method_list("LiveAbstract", true):
		var info: Dictionary = method_info
		if String(info.get("name", "")) == "static_value":
			found = info
			break

	if not check(not found.is_empty(), "method list has 'static_value'"):
		return
	check((int(found.get("flags", 0)) & METHOD_FLAG_STATIC) != 0, "static_value is a static method")
	check((found.get("args", []) as Array).is_empty(), "static_value takes no engine argument")
	check(int(found.get("return", {}).get("type", TYPE_NIL)) == TYPE_INT, "static_value returns TYPE_INT")
	check(ClassDB.class_call_static("LiveAbstract", "static_value") == 41, "ClassDB.class_call_static(\"LiveAbstract\", \"static_value\") == 41")


func _check_signal() -> void:
	var started := {}
	for signal_info in ClassDB.class_get_signal_list("LiveAbstract", true):
		var info: Dictionary = signal_info
		if String(info.get("name", "")) == "started":
			started = info
			break

	if not check(not started.is_empty(), "signal list has 'started'"):
		return
	check((started.get("args", []) as Array).is_empty(), "signal 'started' has no arguments")


func _check_constants() -> void:
	var constants: PackedStringArray = ClassDB.class_get_integer_constant_list("LiveAbstract", true)
	check(constants.has("ANSWER"), "integer constant 'ANSWER' is registered")
	check(ClassDB.class_get_integer_constant("LiveAbstract", "ANSWER") == 42, "constant 'ANSWER' is 42")


func _check_script_subclass() -> void:
	check(Derived.static_value() == 41, "GDScript subclass inherits the static method")
