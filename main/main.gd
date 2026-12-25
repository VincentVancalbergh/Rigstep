extends Node3D
## Connects the toolbar and the mouse to the model and its rig.

const COMPUTING := "Computing weights..."

var _selected: Joint
var _dragging := false
var _ring: RotationRing
var _positions_before_drag: PackedVector3Array
var _rolls_before_drag: PackedFloat32Array
var _pose_before_drag: Array[Transform3D]
var _reaches_before_drag: PackedFloat32Array
var _undo := UndoRedo.new()
# Test poses never change the skeleton, so they have their own history.
var _pose_undo := UndoRedo.new()

@onready var camera: FlyCamera = $FlyCamera
@onready var model: Model = $Model
@onready var rig: Rig = $Rig
@onready var skinner: Skinner = $Skinner
@onready var weight_view: WeightView = $WeightView


func _ready() -> void:
	_update_view()


func _exit_tree() -> void:
	_undo.free()
	_pose_undo.free()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and _dragging:
		_drag_joint(event.position)
	elif event.is_action_released("select") and _dragging:
		_drop_joint()
	elif event is InputEventMouseMotion and _ring:
		_drag_ring(event.position)
	elif event.is_action_released("select") and _ring:
		_drop_ring()
	elif event.is_action_pressed("focus"):
		_focus()
	elif event.is_action_pressed("toggle_mirror"):
		%Mirror.button_pressed = not %Mirror.button_pressed
	elif event.is_action_pressed("redo", false, true) and not _is_dragging():
		_get_history().redo()
	elif event.is_action_pressed("undo", false, true) and not _is_dragging():
		_get_history().undo()


func _is_dragging() -> bool:
	return _dragging or _ring != null


func _get_history() -> UndoRedo:
	return _pose_undo if %TestPose.button_pressed else _undo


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
	_ring = null
	%TestPose.button_pressed = false
	rig.clear()
	skinner.forget()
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
	_update_weights()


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
	_update_rings()
	_update_weights()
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


func _update_rings() -> void:
	rig.show_rings(_selected.bone if _selected else -1, %TestPose.button_pressed)


func _on_joint_grabbed(joint: Joint) -> void:
	_select(joint)
	# The click arrives one physics frame late, so the button may be up again.
	_dragging = Input.is_action_pressed("select")
	_positions_before_drag = rig.joint_positions.duplicate()
	_pose_before_drag = rig.get_pose()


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
	if %TestPose.button_pressed:
		_record_pose()
		return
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


func _on_ring_grabbed(ring: RotationRing) -> void:
	_ring = ring if Input.is_action_pressed("select") else null
	_rolls_before_drag = rig.bone_rolls.duplicate()
	_pose_before_drag = rig.get_pose()


func _drag_ring(mouse: Vector2) -> void:
	var angle := _ring.drag(mouse)
	if %TestPose.button_pressed:
		rig.turn_joint(_selected.bone, _ring.get_axis(), angle, %Mirror.button_pressed)
		return
	_show_unskinned()
	rig.roll_bone(_selected.bone, angle, %Mirror.button_pressed)
	var degrees := roundi(rad_to_deg(rig.bone_rolls[_selected.bone]))
	%Status.text = "Roll of %s: %d°" % [rig.get_bone_name(_selected.bone), degrees]


func _drop_ring() -> void:
	_ring = null
	if %TestPose.button_pressed:
		_record_pose()
		return
	if rig.bone_rolls == _rolls_before_drag:
		_update_view()
		return
	_undo.create_action("Roll Bone")
	_undo.add_do_method(_set_rolls.bind(rig.bone_rolls.duplicate()))
	_undo.add_undo_method(_set_rolls.bind(_rolls_before_drag))
	_undo.commit_action()


# Rolling a bone does not change which parts of the model it moves.
func _set_rolls(rolls: PackedFloat32Array) -> void:
	rig.set_bone_rolls(rolls)
	if rig.is_skinned():
		skinner.rebind(model, rig)
	_update_view()


func _record_pose() -> void:
	var pose := rig.get_pose()
	if pose == _pose_before_drag:
		return
	_pose_undo.create_action("Pose Joint")
	_pose_undo.add_do_method(rig.set_pose.bind(pose))
	_pose_undo.add_undo_method(rig.set_pose.bind(_pose_before_drag))
	_pose_undo.commit_action()


# The weights belong to the old joints, so do not show them while joints move.
func _show_unskinned() -> void:
	model.visible = true
	rig.meshes.visible = false


# --- Weights ---


func _on_skin_pressed() -> void:
	_compute_weights()


func _compute_weights() -> void:
	rig.keeps_weights = false
	%Status.text = COMPUTING
	skinner.skin(model, rig)
	_update_view()


# Shows what the selected bone moves, and how far it reaches.
func _update_weights() -> void:
	var bone := _selected.bone if _selected else -1
	weight_view.show_bone(rig, bone if %ShowWeights.button_pressed else -1)
	%Reach.editable = bone >= 0 and not rig.keeps_weights and not rig.unweighted_bones.has(bone)
	var reach := rig.bone_reaches[bone] if bone >= 0 else 1.0
	%Reach.set_value_no_signal(reach * 100.0)
	%ReachValue.text = "%d%%" % roundi(reach * 100.0)


func _on_show_weights_toggled(_enabled: bool) -> void:
	_update_weights()


func _on_reach_drag_started() -> void:
	_reaches_before_drag = rig.bone_reaches.duplicate()


func _on_reach_value_changed(value: float) -> void:
	rig.set_bone_reach(_selected.bone, value / 100.0, %Mirror.button_pressed)
	%ReachValue.text = "%d%%" % roundi(value)
	_reweigh()


func _on_reach_drag_ended(_changed: bool) -> void:
	if rig.bone_reaches == _reaches_before_drag:
		return
	_get_history().create_action("Change Reach")
	_get_history().add_do_method(_set_reaches.bind(rig.bone_reaches.duplicate()))
	_get_history().add_undo_method(_set_reaches.bind(_reaches_before_drag))
	_get_history().commit_action(false)


func _set_reaches(reaches: PackedFloat32Array) -> void:
	rig.bone_reaches = reaches.duplicate()
	_update_weights()
	_reweigh()


# The model stays visible, with its old weights until the new ones are ready.
func _reweigh() -> void:
	if skinner.can_reweigh():
		skinner.reweigh(model, rig)


func _on_skinner_finished() -> void:
	_update_view()
	if _is_dragging() and not %TestPose.button_pressed:
		_show_unskinned()
	if %Status.text == COMPUTING:
		%Status.text = "Weights are ready. Turn on Test Pose and drag a joint to try them."


func _on_test_pose_toggled(enabled: bool) -> void:
	_pose_undo.clear_history()
	rig.reset_pose()
	_update_rings()
	if enabled:
		%Status.text = "Drag a joint or one of its rings to bend the model. Turn off Test Pose to go back."
