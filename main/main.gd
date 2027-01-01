class_name Main
extends Node3D
## Connects the toolbar and the mouse to the model and its rig.

const COMPUTING := "Computing weights..."
# The arrows are for small corrections, so they are slower than the mouse.
const ARROW_SPEED := 0.25
const EXAMPLE := "res://example/character.glb"
# Tells a second copy of the app to show the example.
const EXAMPLE_ARGUMENT := "--example"
# Tells the app to pass on commands from an AI app, instead of opening a window.
const BRIDGE_ARGUMENT := "--mcp"

## The file that was imported last.
var model_path := ""

var _selected: Joint
var _dragging := false
var _positions_before_drag: PackedVector3Array
var _rolls_before_drag: PackedFloat32Array
var _pose_before_drag: Array[Transform3D]
var _reaches_before_drag: PackedFloat32Array
var _undo := UndoRedo.new()
# Test poses never change the skeleton, so they have their own history.
var _pose_undo := UndoRedo.new()
# Changes to the weights during a test pose. They stay when it is turned off.
var _lasting_steps: Array[Dictionary] = []
var _snapped_before_guide := true
# How the body of the model was measured, to find other parts of it later.
var _fit: HumanoidFit

@onready var camera: FlyCamera = $FlyCamera
@onready var model: Model = $Model
@onready var rig: Rig = $Rig
@onready var skinner: Skinner = $Skinner
@onready var weight_view: WeightView = $WeightView
@onready var painter: Painter = $Painter
@onready var chain_drawer: ChainDrawer = $ChainDrawer
@onready var suggester: Suggester = $Suggester
@onready var animator: TestAnimator = $TestAnimator
@onready var bone_panel: BonePanel = %BonePanel
@onready var controls: JointControls = %JointControls
@onready var test_bar: TestBar = %TestBar


func _ready() -> void:
	if BRIDGE_ARGUMENT in OS.get_cmdline_user_args():
		get_tree().change_scene_to_file.call_deferred("res://commands/mcp_bridge.tscn")
		return
	if VrView.ARGUMENT in OS.get_cmdline_user_args():
		get_tree().change_scene_to_file.call_deferred("res://vr/headset_page.tscn" if Browser.is_used() else "res://vr/vr_view.tscn")
		return
	_update_view()
	if Browser.is_used():
		# A web page cannot start programs, and cannot be reached by others.
		%AiAccess.hide()
		%OpenVr.hide()
		WebVr.ask_browser(WebVr.VR, %OpenVr.show)
		if Browser.has_example_in_address():
			show_example()
	elif EXAMPLE_ARGUMENT in OS.get_cmdline_user_args():
		show_example()
	elif DisplayServer.get_name() != "headless":
		$CommandServer.restore()


func _process(_delta: float) -> void:
	test_bar.show_state(animator)
	controls.visible = _selected != null
	if _selected:
		var bone := _selected.bone
		controls.show_joint(rig.joint_positions[bone], rig.get_bone_directions(bone), camera.global_basis, %TestPose.button_pressed)


func _exit_tree() -> void:
	_undo.free()
	_pose_undo.free()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and _dragging:
		_drag_joint(event.position)
	elif event.is_action_released("select") and _dragging:
		_finish_drag()
	elif event.is_action_pressed("focus"):
		_focus()
	elif event.is_action_pressed("toggle_mirror"):
		%Mirror.button_pressed = not %Mirror.button_pressed
	elif event.is_action_pressed("redo", false, true) and not _is_dragging():
		redo()
	elif event.is_action_pressed("undo", false, true) and not _is_dragging():
		undo()


func _is_dragging() -> bool:
	return _dragging or %Blocker.visible or controls.is_dragging() or test_bar.is_dragging() or painter.is_busy() or chain_drawer.is_busy()


func _get_history() -> UndoRedo:
	return _pose_undo if %TestPose.button_pressed else _undo


## Returns the name of what was undone, or an empty text when there is nothing.
func undo() -> String:
	_pause_animation()
	var history := _get_history()
	var action := history.get_current_action_name() if history.has_undo() else ""
	history.undo()
	return action


func redo() -> String:
	_pause_animation()
	var history := _get_history()
	return history.get_current_action_name() if history.redo() else ""


## True while the user does something that another change would disturb.
func is_user_busy() -> bool:
	return _is_dragging() or %SkeletonDialog.visible or %SkeletonOptions.visible


func is_mirrored() -> bool:
	return %Mirror.button_pressed


func is_test_posing() -> bool:
	return %TestPose.button_pressed


func get_status() -> String:
	return %Status.text


func get_selected_bone() -> int:
	return _selected.bone if _selected else -1


func select_bone(bone: int) -> void:
	_select(rig.get_joint(bone))


func import_model(path: String, scene: Node = null) -> void:
	if load_model(path, scene) and model.source_rig:
		_ask_about_skeleton()


## Shows a finished character, to see how its joints and weights are done.
func show_example() -> void:
	if not load_model(EXAMPLE):
		return
	get_window().title = "Rigstep - Example"
	use_source_skeleton()
	_select(rig.get_joint(rig.find_bone("upperarm_l")))
	%Status.text = "This is a finished example. Select a joint to see where it sits and what it moves, or turn on Test Pose to bend it."


## Opens a model without asking anything. Returns false when that fails, and the
## status bar then tells why.
func load_model(path: String, scene: Node = null) -> bool:
	if skinner.is_busy():
		%Status.text = "Wait until the weights are ready before importing another model."
		return false
	var error := model.show_scene(scene) if scene else model.load_file(path)
	if error != OK:
		%Status.text = "Could not import %s: %s." % [path.get_file(), error_string(error)]
		return false
	model_path = path
	_remove_skeleton()
	%SkeletonOptions.forget_suggestion()
	controls.set_model_height(model.get_bounds().size.y)
	_focus()
	_update_view()
	%Status.text = "Imported %s. Add a skeleton to continue." % path.get_file()
	return true


# In a window of its own, so the user can look at it while working.
func _on_open_example_pressed() -> void:
	if Browser.is_used():
		Browser.open_example()
		return
	var arguments: PackedStringArray = []
	if DisplayServer.get_screen_count() > 1:
		arguments = ["--screen", str((get_window().current_screen + 1) % DisplayServer.get_screen_count())]
	else:
		var corner := get_window().position + Vector2i(60, 60)
		arguments = ["--position", "%d,%d" % [corner.x, corner.y]]
	arguments.append_array(["--", EXAMPLE_ARGUMENT])
	if OS.create_instance(arguments) < 0:
		%Status.text = "Could not open a second window for the example."


func _on_import_pressed() -> void:
	if Browser.is_used():
		$Browser.pick_file(Browser.ACCEPTED_MODELS, _on_browser_file_picked)
	else:
		%ImportDialog.popup_centered_ratio()


# Browsers are slow to unpack the pictures of a model.
func _on_browser_file_picked(path: String) -> void:
	if skinner.is_busy():
		import_model(path) # This tells why it cannot be done now.
		return
	%Status.text = "Importing %s..." % path.get_file()
	%Blocker.show()
	var scene: Node = await _run_in_background(Model.read_file.bind(path))
	%Blocker.hide()
	import_model(path, scene)


func _on_browser_pick_failed(reason: String) -> void:
	%Status.text = "Could not import that: %s." % reason


func _on_export_pressed() -> void:
	if not Browser.is_used():
		%ExportDialog.popup_centered_ratio()
		return
	var file_name := model_path.get_file().get_basename() + "_rigged"
	%Status.text = "Exporting %s.glb..." % file_name
	%Blocker.show()
	var scene := RigExporter.create_scene(rig, file_name)
	var data: PackedByteArray = await _run_in_background(RigExporter.create_file.bind(scene))
	scene.free()
	%Blocker.hide()
	if data.is_empty():
		%Status.text = "Could not export the model."
		return
	Browser.download(data, file_name + ".glb")
	%Status.text = "Exported %s.glb. Your browser puts it with your downloads." % file_name


func _on_open_vr_pressed() -> void:
	if Browser.is_used():
		_open_vr_in_browser()
	else:
		%VrDialog.offer(model_path, model.angle)


func _on_vr_dialog_opened(is_open: bool) -> void:
	if is_open:
		%Status.text = "The model opens in a second window for the headset. You can go on here in the meantime."
	else:
		%Status.text = "Could not open a second window for VR."


func _open_vr_in_browser() -> void:
	var vr: WebVr = load("res://vr/web_vr.tscn").instantiate()
	add_child(vr)
	# Nobody sees the page now, so all power can go to the headset.
	get_viewport().disable_3d = true
	$UI.hide()
	vr.start(model, WebVr.VR)
	var problem: String = await vr.ended
	get_viewport().disable_3d = false
	$UI.show()
	%Status.text = "VR could not start. " + problem if problem else "Welcome back from VR."


func export_model(path: String) -> Error:
	if path.get_extension().to_lower() not in ["glb", "gltf"]:
		path += ".glb"
	var error := RigExporter.save(rig, path)
	if error == OK:
		%Status.text = "Exported %s." % path
	else:
		%Status.text = "Could not export %s: %s." % [path, error_string(error)]
	return error


func _remove_skeleton() -> void:
	_selected = null
	_dragging = false
	%TestPose.button_pressed = false
	%Paint.button_pressed = false
	bone_panel.stop_adding()
	painter.forget()
	rig.clear()
	_fit = null
	skinner.forget()
	%Bones.clear()
	_undo.clear_history()


# Shows the skinned model when there is one, and enables what can be done next.
func _update_view() -> void:
	var ready_to_use := rig.is_skinned() and not skinner.is_busy()
	model.visible = not ready_to_use
	rig.meshes.visible = ready_to_use
	%AddSkeleton.disabled = not model.is_loaded() or skinner.is_busy()
	%OpenVr.disabled = not model.is_loaded()
	%Skin.disabled = not rig.is_created() or skinner.is_busy()
	%Paint.disabled = not ready_to_use
	%TestPose.disabled = not ready_to_use
	%Export.disabled = not ready_to_use
	bone_panel.show_bone(rig.is_created(), _selected != null and rig.is_added(_selected.bone))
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
	use_source_skeleton()


## Uses the skeleton that came with the file.
func use_source_skeleton() -> void:
	_remove_skeleton()
	rig.create_from_source(model.source_rig, model.get_bounds())
	if model.source_rig.has_weights:
		skinner.skin_from_source(model, rig)
	_fill_bone_tree()
	_update_view()
	%Status.text = "Using the skeleton of the model. Drag its joints, or turn on Test Pose to try it."
	if not rig.is_skinned():
		%Status.text = "Using the skeleton of the model. Drag its joints, then compute the weights."


func _on_skeleton_options_confirmed() -> void:
	var parts: Array[LoosePart] = %SkeletonOptions.get_parts()
	await add_skeleton()
	_snapped_before_guide = %SnapToMiddle.button_pressed
	bone_panel.start_guide(parts)


func _on_skeleton_file_wanted() -> void:
	$Browser.pick_file(Browser.ACCEPTED_SKELETONS, %SkeletonOptions.load_file)


func _on_suggest_pressed() -> void:
	if suggester.is_busy():
		return
	%SkeletonOptions.show_waiting()
	var pictures: Array[PackedByteArray] = []
	var bounds := model.get_bounds()
	for view in Suggester.VIEWS:
		suggester.picture.aim(view, bounds.get_center(), bounds.get_longest_axis_size(), 1.0)
		pictures.append(await take_picture(suggester.picture, false, -1, Suggester.PICTURE_SIZE))
	# The user can close the dialog in the meantime.
	var suggestion: Suggestion = await suggester.ask(pictures) if %SkeletonOptions.visible else null
	%SkeletonOptions.show_suggestion(suggestion)


func _on_skeleton_options_visibility_changed() -> void:
	if not %SkeletonOptions.visible:
		suggester.cancel()


# Puts everything ready to draw the chains of one part.
func _on_part_started(part: LoosePart) -> void:
	for parent in part.parents:
		if rig.find_bone(parent) >= 0:
			select_bone(rig.find_bone(parent))
			break
	%SnapToMiddle.button_pressed = part.in_middle
	var bounds := model.get_bounds()
	camera.look_from(deg_to_rad(part.view_angle))
	camera.focus_on(bounds.get_center(), bounds.get_longest_axis_size() * 0.65)
	%Status.text = part.advice
	if part.kind != LoosePart.Kind.HAIR:
		await _place_part(part)


# Rigstep places the chains itself when it can find the part.
func _place_part(part: LoosePart) -> void:
	var what := part.title.to_lower()
	%Status.text = "Looking for the %s..." % what
	await get_tree().process_frame
	await get_tree().process_frame
	# The user can go on in the meantime.
	if bone_panel.get_part() != part:
		return
	if place_part(part.kind):
		%Status.text = "Rigstep placed the %s. Not right? Undo it and draw it yourself. Otherwise, go on with the button on the right." % what
	else:
		%Status.text = "Rigstep could not find the %s. %s" % [what, part.advice]


## Looks for a loose part in the shape of the model and gives it chains, in one
## step for undo. The number of bones depends on the length when [param count] is
## zero. Returns false when it finds nothing that is clear enough.
func place_part(kind: LoosePart.Kind, count := 0) -> bool:
	var lines := _find_part(kind)
	if lines.is_empty():
		return false
	var part: LoosePart = LoosePart.create(kind)
	for parent in part.parents:
		if rig.find_bone(parent) >= 0:
			select_bone(rig.find_bone(parent))
			break
	var bones := rig.get_bones()
	while lines:
		var line: PackedVector3Array = lines.pop_front()
		var twin := _find_twin(line, lines) if is_mirrored() else -1
		if twin >= 0:
			lines.remove_at(twin)
		var bone_count := count if count else _count_bones(line, kind)
		rig.add_chain(bones, _selected.bone, part.chain_name, line, bone_count, is_mirrored(), func(_at: Vector3) -> bool: return twin >= 0)
	_change_bones("Place %s" % part.chain_name, bones, _get_paint())
	return true


func _find_part(kind: LoosePart.Kind) -> Array[PackedVector3Array]:
	var found: Array[PackedVector3Array] = []
	if rig.find_bone("Hips") < 0 or rig.find_bone("LeftUpperArm") < 0:
		return found
	var hips := _get_place("Hips")
	if not _fit:
		_fit = HumanoidFit.new(model.get_points())
	if kind == LoosePart.Kind.TAIL:
		var tail := _fit.find_tail(hips)
		if tail:
			found.append(tail)
		return found
	var cloth := ClothFit.new(model.get_points(), _fit.get_limb_points(hips, rig.find_bone("Tail_1") >= 0))
	if kind == LoosePart.Kind.CAPE:
		return cloth.find_cape(_get_place("LeftUpperArm"), hips)
	if kind == LoosePart.Kind.SKIRT:
		var legs: Array[PackedVector3Array] = []
		for side: String in ["Left", "Right"]:
			legs.append(PackedVector3Array([_get_place(side + "UpperLeg"), _get_place(side + "LowerLeg"), _get_place(side + "Foot")]))
		return cloth.find_skirt(hips, legs, not _has_long_cape(hips.y))
	return found


func _get_place(bone_name: String) -> Vector3:
	return rig.joint_positions[rig.find_bone(bone_name)]


func _has_long_cape(hip_height: float) -> bool:
	for bone in rig.get_bone_count():
		if rig.is_added(bone) and rig.get_bone_name(bone).contains("Cape") and rig.joint_positions[bone].y < hip_height:
			return true
	return false


# The line at the same place on the other side of the body, or -1.
func _find_twin(line: PackedVector3Array, lines: Array[PackedVector3Array]) -> int:
	var height := model.get_bounds().size.y
	var start := rig.mirror_position(line[0])
	if start.distance_to(line[0]) < height * 0.05:
		return -1
	var twin := -1
	var nearest := height * 0.06
	for i in lines.size():
		var distance := lines[i][0].distance_to(start)
		if distance < nearest and absf(lines[i][-1].y - line[-1].y) < height * 0.12:
			nearest = distance
			twin = i
	return twin


# Longer parts need more bones to bend smoothly.
func _count_bones(line: PackedVector3Array, kind: LoosePart.Kind) -> int:
	var length := 0.0
	for i in range(1, line.size()):
		length += line[i - 1].distance_to(line[i])
	length /= model.get_bounds().size.y
	if kind == LoosePart.Kind.TAIL:
		return clampi(roundi(length * 10.0), 4, 8)
	return clampi(roundi(length * 8.0), 2, 6)


func _on_guide_ended() -> void:
	%SnapToMiddle.button_pressed = _snapped_before_guide
	%Status.text = "The chains are done. Check the joints, then press Compute Weights."


## Adds the skeleton that is chosen in the dialog for it. Returns what the user has
## to know about it, if anything.
func add_skeleton() -> String:
	var options: SkeletonOptions = %SkeletonOptions
	var file := options.get_file()
	var profile := file.get_profile(options) if file else options.get_profile()
	_remove_skeleton()
	if profile == null:
		_use_file_skeleton(file, null, PackedVector3Array())
		return "Rigstep does not know these bones, so the skeleton only has the right size. "
	var is_animal := file.is_animal() if file else options.is_quadruped()
	%Status.text = "Fitting the skeleton to the model..."
	# The first of these can come before the text is drawn.
	await get_tree().process_frame
	await get_tree().process_frame
	var note := ""
	%Blocker.show()
	var fit: RefCounted = await _run_in_background(options.create_fit.bind(model.get_points(), is_animal))
	var turn: float = await _run_in_background(fit.find_turn)
	if options.is_reversed():
		turn += PI
	if absf(sin(turn / 2.0)) > 0.01:
		model.turn(turn)
		_focus()
		note = "Rigstep turned the model to face forward. "
		fit = await _run_in_background(options.create_fit.bind(model.get_points(), is_animal))
	_fit = fit as HumanoidFit
	var positions: PackedVector3Array = await _run_in_background(fit.get_positions.bind(profile))
	%Blocker.hide()
	if positions.is_empty():
		note += "Rigstep could not find the arms and legs, so the skeleton only has the right height. "
	if file:
		_use_file_skeleton(file, profile, positions)
	else:
		rig.create(model.get_bounds(), profile, positions)
		_fill_bone_tree()
		_update_view()
	%Status.text = note + "Drag the joints onto the model. Hold Shift to leave the child joints where they are."
	return note


# Puts the joints where the fit found them, if it did.
func _use_file_skeleton(file: FileSkeleton, profile: SkeletonProfile, positions: PackedVector3Array) -> void:
	var source := file.create_source(model.get_bounds())
	rig.create_from_source(source, model.get_bounds())
	for bone in file.get_unweighted_bones():
		rig.unweighted_bones[bone] = true
	if positions:
		rig.set_joint_positions(file.fit(source, profile, positions))
	_fill_bone_tree()
	_update_view()
	%Status.text = "Drag the joints onto the model. Hold Shift to leave the child joints where they are."


# Runs a slow action that does not touch the scene, while the screen goes on.
func _run_in_background(action: Callable) -> Variant:
	var result := []
	var task := WorkerThreadPool.add_task(func() -> void: result.append(action.call()))
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	return result[0]


func _fill_bone_tree() -> void:
	# After a change, the same bones stay folded.
	var folded := {}
	var old: TreeItem = %Bones.get_root()
	while old:
		folded[old.get_text(0)] = old.collapsed
		old = old.get_next_in_tree()
	%Bones.clear()
	%Bones.create_item()
	var items: Array[TreeItem] = []
	for bone in rig.get_bone_count():
		var parent := rig.get_bone_parent(bone)
		var item: TreeItem = %Bones.create_item(items[parent] if parent >= 0 else null)
		item.set_text(0, rig.get_bone_name(bone))
		item.set_metadata(0, bone)
		items.append(item)
		item.collapsed = folded.get(item.get_text(0), item.get_text(0).to_lower().contains("hand"))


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
	rig.mark_roll(joint.bone)
	_update_weights()
	bone_panel.show_bone(true, rig.is_added(joint.bone))
	if bone_panel.is_adding_chain():
		_explain_chain()
	var item: TreeItem = %Bones.get_root()
	while item and item.get_metadata(0) != joint.bone:
		item = item.get_next_in_tree()
	if item and not item.is_selected(0):
		item.uncollapse_tree()
		item.select(0)
		%Bones.scroll_to_item(item)


func _on_add_chain_toggled(enabled: bool) -> void:
	if enabled:
		%TestPose.button_pressed = false
		%Paint.button_pressed = false
		_explain_chain()
	chain_drawer.enabled = enabled


func _explain_chain() -> void:
	if _selected:
		%Status.text = "Draw on the model from the root of the hair to its tip. The bones will hang on %s. Turn off Snap to Middle to stay just below the surface." % _selected.name
	else:
		%Status.text = "Pick the bone that the chain hangs on in the list on the right, such as Head for hair."


# The parent stays selected, to draw the next chain on it.
func _on_chain_drawer_drawn(line: PackedVector3Array) -> void:
	if _selected:
		add_chain(line, bone_panel.get_chain_name(), bone_panel.get_bone_count(), is_mirrored())
	else:
		_explain_chain()


## Adds a row of bones along a line to the selected bone.
func add_chain(line: PackedVector3Array, chain_name: String, count: int, mirror: bool) -> void:
	var before := rig.get_bone_count()
	var bones := rig.get_bones()
	var first := rig.add_chain(bones, _selected.bone, chain_name, line, count, mirror, model.contains)
	_change_bones("Add Chain", bones, _get_paint())
	var note := ""
	if rig.keeps_weights:
		note = " The weights of the file do not know them: paint them, or press Compute Weights."
	if bone_panel.is_guiding():
		note += " Draw another one, or go on with the button on the right."
	%Status.text = "Added %d bones, starting with %s.%s" % [rig.get_bone_count() - before, first, note]


func _on_chain_drawer_missed() -> void:
	%Status.text = "That line is next to the model. Draw it on the model."


func _on_remove_bone_pressed() -> void:
	remove_bone(_selected.bone, is_mirrored())


## Removes an added bone, with everything below it.
func remove_bone(bone: int, mirror: bool) -> void:
	var removed := PackedInt32Array([bone])
	var twin := rig.get_twin(bone)
	if mirror and twin >= 0:
		removed.append(twin)
	var bones := Rig.Bones.new()
	var numbers := rig.remove_from(bones, removed)
	# Paint is kept by the number of the bone.
	var paint := {}
	var old_paint := _get_paint()
	for point: int in old_paint:
		var painted := {}
		for old: int in old_paint[point]:
			if numbers.has(old):
				painted[numbers[old]] = old_paint[point][old]
		if painted and old_paint[point].has(PaintedWeights.RIGID):
			painted[PaintedWeights.RIGID] = 1.0
		if painted:
			paint[point] = painted
	var parent := rig.get_bone_name(rig.get_bone_parent(bone))
	_change_bones("Remove Bone", bones, paint)
	_select(rig.get_joint(rig.find_bone(parent)))


func _on_rename_bone_pressed() -> void:
	%Bones.edit_selected(true)


func _on_bones_item_edited() -> void:
	var item: TreeItem = %Bones.get_edited()
	var bone: int = item.get_metadata(0)
	rename_bone(bone, item.get_text(0), is_mirrored())
	# The new name can be refused, or cleaned up.
	item.set_text(0, rig.get_bone_name(bone))


## Returns false when the name cannot be used, and the status bar then tells why.
func rename_bone(bone: int, to: String, mirror: bool) -> bool:
	var old := rig.get_bones().names
	var names := old.duplicate()
	names[bone] = to.strip_edges().validate_node_name()
	var twin := rig.get_twin(bone)
	if mirror and twin >= 0:
		var twin_names := rig.get_twin_names(names[bone])
		if twin_names.is_empty():
			%Status.text = "Mirror needs Left or Right in the name. Turn Mirror off to rename only this bone."
			return false
		names[twin] = twin_names[0]
	for i: int in [bone, twin]:
		if i >= 0 and (names[i].is_empty() or names.count(names[i]) > 1):
			%Status.text = "Every bone needs a name of its own."
			return false
	if names == old:
		return true
	_undo.create_action("Rename Bone")
	_undo.add_do_method(_set_names.bind(names))
	_undo.add_undo_method(_set_names.bind(old))
	_undo.commit_action()
	return true


func _set_names(names: PackedStringArray) -> void:
	rig.set_names(names)
	if rig.is_skinned():
		skinner.rebind(model, rig)
	var item: TreeItem = %Bones.get_root().get_next_in_tree()
	while item:
		item.set_text(0, names[item.get_metadata(0)])
		item = item.get_next_in_tree()


func _get_paint() -> Dictionary:
	return skinner.weights.get_painted() if skinner.weights else {}


func _change_bones(action: String, bones: Rig.Bones, paint: Dictionary) -> void:
	_undo.create_action(action)
	_undo.add_do_method(_set_bones.bind(bones, paint))
	_undo.add_undo_method(_set_bones.bind(rig.get_bones(), _get_paint()))
	_undo.commit_action()


func _set_bones(bones: Rig.Bones, paint: Dictionary) -> void:
	%TestPose.button_pressed = false
	%Paint.button_pressed = false
	var selected := rig.get_bone_name(_selected.bone) if _selected else ""
	var had_weights := rig.is_skinned() or skinner.is_busy()
	_selected = null
	rig.set_bones(bones)
	_fill_bone_tree()
	if rig.find_bone(selected) >= 0:
		_select(rig.get_joint(rig.find_bone(selected)))
	if skinner.weights:
		skinner.weights.replace_painted(paint)
	if had_weights and rig.keeps_weights:
		skinner.skin_from_source(model, rig)
	elif had_weights:
		_compute_weights()
	_update_view()


func _on_only_selected_toggled(_enabled: bool) -> void:
	_update_shown_joints()


func _update_shown_joints() -> void:
	if %Paint.button_pressed and _selected:
		# Only the bone to paint, so the others do not hide the model.
		rig.show_branch(_selected.bone, 1)
		return
	rig.show_branch(_selected.bone if _selected and %OnlySelected.button_pressed else -1)


func _on_joint_grabbed(joint: Joint) -> void:
	_select(joint)
	# The click arrives one physics frame late, so the button may be up again.
	_dragging = Input.is_action_pressed("select")
	_start_drag()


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


func _on_controls_moved(axis: Vector3, pixels: float) -> void:
	var from := rig.joint_positions[_selected.bone]
	# As far as the mouse moves at the depth of the joint, times the speed.
	var depth := maxf((from - camera.global_position).dot(-camera.global_basis.z), 0.01)
	var pixel_size := 2.0 * depth * tan(deg_to_rad(camera.fov / 2.0)) / get_viewport().get_visible_rect().size.y
	_move_exactly(from + axis * pixels * pixel_size * ARROW_SPEED)


func _on_controls_position_entered(axis: int, value: float) -> void:
	_start_drag()
	var to := rig.joint_positions[_selected.bone]
	to[axis] = value
	_move_exactly(to)
	# Clicking or holding the buttons of a field makes one step to undo.
	_finish_drag("Enter %s of %s" % ["XYZ"[axis], _selected.name], UndoRedo.MERGE_ENDS)


# Never snaps to the middle of the model, unlike dragging the joint itself.
func _move_exactly(to: Vector3) -> void:
	_show_unskinned()
	rig.move_joint(_selected.bone, to, %Mirror.button_pressed, Input.is_action_pressed("move_alone"))
	if not is_equal_approx(rig.joint_positions[_selected.bone].x, to.x):
		%Status.text = "Mirror keeps %s in the middle. Turn Mirror off to move it along X." % _selected.name


func _on_controls_turned(axis: Vector3, angle: float) -> void:
	if %TestPose.button_pressed:
		rig.turn_joint(_selected.bone, axis, angle, %Mirror.button_pressed)
		return
	_show_unskinned()
	rig.roll_bone(_selected.bone, angle, %Mirror.button_pressed)
	var degrees := roundi(rad_to_deg(rig.bone_rolls[_selected.bone]))
	%Status.text = "Roll of %s: %d°" % [_selected.name, degrees]


func _on_controls_drag_ended() -> void:
	_finish_drag()


## Moves a joint in one step.
func move_joint(bone: int, to: Vector3, mirror: bool, alone: bool) -> void:
	%TestPose.button_pressed = false
	select_bone(bone)
	_start_drag()
	rig.move_joint(bone, to, mirror, alone)
	_finish_drag()


## Gives a bone another roll in one step, in radians.
func roll_bone(bone: int, roll: float, mirror: bool) -> void:
	%TestPose.button_pressed = false
	select_bone(bone)
	_start_drag()
	rig.roll_bone(bone, roll - rig.bone_rolls[bone], mirror)
	_finish_drag()


## Starts a test pose from the normal one, in one step. Every turn has a bone, an
## axis and an angle in radians. Without turns, the test pose is over.
func pose(turns: Array[Dictionary], mirror: bool) -> void:
	%TestPose.button_pressed = not turns.is_empty()
	_start_drag()
	rig.reset_pose()
	for turn in turns:
		rig.turn_joint(turn.bone, turn.axis, turn.angle, mirror)
	_finish_drag()


## Puts the model in an example pose, in one step.
func show_example_pose(example: String) -> void:
	%TestPose.button_pressed = true
	_start_drag()
	animator.show_pose(example)
	_finish_drag()


## Shows one moment of a test animation, in seconds, in one step.
func show_animation_moment(animation: String, time: float) -> void:
	%TestPose.button_pressed = true
	_start_drag()
	animator.show_moment(animation, time)
	_finish_drag()


## Plays a test animation, until the user or a command does something else.
func play_animation(animation: String) -> void:
	# The brush would have to find the model again in every frame.
	%Paint.button_pressed = false
	%TestPose.button_pressed = true
	_start_drag()
	animator.play(animation)
	%Status.text = "Playing %s. Pause it to drag a joint or paint." % animation


# The pose stays, as one step to undo from before the animation played.
func _pause_animation() -> void:
	if animator.is_playing():
		animator.pause()
		_record_pose()


func _on_test_pose_picked(example: String) -> void:
	show_example_pose(example)
	%Status.text = "Example pose: %s. Drag a joint to change it, or turn off Test Pose to go back." % example


func _on_test_animation_picked(animation: String) -> void:
	play_animation(animation)


func _on_animation_file_wanted() -> void:
	if Browser.is_used():
		$Browser.pick_file(Browser.ACCEPTED_SKELETONS, load_animations)
	else:
		%AnimationDialog.popup_centered_ratio()


## Loads the animations of a file to test with, and plays the first one. Returns
## what is wrong, or an empty text.
func load_animations(path: String) -> String:
	_pause_animation()
	%Status.text = "Loading the animations of %s..." % path.get_file()
	%Blocker.show()
	var scene: Node = await _run_in_background(Model.read_skeleton_file.bind(path))
	%Blocker.hide()
	var problem := "it cannot be read"
	if scene:
		problem = animator.load_file(path, scene)
	if problem:
		%Status.text = "Could not use the animations of %s: %s." % [path.get_file(), problem]
		return problem
	var animations := animator.get_file_animations()
	play_animation(animations[0])
	test_bar.show_examples(animator)
	if animations.size() > 1:
		%Status.text = "Loaded %d animations of %s. Pick another one under Test Animation." % [animations.size(), path.get_file()]
	return ""


func _on_test_play_toggled(playing: bool) -> void:
	if playing:
		play_animation(animator.get_animation())
	else:
		_pause_animation()


func _on_test_time_changed(time: float) -> void:
	animator.show_moment(animator.get_animation(), time)


# Remembers everything that a drag can change, to undo it later.
func _start_drag() -> void:
	_pause_animation()
	_positions_before_drag = rig.joint_positions.duplicate()
	_rolls_before_drag = rig.bone_rolls.duplicate()
	_pose_before_drag = rig.get_pose()


func _finish_drag(action := "Move Joint", merge_mode := UndoRedo.MERGE_DISABLE) -> void:
	_dragging = false
	if %TestPose.button_pressed:
		_record_pose()
	elif rig.bone_rolls != _rolls_before_drag:
		_undo.create_action("Roll Bone")
		_undo.add_do_method(_set_rolls.bind(rig.bone_rolls.duplicate()))
		_undo.add_undo_method(_set_rolls.bind(_rolls_before_drag))
		_undo.commit_action()
	elif rig.joint_positions != _positions_before_drag:
		_undo.create_action(action, merge_mode)
		_undo.add_do_method(_set_joints.bind(rig.joint_positions.duplicate()))
		_undo.add_undo_method(_set_joints.bind(_positions_before_drag))
		_undo.commit_action()
	else:
		_update_view()


func _set_joints(positions: PackedVector3Array) -> void:
	%TestPose.button_pressed = false
	_show_unskinned()
	rig.set_joint_positions(positions)
	if rig.keeps_weights:
		skinner.rebind(model, rig)
		_update_view()
	elif rig.is_skinned() or skinner.is_busy():
		_compute_weights()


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
	_forget_undone_steps()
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
	start_weights()


## Computes the weights, and removes those that were made by hand. Rigid parts
## stay rigid.
func start_weights() -> void:
	var paint := skinner.weights.get_painted() if rig.is_skinned() else {}
	if paint.is_empty() and not rig.keeps_weights:
		_compute_weights()
		return
	# This replaces weights that were made by hand, so it can be undone.
	_undo.create_action("Compute Weights")
	_undo.add_do_method(_replace_weights)
	_undo.add_undo_method(_restore_weights.bind(paint, rig.keeps_weights))
	%TestPose.button_pressed = false
	_undo.commit_action()


func _replace_weights() -> void:
	skinner.weights.clear()
	_compute_weights()


func _restore_weights(paint: Dictionary, from_file: bool) -> void:
	skinner.weights.restore(paint)
	if from_file:
		rig.keeps_weights = true
		skinner.forget_automatic()
		skinner.skin_from_source(model, rig)
		_update_view()
	else:
		_compute_weights()


func _compute_weights() -> void:
	rig.keeps_weights = false
	%Status.text = COMPUTING
	skinner.skin(model, rig)
	_update_view()


# Shows what the selected bone moves, and how far it reaches.
func _update_weights() -> void:
	var bone := _selected.bone if _selected else -1
	var is_painting: bool = %Paint.button_pressed and rig.is_skinned()
	%PaintPanel.visible = %Paint.button_pressed
	%ShowWeights.disabled = %Paint.button_pressed
	weight_view.show_bone(rig, skinner.weights, bone if %ShowWeights.button_pressed or is_painting else -1)
	painter.bone = bone if is_painting and rig.meshes.visible else -1
	%Reach.editable = bone >= 0 and not rig.keeps_weights and not rig.unweighted_bones.has(bone)
	var reach := rig.bone_reaches[bone] if bone >= 0 else 1.0
	%Reach.set_value_no_signal(reach * 100.0)
	%ReachValue.text = "%d%%" % roundi(reach * 100.0)


func _on_show_weights_toggled(_enabled: bool) -> void:
	_update_weights()


## Changes the reach of a bone in one step, where 1 is normal.
func set_reach(bone: int, reach: float, mirror: bool) -> void:
	select_bone(bone)
	_on_reach_drag_started()
	rig.set_bone_reach(bone, reach, mirror)
	_update_weights()
	_reweigh()
	_on_reach_drag_ended(true)


func _on_reach_drag_started() -> void:
	_reaches_before_drag = rig.bone_reaches.duplicate()


func _on_reach_value_changed(value: float) -> void:
	rig.set_bone_reach(_selected.bone, value / 100.0, %Mirror.button_pressed)
	%ReachValue.text = "%d%%" % roundi(value)
	_reweigh()


func _on_reach_drag_ended(_changed: bool) -> void:
	if rig.bone_reaches == _reaches_before_drag:
		return
	_record_weights("Change Reach", _set_reaches.bind(rig.bone_reaches.duplicate()), _set_reaches.bind(_reaches_before_drag))


func _on_paint_toggled(enabled: bool) -> void:
	if enabled:
		_pause_animation()
		bone_panel.stop_adding()
	_update_shown_joints()
	_update_weights()
	if enabled:
		%Status.text = "Paint on the model with the left mouse button. Pick another bone in the list on the right."
		if not _selected:
			%Status.text = "Pick the bone to paint in the list on the right."


func _on_painter_painted(action: String, before: Dictionary, after: Dictionary) -> void:
	_record_weights(action, painter.show_painted.bind(after), painter.show_painted.bind(before))


# Weights can also change in a test pose, but have to stay when that is over.
func _record_weights(action: String, do: Callable, undo: Callable) -> void:
	if %TestPose.button_pressed:
		_forget_undone_steps()
		_add_step(_pose_undo, action, do, undo)
		_lasting_steps.append({version = _pose_undo.get_version(), action = action, do = do, undo = undo})
	else:
		_add_step(_undo, action, do, undo)


func _add_step(history: UndoRedo, action: String, do: Callable, undo: Callable) -> void:
	history.create_action(action)
	history.add_do_method(do)
	history.add_undo_method(undo)
	history.commit_action(false)


func _forget_undone_steps() -> void:
	while _lasting_steps and _lasting_steps[-1].version > _pose_undo.get_version():
		_lasting_steps.pop_back()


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
	_forget_undone_steps()
	for step in _lasting_steps:
		_add_step(_undo, step.action, step.do, step.undo)
	_lasting_steps.clear()
	_pose_undo.clear_history()
	animator.stop()
	test_bar.visible = enabled
	if enabled:
		test_bar.show_examples(animator)
	rig.reset_pose()
	if enabled:
		bone_panel.stop_adding()
		%Status.text = "Drag a joint, or a ring in the corner, to bend the model, or try an example at the top. Turn off Test Pose to go back."


# --- Other programs ---


## Takes a picture of the model for another program. With a bone in [param
## weights_of], the colors show what that bone moves.
func take_picture(picture: Picture, show_skeleton: bool, weights_of: int, pixels := 1000) -> PackedByteArray:
	rig.show_branch(-1)
	rig.roll_dot.visible = false
	await get_tree().process_frame
	weight_view.show_bone(rig, skinner.weights, weights_of)
	var file := picture.take(show_skeleton, pixels)
	rig.roll_dot.visible = _selected != null
	_update_shown_joints()
	_update_weights()
	return file


func _on_command_finished(command: String, result: Commands.Result) -> void:
	if %Status.text != COMPUTING:
		%Status.text = "AI Access: %s. %s" % [command, result.text.get_slice("\n", 0)]


func _on_ai_access_changed(is_running: bool) -> void:
	%AiAccess.text = "AI Access: On" if is_running else "AI Access..."
