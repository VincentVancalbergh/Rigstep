class_name BonePanel
extends PanelContainer
## The buttons to add, rename and remove bones.

signal add_chain_toggled(enabled: bool)
signal rename_pressed
signal remove_pressed
signal part_started(part: LoosePart)
signal guide_ended

var _parts: Array[LoosePart] = []
var _part := 0


func _ready() -> void:
	%ChainSettings.visible = false
	%DrawHint.visible = false
	%Guide.visible = false
	# So that keys work for the camera again.
	for field: LineEdit in [%ChainName, %BoneCount.get_line_edit()]:
		field.text_submitted.connect(func(_text: String) -> void: field.release_focus())


func is_adding_chain() -> bool:
	return %AddChain.button_pressed


## Goes through loose parts one by one, so the user can draw their chains.
func start_guide(parts: Array[LoosePart]) -> void:
	if parts.is_empty():
		return
	_parts = parts
	_part = 0
	%AddChain.button_pressed = true
	_start_part()


func is_guiding() -> bool:
	return not _parts.is_empty()


func _start_part() -> void:
	var part := _parts[_part]
	%ChainName.text = part.chain_name
	%BoneCount.value = part.bone_count
	%Guide.visible = true
	%GuideTitle.text = "%s (%d of %d)" % [part.title, _part + 1, _parts.size()]
	%NextPart.text = "Done" if _part == _parts.size() - 1 else "Next Part"
	part_started.emit(part)


func _on_next_part_pressed() -> void:
	_part += 1
	if _part < _parts.size():
		_start_part()
	else:
		stop_adding()


## The part that the user is at, or null.
func get_part() -> LoosePart:
	return _parts[_part] if is_guiding() else null


func stop_adding() -> void:
	%AddChain.button_pressed = false


## The name of the next chain, without characters that a bone cannot have.
func get_chain_name() -> String:
	var chain_name: String = %ChainName.text.strip_edges().validate_node_name()
	return chain_name if chain_name else "Chain"


func get_bone_count() -> int:
	return int(%BoneCount.value)


## Only bones that the user added can be renamed or removed.
func show_bone(has_skeleton: bool, is_added: bool) -> void:
	%AddChain.disabled = not has_skeleton
	%Rename.disabled = not is_added
	%Remove.disabled = not is_added


func _on_add_chain_toggled(enabled: bool) -> void:
	%ChainSettings.visible = enabled
	%DrawHint.visible = enabled
	add_chain_toggled.emit(enabled)
	if not enabled and is_guiding():
		_parts = []
		%Guide.visible = false
		guide_ended.emit()


func _on_rename_pressed() -> void:
	rename_pressed.emit()


func _on_remove_pressed() -> void:
	remove_pressed.emit()
