class_name Commands
extends Node
## Lets another program do what the user can do in the window.
##
## Every tool of [CommandList] has a method here with the same name. They use the
## same steps as the buttons and the mouse, so the user sees what changes and can
## undo it.

## Programs give up on a command after a minute.
const MAX_WAIT := 45.0


## What a command answers.
class Result:
	var text := ""
	var is_error := false
	## A JPEG file, for pictures.
	var picture := PackedByteArray()

	func _init(message: String, failed := false) -> void:
		text = message
		is_error = failed


@export var main: Main

var _is_running := false
# The model as it is in the last picture. It is another one after an import or a
# turn, and nothing in a test pose.
var _pictured: MeshPoints

@onready var picture: Picture = $Picture


## Runs one command with arguments that came from JSON. A second command waits
## until the first one is done.
func run(command: String, arguments: Dictionary) -> Result:
	var tool := CommandList.find(command)
	if tool.is_empty():
		return _fail("Rigstep has no command %s." % command)
	var mistake := CommandList.find_mistake(arguments, tool.inputSchema, "The input")
	if mistake:
		return _fail(mistake)
	while _is_running:
		await get_tree().process_frame
	if main.is_user_busy():
		return _fail("The user is busy in Rigstep, with the mouse or with a question on the screen. Try again in a moment.")
	_is_running = true
	var result: Result = await call(command, arguments)
	_is_running = false
	return result


func _fail(message: String) -> Result:
	return Result.new(message, true)


# --- Looking ---


func get_state(_arguments: Dictionary) -> Result:
	var model := main.model
	var rig := main.rig
	if not model.is_loaded():
		return Result.new("No model is open. Use import_model.")
	var bounds := model.get_bounds()
	var lines := PackedStringArray()
	lines.append("Model: %s" % main.model_path)
	lines.append("Size: from %s to %s, so %.3f high." % [_write(bounds.position), _write(bounds.end), bounds.size.y])
	if model.source_rig:
		lines.append("The file has a skeleton of its own with %d bones." % model.source_rig.bone_names.size())
	if rig.is_created():
		var added := range(rig.get_bone_count()).filter(rig.is_added).size()
		lines.append("Skeleton: %d bones, of which %d in added chains." % [rig.get_bone_count(), added])
	else:
		lines.append("Skeleton: none yet. Use add_skeleton.")
	lines.append("Weights: %s" % _describe_weights())
	if main.get_selected_bone() >= 0:
		lines.append("Selected bone: %s" % rig.get_bone_name(main.get_selected_bone()))
	lines.append("Mirror: %s. Test pose: %s." % ["on" if main.is_mirrored() else "off", "on" if main.is_test_posing() else "off"])
	return Result.new("\n".join(lines))


func _describe_weights() -> String:
	if main.skinner.is_busy():
		return "being computed."
	if not main.rig.is_skinned():
		return "none yet. Use compute_weights."
	var from := "from the file" if main.rig.keeps_weights else "computed by Rigstep"
	return from + (", with paint of the user on top." if main.skinner.weights.is_painted() else ".")


func get_bones(_arguments: Dictionary) -> Result:
	var rig := main.rig
	if not rig.is_created():
		return _fail("There is no skeleton yet. Use add_skeleton.")
	var lines := PackedStringArray(["name | parent | place of the joint at rest"])
	for bone in rig.get_bone_count():
		var parent := rig.get_bone_parent(bone)
		var line := "%s | %s | %s" % [rig.get_bone_name(bone), rig.get_bone_name(parent) if parent >= 0 else "-", _write(rig.joint_positions[bone])]
		if rig.is_added(bone):
			line += " | added"
		if not is_zero_approx(rig.bone_rolls[bone]):
			line += " | roll %d degrees" % roundi(rad_to_deg(rig.bone_rolls[bone]))
		if not is_equal_approx(rig.bone_reaches[bone], 1.0):
			line += " | reach %d%%" % roundi(rig.bone_reaches[bone] * 100.0)
		lines.append(line)
	return Result.new("\n".join(lines))


func take_picture(arguments: Dictionary) -> Result:
	var model := main.model
	var rig := main.rig
	if not model.is_loaded():
		return _fail("No model is open. Use import_model.")
	if not await _wait_for_weights():
		return _still_computing()
	var bounds := model.get_bounds()
	var center := bounds.get_center()
	var zoom := 1.0
	if arguments.has("focus_bone"):
		var focus := rig.find_bone(arguments.focus_bone)
		if focus < 0:
			return _no_bone(arguments.focus_bone)
		center = rig.get_bone_global_pose(focus).origin
		zoom = 5.0
	zoom = arguments.get("zoom", zoom)
	var weights_of := -1
	if arguments.has("weights_of"):
		weights_of = rig.find_bone(arguments.weights_of)
		if weights_of < 0:
			return _no_bone(arguments.weights_of)
		if not rig.is_skinned():
			return _fail("There are no weights yet. Use compute_weights.")
	var view: String = arguments.get("view", "front")
	var show_skeleton: bool = arguments.get("show_skeleton", true) and rig.is_created()

	picture.aim(view, center, bounds.get_longest_axis_size(), zoom)
	var file: PackedByteArray = await main.take_picture(picture, show_skeleton, weights_of)
	if file.is_empty():
		return _fail("Rigstep cannot take pictures here, because it runs without a window.")
	_pictured = null if main.is_test_posing() else model.get_points()
	var text := "Seen from: %s. One pixel is %.5f units of the model." % [view.replace("_", " "), picture.camera.size / picture.size.y]
	if main.is_test_posing():
		text += "\nThis is a test pose, so its places cannot be used for move_joint and add_chain."
	if show_skeleton:
		var places := PackedStringArray()
		for bone in rig.get_bone_count():
			var place := picture.get_point(rig.get_bone_global_pose(bone).origin)
			if Rect2(Vector2.ZERO, picture.size).has_point(place):
				places.append("%s [%d, %d]" % [rig.get_bone_name(bone), roundi(place.x), roundi(place.y)])
		text += "\nJoints in the picture: " + ", ".join(places)
	var result := Result.new(text)
	result.picture = file
	return result


# --- Model and skeleton ---


func import_model(arguments: Dictionary) -> Result:
	var path: String = arguments.path
	if not path.is_absolute_path() or path.get_extension().to_lower() not in ["glb", "gltf"]:
		return _fail("path has to be the full path of a .glb or .gltf file.")
	if not FileAccess.file_exists(path):
		return _fail("There is no file %s." % path)
	if not await _wait_for_weights():
		return _still_computing()
	if not main.load_model(path):
		return _fail(main.get_status())
	await _wait_for_physics()
	var source := main.model.source_rig
	if source == null:
		return Result.new("Opened %s. It has no skeleton yet." % path.get_file())
	if not arguments.get("use_its_skeleton", false):
		return Result.new("Opened %s without the skeleton of %d bones that is in the file." % [path.get_file(), source.bone_names.size()])
	main.use_source_skeleton()
	return Result.new("Opened %s with its own skeleton of %d bones%s." % [path.get_file(), source.bone_names.size(), " and its weights" if source.has_weights else ", but it has no weights"])


func add_skeleton(arguments: Dictionary) -> Result:
	if not main.model.is_loaded():
		return _fail("No model is open. Use import_model.")
	if not await _wait_for_weights():
		return _still_computing()
	if (arguments.template == "file") != arguments.has("file"):
		return _fail("The template file and the input file need each other.")
	var is_quadruped: bool = arguments.template == "quadruped"
	var options: SkeletonOptions = main.get_node("%SkeletonOptions")
	options.choose(SkeletonOptions.Template.QUADRUPED if is_quadruped else SkeletonOptions.Template.HUMANOID,
			int(arguments.get("neck_bones", 2)), int(arguments.get("tail_bones", 4)), arguments.get("head_at_other_end", false))
	if arguments.has("file"):
		var problem := _check_path(arguments.file)
		problem = problem if problem else options.load_file(arguments.file)
		if problem:
			return _fail("Could not use %s: %s." % [arguments.file, problem])
		options.choose(SkeletonOptions.Template.FILE)
	var note := await main.add_skeleton()
	await _wait_for_physics()
	return Result.new("Added a %s skeleton with %d bones. %s" % [arguments.file.get_file() if arguments.has("file") else arguments.template, main.rig.get_bone_count(), note])


func move_joint(arguments: Dictionary) -> Result:
	var rig := main.rig
	var bone := rig.find_bone(arguments.bone)
	if bone < 0:
		return _no_bone(arguments.bone)
	if arguments.has("position") == arguments.has("picture_point"):
		return _fail("Give either position or picture_point.")
	var to: Vector3
	if arguments.has("position"):
		to = Vector3(arguments.position[0], arguments.position[1], arguments.position[2])
	else:
		if not _can_point():
			return _no_picture()
		var point := Vector2(arguments.picture_point[0], arguments.picture_point[1])
		var inside: Variant = main.model.find_middle(picture.camera.project_ray_origin(point), picture.camera.project_ray_normal(point))
		if inside == null:
			return _fail("That place is next to the model.")
		to = inside
	var mirror := _is_mirrored(arguments)
	main.move_joint(bone, to, mirror, arguments.get("alone", false))
	var text := "%s is at %s now." % [arguments.bone, _write(rig.joint_positions[bone])]
	if not is_equal_approx(rig.joint_positions[bone].x, to.x):
		text += " Mirror kept it in the middle of the body."
	return Result.new(text + _name_twin(bone, mirror))


func roll_bone(arguments: Dictionary) -> Result:
	var bone := main.rig.find_bone(arguments.bone)
	if bone < 0:
		return _no_bone(arguments.bone)
	var mirror := _is_mirrored(arguments)
	main.roll_bone(bone, deg_to_rad(arguments.degrees), mirror)
	return Result.new("%s has a roll of %d degrees now.%s" % [arguments.bone, roundi(rad_to_deg(main.rig.bone_rolls[bone])), _name_twin(bone, mirror)])


func add_chain(arguments: Dictionary) -> Result:
	var rig := main.rig
	var parent := rig.find_bone(arguments.parent)
	if parent < 0:
		return _no_bone(arguments.parent)
	if not _can_point():
		return _no_picture()
	var chain_name: String = arguments.name.strip_edges().validate_node_name()
	if chain_name.is_empty():
		return _fail("name has to have letters in it.")
	var points := PackedVector2Array()
	for point: Array in arguments.points:
		points.append(Vector2(point[0], point[1]))
	if points[0].distance_to(points[-1]) < 5.0:
		return _fail("The line is too short. Take a close-up with take_picture first.")
	var line := main.chain_drawer.trace(points, picture.camera, not arguments.get("near_surface", false))
	if line.is_empty():
		return _fail("That line is next to the model.")
	var before := rig.get_bone_count()
	main.select_bone(parent)
	main.add_chain(line, chain_name, int(arguments.get("bone_count", 3)), _is_mirrored(arguments))
	return _list_added(before)


func place_part(arguments: Dictionary) -> Result:
	var rig := main.rig
	if rig.find_bone("Hips") < 0:
		return _no_bone("Hips")
	if arguments.part == "tail" and rig.find_bone("Tail") >= 0:
		return _fail("This skeleton has tail bones already.")
	var before := rig.get_bone_count()
	if not main.place_part(LoosePart.Kind[arguments.part.to_upper()], int(arguments.get("bone_count", 0))):
		return _fail("Rigstep could not find a %s. If there is one, use add_chain." % arguments.part)
	return _list_added(before)


func _list_added(before: int) -> Result:
	var names := PackedStringArray()
	for bone in range(before, main.rig.get_bone_count()):
		names.append(main.rig.get_bone_name(bone))
	return Result.new("Added %s." % ", ".join(names))


func rename_bone(arguments: Dictionary) -> Result:
	var bone := main.rig.find_bone(arguments.bone)
	if bone < 0:
		return _no_bone(arguments.bone)
	if not main.rig.is_added(bone):
		return _not_added(arguments.bone)
	var mirror := _is_mirrored(arguments)
	if not main.rename_bone(bone, arguments.name, mirror):
		return _fail(main.get_status())
	return Result.new("%s is called %s now.%s" % [arguments.bone, main.rig.get_bone_name(bone), _name_twin(bone, mirror)])


func remove_bone(arguments: Dictionary) -> Result:
	var bone := main.rig.find_bone(arguments.bone)
	if bone < 0:
		return _no_bone(arguments.bone)
	if not main.rig.is_added(bone):
		return _not_added(arguments.bone)
	var before := main.rig.get_bone_count()
	main.remove_bone(bone, _is_mirrored(arguments))
	return Result.new("Removed %d bones." % (before - main.rig.get_bone_count()))


# --- Weights ---


func compute_weights(_arguments: Dictionary) -> Result:
	if not main.rig.is_created():
		return _fail("There is no skeleton yet. Use add_skeleton.")
	if not await _wait_for_weights():
		return _still_computing()
	main.start_weights()
	if not await _wait_for_weights():
		return Result.new("Rigstep is still computing the weights of this large model. Use get_state later to see whether they are ready.")
	return Result.new("The weights are ready. Try them with test_pose.")


func set_reach(arguments: Dictionary) -> Result:
	var rig := main.rig
	var bone := rig.find_bone(arguments.bone)
	if bone < 0:
		return _no_bone(arguments.bone)
	if rig.unweighted_bones.has(bone):
		return _fail("%s moves nothing by itself, so it has no reach." % arguments.bone)
	if not await _wait_for_weights():
		return _still_computing()
	if rig.keeps_weights or not rig.is_skinned():
		return _fail("Reach only works for weights that Rigstep computed. Use compute_weights.")
	var mirror := _is_mirrored(arguments)
	main.set_reach(bone, arguments.percent / 100.0, mirror)
	await _wait_for_weights()
	return Result.new("%s has a reach of %d%% now.%s" % [arguments.bone, roundi(rig.bone_reaches[bone] * 100.0), _name_twin(bone, mirror)])


func test_pose(arguments: Dictionary) -> Result:
	if not await _wait_for_weights():
		return _still_computing()
	if not main.rig.is_skinned():
		return _fail("There are no weights yet. Use compute_weights.")
	var turns: Array[Dictionary] = []
	for turn: Dictionary in arguments.turns:
		var bone := main.rig.find_bone(turn.bone)
		if bone < 0:
			return _no_bone(turn.bone)
		var axis: Vector3 = {x = Vector3.RIGHT, y = Vector3.UP, z = Vector3.BACK}[turn.axis]
		turns.append({bone = bone, axis = axis, angle = deg_to_rad(turn.degrees)})
	main.pose(turns, _is_mirrored(arguments))
	if turns.is_empty():
		return Result.new("The test pose is off.")
	return Result.new("The model is in a test pose. Look at it with take_picture.")


func show_example(arguments: Dictionary) -> Result:
	if arguments.has("pose") and arguments.has("animation"):
		return _fail("Give either pose or animation.")
	if arguments.has("moment") and not arguments.has("animation"):
		return _fail("moment only works with animation.")
	if not await _wait_for_weights():
		return _still_computing()
	if not main.rig.is_skinned():
		return _fail("There are no weights yet. Use compute_weights.")
	var poses := main.animator.get_poses()
	var animations := main.animator.get_file_animations() + main.animator.get_animations()
	if animations.is_empty():
		return _fail("There are no examples for this skeleton. Use test_pose.")
	var names := "Poses: %s.\nAnimations: %s." % [", ".join(poses), ", ".join(animations)]
	if arguments.get("pose", "") not in poses + PackedStringArray([""]) or arguments.get("animation", "") not in animations + PackedStringArray([""]):
		return _fail("There is no example with that name. " + names)
	if not arguments.has("pose") and not arguments.has("animation"):
		return Result.new(names)
	if arguments.has("pose"):
		main.show_example_pose(arguments.pose)
		return Result.new("The model is in the pose %s. Look at it with take_picture." % arguments.pose)
	if not arguments.has("moment"):
		main.play_animation(arguments.animation)
		return Result.new("%s is playing in the app. Use a moment to look at it with take_picture." % arguments.animation)
	main.show_animation_moment(arguments.animation, arguments.moment * main.animator.get_length_of(arguments.animation))
	return Result.new("The model is at that moment of %s. Look at it with take_picture." % arguments.animation)


func load_animations(arguments: Dictionary) -> Result:
	if not await _wait_for_weights():
		return _still_computing()
	if not main.rig.is_skinned():
		return _fail("There are no weights yet. Use compute_weights.")
	var problem := _check_path(arguments.path)
	problem = problem if problem else await main.load_animations(arguments.path)
	if problem:
		return _fail("Could not use %s: %s." % [arguments.path, problem])
	return Result.new("Loaded: %s. Look at them with show_example." % ", ".join(main.animator.get_file_animations()))


# --- Steps and files ---


func undo(_arguments: Dictionary) -> Result:
	var action := main.undo()
	return Result.new("Undone: %s." % action) if action else _fail("There is nothing to undo.")


func redo(_arguments: Dictionary) -> Result:
	var action := main.redo()
	return Result.new("Done again: %s." % action) if action else _fail("There is nothing to do again.")


func export_model(arguments: Dictionary) -> Result:
	var path: String = arguments.path
	if not path.is_absolute_path() or path.get_extension().to_lower() not in ["glb", "gltf"]:
		return _fail("path has to be a full path that ends in .glb or .gltf.")
	if FileAccess.file_exists(path) and not arguments.get("overwrite", false):
		return _fail("%s exists already. Choose another name, or ask the user whether it can be replaced." % path)
	if not await _wait_for_weights():
		return _still_computing()
	if not main.rig.is_skinned():
		return _fail("There are no weights yet. Use compute_weights.")
	var error := main.export_model(path)
	return Result.new(main.get_status(), error != OK)


# --- Helpers ---


# Returns what is wrong with the path of a skeleton or animation.
func _check_path(path: String) -> String:
	if not path.is_absolute_path() or path.get_extension().to_lower() not in Browser.MODEL_TYPES:
		return "it has to be the full path of a .glb, .gltf or .fbx file"
	return "" if FileAccess.file_exists(path) else "there is no such file"


# Returns false when it takes too long.
func _wait_for_weights() -> bool:
	var end := Time.get_ticks_msec() + int(MAX_WAIT * 1000.0)
	while main.skinner.is_busy():
		if Time.get_ticks_msec() > end:
			return false
		await get_tree().process_frame
	return true


func _can_point() -> bool:
	return _pictured != null and _pictured == main.model.get_points()


# A new model can be pointed at after this.
func _wait_for_physics() -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame


func _is_mirrored(arguments: Dictionary) -> bool:
	return arguments.get("mirror", main.is_mirrored())


func _name_twin(bone: int, mirror: bool) -> String:
	var twin := main.rig.get_twin(bone)
	return " %s follows on the other side." % main.rig.get_bone_name(twin) if mirror and twin >= 0 else ""


func _write(place: Vector3) -> String:
	return "[%.3f, %.3f, %.3f]" % [place.x, place.y, place.z]


func _no_bone(bone_name: String) -> Result:
	return _fail("There is no bone %s. Use get_bones for the names." % bone_name)


func _not_added(bone_name: String) -> Result:
	return _fail("%s belongs to the template or the file, so its name has to stay. Only bones of a chain can be changed." % bone_name)


func _no_picture() -> Result:
	return _fail("Use take_picture first, without a test pose. Places are those in the last picture.")


func _still_computing() -> Result:
	return _fail("Rigstep is still computing weights. Try again in a moment.")
