extends Node3D
## Connects the toolbar and the mouse to the model and its rig.

var _selected: Joint
var _dragging := false
var _positions_before_drag: PackedVector3Array
var _undo := UndoRedo.new()

@onready var camera: FlyCamera = $FlyCamera
@onready var model: Model = $Model
@onready var rig: Rig = $Rig
@onready var skinner: Skinner = $Skinner


func _ready() -> void:
	_update_view()


func _exit_tree() -> void:
	_undo.free()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and _dragging:
		_drag_joint(event.position)
	elif event.is_action_released("select") and _dragging:
		_drop_joint()
	elif event.is_action_pressed("focus"):
		_focus()
	elif event.is_action_pressed("toggle_mirror"):
		%Mirror.button_pressed = not %Mirror.button_pressed
	elif event.is_action_pressed("redo", false, true) and not _dragging:
		_undo.redo()
	elif event.is_action_pressed("undo", false, true) and not _dragging:
		_undo.undo()


func import_model(path: String) -> void:
	if skinner.is_busy():
		%Status.text = "Wait until the weights are ready before importing another model."
		return
	var error := model.load_file(path)
	if error != OK:
		%Status.text = "Could not import %s: %s." % [path.get_file(), error_string(error)]
		return
	_remove_skeleton()
	_focus()
	_update_view()
	%Status.text = "Imported %s. Add a skeleton to continue." % path.get_file()
	if model.source_rig:
		_ask_about_skeleton()


func export_model(path: String) -> void:
	if path.get_extension().to_lower() not in ["glb", "gltf"]:
		path += ".glb"
	var error := RigExporter.save(rig, path)
	if error == OK:
		%Status.text = "Exported %s." % path
	else:
		%Status.text = "Could not export %s: %s." % [path, error_string(error)]


func _remove_skeleton() -> void:
	_selected = null
	_dragging = false
	%TestPose.button_pressed = false
	rig.clear()
	%Bones.clear()
	_undo.clear_history()


# Shows the skinned model when there is one, and enables what can be done next.
func _update_view() -> void:
	var ready_to_use := rig.is_skinned() and not skinner.is_busy()
	model.visible = not ready_to_use
	rig.meshes.visible = ready_to_use
	%AddSkeleton.disabled = not model.is_loaded() or skinner.is_busy()
	%Skin.disabled = not rig.is_created() or skinner.is_busy()
	%TestPose.disabled = not ready_to_use
	%Export.disabled = not ready_to_use


func _focus() -> void:
	if _selected:
		camera.focus_on(_selected.global_position, model.get_bounds().size.y * 0.1)
	elif model.is_loaded():
		var bounds := model.get_bounds()
		camera.focus_on(bounds.get_center(), bounds.get_longest_axis_size() * 0.65)


# --- Skeleton ---


func _ask_about_skeleton() -> void:
	var source := model.source_rig
	var text := "This model already has a skeleton with %d bones" % source.bone_names.size()
	text += " and skin weights." if source.has_weights else ", but no skin weights."
	text += "\nDo you want to use it, or start without a skeleton?"
	if source.has_animations:
		text += "\n\nThe animations in this file are not kept in either case."
	%SkeletonDialog.dialog_text = text
	%SkeletonDialog.popup_centered()


func _on_skeleton_dialog_confirmed() -> void:
	_remove_skeleton()
	rig.create_from_source(model.source_rig, model.get_bounds())
	if model.source_rig.has_weights:
		skinner.skin_from_source(model, rig)
	_fill_bone_tree()
	_update_view()
	%Status.text = "Using the skeleton of the model. Drag its joints, or turn on Test Pose to try it."
	if not rig.is_skinned():
		%Status.text = "Using the skeleton of the model. Drag its joints, then compute the weights."


func _on_add_skeleton_pressed() -> void:
	_remove_skeleton()
	rig.create(model.get_bounds())
	_fill_bone_tree()
	_update_view()
	%Status.text = "Drag the joints onto the model. Hold Shift to leave the child joints where they are."


func _fill_bone_tree() -> void:
	%Bones.create_item()
	var items: Array[TreeItem] = []
	for bone in rig.get_bone_count():
		var parent := rig.get_bone_parent(bone)
		var item: TreeItem = %Bones.create_item(items[parent] if parent >= 0 else null)
		item.set_text(0, rig.get_bone_name(bone))
		item.set_metadata(0, bone)
		items.append(item)
		if rig.get_bone_name(bone).to_lower().contains("hand"):
			item.collapsed = true


func _on_bones_item_selected() -> void:
	_select(rig.get_joint(%Bones.get_selected().get_metadata(0)))


func _select(joint: Joint) -> void:
	if _selected == joint:
		return
	if _selected:
		_selected.selected = false
	_selected = joint
	_selected.selected = true
	_update_shown_joints()
	var item: TreeItem = %Bones.get_root()
	while item and item.get_metadata(0) != joint.bone:
		item = item.get_next_in_tree()
	if item and not item.is_selected(0):
		item.uncollapse_tree()
		item.select(0)
		%Bones.scroll_to_item(item)


func _on_only_selected_toggled(_enabled: bool) -> void:
	_update_shown_joints()


func _update_shown_joints() -> void:
	rig.show_branch(_selected.bone if _selected and %OnlySelected.button_pressed else -1)


func _on_joint_grabbed(joint: Joint) -> void:
	_select(joint)
	# The click arrives one physics frame late, so the button may be up again.
	_dragging = Input.is_action_pressed("select")
	_positions_before_drag = rig.joint_positions.duplicate()


func _drag_joint(mouse: Vector2) -> void:
	var from := camera.project_ray_origin(mouse)
	var direction := camera.project_ray_normal(mouse)
	var plane := Plane(camera.basis.z, _selected.global_position)
	var target: Variant = plane.intersects_ray(from, direction)
	if %TestPose.button_pressed:
		if target != null:
			rig.pose_joint(_selected.bone, target)
		return
	if %SnapToMiddle.button_pressed:
		var inside: Variant = model.find_middle(from, direction)
		if inside != null:
			target = inside
	if target != null:
		_show_unskinned()
		rig.move_joint(_selected.bone, target, %Mirror.button_pressed, Input.is_action_pressed("move_alone"))


func _drop_joint() -> void:
	_dragging = false
	if rig.joint_positions == _positions_before_drag:
		return
	_undo.create_action("Move Joint")
	_undo.add_do_method(_set_joints.bind(rig.joint_positions.duplicate()))
	_undo.add_undo_method(_set_joints.bind(_positions_before_drag))
	_undo.commit_action()


func _set_joints(positions: PackedVector3Array) -> void:
	%TestPose.button_pressed = false
	_show_unskinned()
	rig.set_joint_positions(positions)
	if rig.keeps_weights:
		skinner.rebind(model, rig)
		_update_view()
	elif rig.is_skinned() or skinner.is_busy():
		_compute_weights()


# The weights belong to the old joints, so do not show them while joints move.
func _show_unskinned() -> void:
	model.visible = true
	rig.meshes.visible = false


# --- Weights ---


func _on_skin_pressed() -> void:
	_compute_weights()


func _compute_weights() -> void:
	rig.keeps_weights = false
	%Status.text = "Computing weights..."
	skinner.skin(model, rig)
	_update_view()


func _on_skinner_finished() -> void:
	_update_view()
	if _dragging and not %TestPose.button_pressed:
		_show_unskinned()
	%Status.text = "Weights are ready. Turn on Test Pose and drag a joint to try them."


func _on_test_pose_toggled(enabled: bool) -> void:
	rig.reset_pose()
	if enabled:
		%Status.text = "Drag a joint to bend the model. Turn off Test Pose to go back."
