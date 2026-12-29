class_name PaintPanel
extends PanelContainer
## The tools to paint weights, and their settings.

signal changed
signal weight_drag_started
signal weight_changed
signal weight_drag_ended
signal rigid_pressed
signal release_pressed

enum Tool { ADD, SUBTRACT, SMOOTH, LASSO }

var tool := Tool.ADD


func _ready() -> void:
	# The names of the keys depend on the keyboard, such as ^ and $ on AZERTY.
	%BrushSize.tooltip_text += " Keys: %s and %s." % [_get_key_name("brush_smaller"), _get_key_name("brush_larger")]
	_update()


## The radius of the brush, in times the height of the model.
func get_brush_size() -> float:
	return %BrushSize.value / 100.0


func change_size(direction: int) -> void:
	%BrushSize.value *= pow(1.15, direction)


func get_strength() -> float:
	return %Strength.value / 100.0


## How many edges the coloured area around the mouse covers.
func get_hover_area() -> int:
	return int(%HoverArea.value)


func selects_through() -> bool:
	return %SelectThrough.button_pressed


func snaps_to_edges() -> bool:
	return %SnapToEdges.button_pressed


func get_weight() -> float:
	return %Weight.value / 100.0


## Shows the size of the selection, how much of it is rigid and its average
## weight.
func show_selection(count: int, rigid_count: int, weight: float) -> void:
	%Weight.editable = count > rigid_count
	%Weight.set_value_no_signal(weight * 100.0)
	%MakeRigid.disabled = count == 0
	%Release.disabled = rigid_count == 0
	%Selection.text = "%d points" % count if count else "Draw around a part"
	if rigid_count:
		%Selection.text += ", %d rigid" % rigid_count
	_show_values()


func _update() -> void:
	var is_lasso := tool == Tool.LASSO
	%BrushSettings.visible = not is_lasso
	%LassoSettings.visible = is_lasso
	_show_values()


func _show_values() -> void:
	%BrushSizeValue.text = "%.1f%%" % %BrushSize.value
	%StrengthValue.text = "%d%%" % %Strength.value
	%HoverAreaValue.text = str(get_hover_area())
	%WeightValue.text = "%d%%" % roundi(%Weight.value) if not %MakeRigid.disabled else ""


func _get_key_name(action: String) -> String:
	var key: InputEventKey = InputMap.action_get_events(action)[0]
	var label := key.physical_keycode
	if DisplayServer.get_name() not in ["headless", "web"]:
		label = DisplayServer.keyboard_get_label_from_physical(label)
	# Godot writes out the names of symbols, such as BracketLeft.
	return String.chr(label) if label < 256 else OS.get_keycode_string(label)


func _on_tool_toggled(is_on: bool, new_tool: Tool) -> void:
	if is_on:
		tool = new_tool
		_update()
		changed.emit()


func _on_setting_changed(_value: float) -> void:
	_show_values()
	changed.emit()


func _on_weight_drag_started() -> void:
	weight_drag_started.emit()


func _on_weight_value_changed(_value: float) -> void:
	_show_values()
	weight_changed.emit()


func _on_weight_drag_ended(_changed: bool) -> void:
	weight_drag_ended.emit()


func _on_make_rigid_pressed() -> void:
	rigid_pressed.emit()


func _on_release_pressed() -> void:
	release_pressed.emit()
