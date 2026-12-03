extends "res://tests/test_case.gd"

## Virtual-method return ownership. `LiveVirtualTakeEffect` and
## `LiveVirtualBorrowEffect` override the required `AudioEffect._instantiate`
## with `MethodResult(Ref(AudioEffectInstance))`: one transfers a freshly
## constructed instance, the other lends a fixture-owned one. Adding the effect
## to a bus makes the engine call the virtual synchronously, so the bus instance
## proves the encoded reference reached the engine.

const TAKE_CLASS := "LiveVirtualTakeEffect"
const BORROW_CLASS := "LiveVirtualBorrowEffect"


func run() -> void:
	_check_effect(TAKE_CLASS)
	_check_effect(BORROW_CLASS)


func _check_effect(effect_class: String) -> void:
	if not check(ClassDB.class_exists(effect_class), "ClassDB.class_exists(\"%s\")" % effect_class):
		return

	var effect: AudioEffect = ClassDB.instantiate(effect_class)
	if not check(effect != null, "ClassDB.instantiate(\"%s\") returns an instance" % effect_class):
		return
	if not check(effect is AudioEffect, "%s instance is an AudioEffect" % effect_class):
		return

	var bus: int = AudioServer.get_bus_index("Master")
	if not check(bus >= 0, "Master bus exists"):
		return
	var effect_index: int = AudioServer.get_bus_effect_count(bus)
	AudioServer.add_bus_effect(bus, effect)
	if not check(
		AudioServer.get_bus_effect_count(bus) == effect_index + 1,
		"add_bus_effect registers %s on the Master bus" % effect_class,
	):
		return

	check(
		int(effect.get("instantiate_count")) > 0,
		"%s _instantiate ran while adding the bus effect" % effect_class,
	)
	var instance: AudioEffectInstance = AudioServer.get_bus_effect_instance(bus, effect_index)
	check(instance != null, "%s _instantiate returned an instance to the engine" % effect_class)
	check(instance is AudioEffectInstance, "%s effect instance is an AudioEffectInstance" % effect_class)

	AudioServer.remove_bus_effect(bus, effect_index)
	check(
		AudioServer.get_bus_effect_count(bus) == effect_index,
		"remove_bus_effect releases %s" % effect_class,
	)
