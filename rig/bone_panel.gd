class_name BonePanel
extends PanelContainer
## The buttons to add, rename and remove bones.

signal add_chain_toggled(enabled: bool)
signal rename_pressed
signal remove_pressed


func _ready() -> void:
	%ChainSettings.visible = false
	# So that keys work for the camera again.
	for field: LineEdit in [%ChainName, %BoneCount.get_line_edit()]:
		field.text_submitted.connect(func(_text: String) -> void: field.release_focus())


func is_adding_chain() -> bool:
	return %AddChain.button_pressed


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
	add_chain_toggled.emit(enabled)


func _on_rename_pressed() -> void:
	rename_pressed.emit()


func _on_remove_pressed() -> void:
	remove_pressed.emit()
