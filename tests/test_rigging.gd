extends SceneTree
## Rigs the test character from import to export without a window.
##
## Run: godot --headless --path . -s tests/test_rigging.gd

var _failures := 0


func _initialize() -> void:
	var main: Node = load("res://main/main.tscn").instantiate()
	root.add_child(main)
	await physics_frame
	var model: Model = main.get_node("Model")
	var rig: Rig = main.get_node("Rig")
	var skinner: Skinner = main.get_node("Skinner")
	var folder := ProjectSettings.globalize_path("res://tests/")

	main.import_model(folder + "test_rigging.gd")
	_check(not model.is_loaded(), "a file that is not a model is refused")
	main.import_model(folder + "character.glb")
	_check(model.is_loaded(), "the character is imported")
	await physics_frame
	await physics_frame

	# The upper leg is a closed tube around x = 0.1.
	var middle: Variant = model.find_middle(Vector3(0.11, 0.5, 5), Vector3.FORWARD)
	_check(middle != null and absf(middle.z) < 0.03, "a joint lands in the middle of the leg")
	_check(model.find_middle(Vector3(3, 0.5, 5), Vector3.FORWARD) == null, "a ray next to the model misses")

	_check_travel_weights()
	_check_paint_surface(rig)
	rig.create(model.get_bounds())
	var arm := rig.find_bone("LeftUpperArm")
	var elbow := rig.find_bone("LeftLowerArm")
	rig.move_joint(arm, Vector3(0.19, 1.42, 0), true)
	var twin := rig.joint_positions[rig.find_bone("RightUpperArm")]
	_check(twin.is_equal_approx(Vector3(-0.19, 1.42, 0)), "the other arm is mirrored")
	var hand := rig.joint_positions[rig.find_bone("LeftHand")]
	rig.move_joint(elbow, Vector3(0.45, 1.42, 0), true, true)
	_check(rig.joint_positions[rig.find_bone("LeftHand")] == hand, "moving a joint alone leaves its children")
	for bone in rig.get_bone_count():
		if not rig.get_bone_global_rest(bone).origin.is_equal_approx(rig.joint_positions[bone]):
			_check(false, "rest of %s matches its joint" % rig.get_bone_name(bone))

	await _check_toggles(main)
	_check_roll(main)
	_check_exact_moves(main)

	skinner.skin(model, rig)
	await skinner.finished
	_check(rig.is_skinned(), "the model is skinned")
	_check_weights(rig)
	var before := _get_weights(rig)
	main._set_joints(_moved(rig, elbow, Vector3(-0.08, 0, 0)))
	await skinner.finished
	_check(_get_weights(rig) != before, "weights follow a moved joint")

	_check_skinned_roll(main)
	await _check_reach(main)
	await _check_test_pose(main)
	await _check_examples(main, "LeftUpperArm", "LeftHand", "the test character")
	await _check_painting(main)
	_check_lasso(main)
	await _check_rigid(main)
	_check_snapping()
	_check_painting_in_pose(main)
	await _check_computing_over_paint(main)
	_check_export(rig)
	await _check_existing_skeleton(main, folder)
	await _check_example(main)
	await _check_quadrupeds(main)
	await _check_humanoids(main)
	main.import_model(folder + "character.glb")
	await _check_skeleton_from_file(main)
	await _check_chains(main)
	await _check_chains_on_file(main)
	await process_frame
	main.free()
	print("FAILED: %d" % _failures if _failures else "All tests passed.")
	quit(1 if _failures else 0)


func _check_quadrupeds(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	var options: SkeletonOptions = main.get_node("%SkeletonOptions")
	var profile := QuadrupedFit.resize_chain(options.quadruped, "Tail", 0)
	_check(profile.find_bone("Tail") < 0 and profile.bone_size == options.quadruped.bone_size - 4, "a tail can be left out")
	profile = QuadrupedFit.resize_chain(options.quadruped, "Neck", 4)
	_check(profile.get_bone_parent(profile.find_bone("Head")) == "Neck4", "the head sits on the last bone of a longer neck")
	_check(options.quadruped.find_bone("Neck3") < 0, "the template itself does not change")
	options.choose(SkeletonOptions.Template.QUADRUPED)
	# The neck of a horse stands up, and its tail hangs down.
	for animal: Array in [["dog", 0.0], ["dog", 90.0], ["dog", -90.0], ["horse", 180.0]]:
		var is_horse: bool = animal[0] == "horse"
		options.get_node("%NeckBones").value = 3 if is_horse else 2
		_import_animal(main, is_horse, animal[1])
		await _add_skeleton(main)
		var what := "%s, turned %d degrees" % animal
		_check(rig.get_bone_count() == (38 if is_horse else 37), "%s: it has every bone" % what)
		_check_animal_joints(rig, what, is_horse)
		_check_rests(rig, what)
	await _check_animal_weights(main)
	main.get_node("%TestPose").button_pressed = true
	var poses: PackedStringArray = main.animator.get_poses()
	_check("Horse Graze" in poses and "Dog Bite" in poses and "T-Pose" not in poses, "an animal gets the poses of animals")
	var head_bone := rig.find_bone("Head")
	var standing := rig.get_bone_global_pose(head_bone).origin.y
	main.show_example_pose("Horse Graze")
	_check(rig.get_bone_global_pose(head_bone).origin.y < standing - 0.1, "an animal puts its head down to graze")
	main.play_animation("Dog Walk")
	_check(main.animator.is_playing(), "an animal can walk")
	main.get_node("%TestPose").button_pressed = false
	await _check_animal_from_file(main)
	_check_export(rig)

	options.get_node("%Reversed").button_pressed = true
	var head := rig.joint_positions[rig.find_bone("Head")]
	await _add_skeleton(main)
	_check(rig.joint_positions[rig.find_bone("Head")].y < head.y - 0.1, "the head can be put at the other end")
	options.choose(SkeletonOptions.Template.HUMANOID)
	await _add_skeleton(main)
	_check(rig.find_bone("LeftUpperArm") >= 0, "a humanoid can replace it")


# An animal with the bones of Rigstep is recognized.
func _check_animal_from_file(main: Main) -> void:
	var rig := main.rig
	var options: SkeletonOptions = main.get_node("%SkeletonOptions")
	var path := OS.get_temp_dir().path_join("rigstep_test_animal_%d.glb" % OS.get_process_id())
	var bones := rig.get_bones()
	RigExporter.save(rig, path)
	options.choose(SkeletonOptions.Template.FILE)
	_check(options.get_ok_button().disabled, "a skeleton from a file needs a file")
	_check(options.load_file(path) == "" and options.get_file().is_animal(), "the skeleton of an animal is recognized")
	DirAccess.remove_absolute(path)
	await _add_skeleton(main)
	# A file can list the bones in another order.
	var is_same := rig.get_bone_count() == bones.names.size()
	for bone in bones.names.size():
		var here := rig.find_bone(bones.names[bone])
		is_same = is_same and here >= 0 and rig.joint_positions[here].distance_to(bones.positions[bone]) < 0.01
	_check(is_same, "the skeleton of an animal from a file fits like the template")
	options.choose(SkeletonOptions.Template.QUADRUPED)
	await _add_skeleton(main)
	await _check_animal_weights(main)


# The example has other bone names than Rigstep.
func _check_skeleton_from_file(main: Main) -> void:
	var rig := main.rig
	var options: SkeletonOptions = main.get_node("%SkeletonOptions")
	options.choose(SkeletonOptions.Template.HUMANOID)
	await _add_skeleton(main)
	var hand := rig.joint_positions[rig.find_bone("LeftHand")]
	var knee := rig.joint_positions[rig.find_bone("RightLowerLeg")]
	options.choose(SkeletonOptions.Template.FILE)
	_check(options.load_file("res://README.md") != "" and options.get_ok_button().disabled, "a file without a skeleton is refused")
	_check(options.load_file("res://example/character.glb") == "" and not options.get_ok_button().disabled, "a skeleton is read from a file")
	_check(options.get_file().is_person(), "the skeleton of a person is recognized")
	await _add_skeleton(main)
	_check(rig.get_bone_count() == 65 and rig.find_bone("upperarm_l") >= 0, "the bones keep the names of the file")
	_check(rig.joint_positions[rig.find_bone("hand_l")].distance_to(hand) < 0.001 and rig.joint_positions[rig.find_bone("calf_r")].distance_to(knee) < 0.001, "the skeleton of a file fits like the template")
	_check(not rig.is_skinned() and not rig.keeps_weights, "the weights of the file are not used")
	main._compute_weights()
	await main.skinner.finished
	_check_weights(rig)
	options.choose(SkeletonOptions.Template.HUMANOID)
	await _check_animations_from_file(main)


func _check_animations_from_file(main: Main) -> void:
	var bar: TestBar = main.get_node("%TestBar")
	var path := OS.get_temp_dir().path_join("rigstep_test_animation_%d.glb" % OS.get_process_id())
	# A file with only bones, like many animations.
	var person: Node = load("res://animations/person.tscn").instantiate()
	var state := GLTFState.new()
	var document := GLTFDocument.new()
	document.append_from_scene(person, state)
	document.write_to_filesystem(state, path)
	person.free()
	_check(await main.load_animations("res://tests/character.glb") != "", "a file without animations is refused")
	_check(main.animator.get_file_animations().is_empty(), "and leaves nothing behind")
	_check(await main.load_animations(path) == "", "animations are read from a file")
	DirAccess.remove_absolute(path)
	_check("Walk (file)" in main.animator.get_file_animations() and "Walk" in main.animator.get_animations(), "the animations of a file have their own names")
	_check(main.animator.is_playing() and bar.visible, "the first animation of a file plays")
	main.show_animation_moment("Walk", 0.3)
	var pose := main.rig.get_pose()
	main.show_animation_moment("Walk (file)", 0.3)
	var hand := main.rig.find_bone("hand_l")
	_check(main.rig.get_pose()[hand].origin.distance_to(pose[hand].origin) < 0.02, "an animation of a file bends the model like the example")
	main.get_node("%TestPose").button_pressed = false


# Accepts the dialog and waits until the skeleton is there.
func _add_skeleton(main: Node) -> void:
	main.get_node("%SkeletonOptions").confirmed.emit()
	while main.get_node("Rig").get_bone_count() == 0:
		await process_frame


func _check_humanoids(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	var options: SkeletonOptions = main.get_node("%SkeletonOptions")
	options.choose(SkeletonOptions.Template.HUMANOID)
	# The example has its own joints to compare with.
	main.show_example()
	var truth := {}
	for bone in rig.get_bone_count():
		truth[rig.get_bone_name(bone)] = rig.joint_positions[bone]
	var names := {
		pelvis = "Hips", spine_02 = "Chest", neck_01 = "Neck", Head = "Head",
		upperarm = "UpperArm", lowerarm = "LowerArm", hand = "Hand",
		index_01 = "IndexProximal", index_03 = "IndexDistal", pinky_02 = "LittleIntermediate", thumb_02 = "ThumbProximal",
		thigh = "UpperLeg", calf = "LowerLeg", foot = "Foot", ball = "Toes",
	}
	await _add_skeleton(main)
	for ue_name: String in names:
		var pairs := [[ue_name, names[ue_name]]]
		if not truth.has(ue_name):
			pairs = [[ue_name + "_l", "Left" + names[ue_name]], [ue_name + "_r", "Right" + names[ue_name]]]
		for pair: Array in pairs:
			var error := rig.joint_positions[rig.find_bone(pair[1])].distance_to(truth[pair[0]])
			_check(error < 0.06, "the example: %s is in place (off by %.3f)" % [pair[1], error])
	_check_rests(rig, "the example")
	var head_joint := rig.joint_positions[rig.find_bone("Head")]
	var jaw_joint := rig.joint_positions[rig.find_bone("Jaw")]
	var eye_joint := rig.joint_positions[rig.find_bone("LeftEye")]
	_check(jaw_joint.y > head_joint.y and jaw_joint.y < eye_joint.y and jaw_joint.z - head_joint.z < (eye_joint.z - head_joint.z) * 0.25, "the jaw turns near the ears, not in the cheek")

	for pose: Array in [["T-pose", 0.0, 0.0], ["A-pose", 50.0, 90.0], ["hanging arms", 80.0, 180.0]]:
		_import_person(main, pose[1], pose[2])
		await _add_skeleton(main)
		var what: String = pose[0]
		_check(rig.get_bone_count() == 56, "%s: it has every bone" % what)
		var along := Vector3.RIGHT.rotated(Vector3.BACK, -deg_to_rad(pose[1]))
		var shoulder := rig.joint_positions[rig.find_bone("LeftUpperArm")]
		var hand := rig.joint_positions[rig.find_bone("LeftHand")]
		_check(shoulder.direction_to(hand).angle_to(along) < 0.25, "%s: the arm follows the model" % what)
		_check(shoulder.distance_to(Vector3(0.2, 1.42, 0)) < 0.1, "%s: the shoulder is in place" % what)
		var foot := rig.joint_positions[rig.find_bone("LeftFoot")]
		_check(foot.distance_to(Vector3(0.12, 0.08, 0)) < 0.06, "%s: the ankle is in place" % what)
		_check(rig.joint_positions[rig.find_bone("LeftToes")].z > foot.z + 0.05, "%s: the toes point forward" % what)
		_check_rests(rig, what)

	await _check_bare_shell(main)

	# Not a person at all.
	_import_animal(main, false, 0.0)
	await _add_skeleton(main)
	_check(rig.get_bone_count() == 56 and "could not find" in main.get_node("%Status").text, "a model without arms still gets a skeleton")


# Some files only have points and triangles, and nothing but a thin wall.
func _check_bare_shell(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	var model: Model = main.get_node("Model")
	_import_person(main, 50.0, 0.0)
	await _add_skeleton(main)
	var solid := rig.joint_positions.duplicate()
	_check(model.get_points().points.size() > 0 and _find_hollow_cells(model) == 0, "the space next to the arms and legs is not a hollow")
	var inner_wall := [Vector3(0, 1.15, 0), Vector3(0.32, 0.58, 0.18), 0.0, true]
	_import_person(main, 50.0, 0.0, [inner_wall], true)
	await _add_skeleton(main)
	_check(_find_hollow_cells(model) > 100, "the empty space inside the body is found")
	# Not the fingers, because the hands are only the ends of boxes.
	var error := 0.0
	var joints: Array[String] = ["Hips", "Chest", "Neck", "Head", "LeftUpperArm", "LeftLowerArm", "LeftHand", "LeftUpperLeg", "LeftLowerLeg", "LeftFoot"]
	for bone_name in joints:
		var bone := rig.find_bone(bone_name)
		error += rig.joint_positions[bone].distance_to(solid[bone]) / joints.size()
	_check(error < 0.025, "a hollow model gets the same joints as a solid one (off by %.3f)" % error)

	var torso := model.get_meshes()[0]
	var arrays := torso.mesh.surface_get_arrays(0)
	var has_normals: bool = arrays[Mesh.ARRAY_NORMAL] != null
	_check(has_normals, "missing normals are computed")
	if has_normals:
		var center := torso.mesh.get_aabb().get_center()
		var points_out := true
		for i in arrays[Mesh.ARRAY_VERTEX].size():
			if arrays[Mesh.ARRAY_NORMAL][i].dot(arrays[Mesh.ARRAY_VERTEX][i] - center) <= 0.0:
				points_out = false
		_check(points_out, "the normals point out of the model")
	_check(torso.get_surface_override_material(0) == Model.CLAY, "a model without colours looks like clay")
	main._compute_weights()
	await main.skinner.finished
	_check_weights(rig)
	main.weight_view.show_bone(rig, main.skinner.weights, -1)
	_check(rig.meshes.get_child(0).get_surface_override_material(0) == Model.CLAY, "it also does with weights")
	var state := GLTFState.new()
	var scene := RigExporter.create_scene(rig, "test")
	GLTFDocument.new().append_from_scene(scene, state)
	scene.free()
	_check(state.materials.all(func(material: Material) -> bool: return material.albedo_color != Model.CLAY.albedo_color), "the clay is not exported")


func _find_hollow_cells(model: Model) -> int:
	var points := model.get_points()
	points.connect_points()
	var graph := TravelGraph.new()
	graph.build(points.points, points.triangles, points.neighbours)
	return graph._hollow.count(1)


func _check_chains(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	# Two braids behind the back, and a tail that is only on the left.
	var extra: Array = [[Vector3(0.1, 0.85, -0.3), Vector3(0.05, 0.05, 0.5), 0.0]]
	for side: float in [-1.0, 1.0]:
		extra.append([Vector3(side * 0.06, 1.68, -0.14), Vector3(0.04, 0.05, 0.24), 0.0])
		extra.append([Vector3(side * 0.06, 1.4, -0.24), Vector3(0.04, 0.6, 0.04), 0.0])
	_import_person(main, 0.0, 0.0, extra)
	await _add_skeleton(main)
	await physics_frame
	await physics_frame
	main._compute_weights()
	await main.skinner.finished
	var before := rig.get_bones()
	var rests: Array[Transform3D] = []
	for bone in rig.get_bone_count():
		rests.append(rig.get_bone_global_rest(bone))
	var body := main.skinner.weights as PaintedWeights
	var nose := body.mesh.points.find(_find_furthest(body.mesh.points, Vector3(0, 0.6, 1)))
	var old_weight := body.get_weight(nose, rig.find_bone("Head"))

	main._select(rig.get_joint(rig.find_bone("Head")))
	main.bone_panel.get_node("%AddChain").button_pressed = true
	main.camera.position = Vector3(0, 1.2, -3)
	main.camera.rotation = Vector3(0, PI, 0)
	_draw_chain(main, [Vector3(0.06, 1.66, -0.24), Vector3(0.06, 1.12, -0.24)])
	_check(rig.get_bone_count() == before.names.size() + 6, "a chain comes on both sides")
	if rig.find_bone("RightHair_1") < 0:
		return
	_check(rig.get_bone_parent(rig.find_bone("RightHair_1")) == rig.find_bone("Head"), "it hangs on the selected bone")
	_check(rig.get_twin(rig.find_bone("LeftHair_2")) == rig.find_bone("RightHair_2"), "its sides are twins")
	var joint := rig.joint_positions[rig.find_bone("LeftHair_2")]
	_check(joint.distance_to(Vector3(0.06, 1.48, -0.24)) < 0.03, "its joints lie in the middle of the braid")
	var stays := true
	for bone in rests.size():
		stays = stays and rig.get_bone_global_rest(bone).is_equal_approx(rests[bone])
	_check(stays, "the other bones stay as they were")
	await main.skinner.finished
	_check_weights(rig)
	var tip := body.mesh.points.find(_find_furthest(body.mesh.points, Vector3(0.3, -1, -4)))
	_check(body.mesh.points[tip].z < -0.4, "the furthest point back is the tail")
	var braid := _find_nearest(body.mesh.points, Vector3(0.08, 1.1, -0.26))
	_check(body.get_weight(braid, rig.find_bone("LeftHair_3")) > 0.8, "the end of the braid follows its last bone")
	_check(absf(body.get_weight(nose, rig.find_bone("Head")) - old_weight) < 0.01, "the face still follows the head")

	# A second one gets another name, and the tail has no twin.
	_draw_chain(main, [Vector3(0.06, 1.66, -0.24), Vector3(0.06, 1.12, -0.24)])
	_check(rig.find_bone("LeftHair2_1") >= 0, "a second chain gets a name of its own")
	main._undo.undo()
	_check(rig.find_bone("LeftHair2_1") < 0 and rig.find_bone("LeftHair_1") >= 0, "adding a chain can be undone")
	main._select(rig.get_joint(rig.find_bone("Hips")))
	main.bone_panel.get_node("%ChainName").text = "Tail"
	main.camera.position = Vector3(3, 0.9, -0.3)
	main.camera.rotation = Vector3(0, PI / 2.0, 0)
	_draw_chain(main, [Vector3(0.1, 0.85, -0.15), Vector3(0.1, 0.85, -0.53)])
	_check(rig.find_bone("Tail_1") >= 0 and rig.find_bone("LeftTail_1") < 0, "a tail on one side has no twin")
	await main.skinner.finished

	# Paint has to stay with its bone when others are removed.
	var tail := rig.find_bone("Tail_3")
	body.set_weight(tip, tail, 0.5)
	main._select(rig.get_joint(rig.find_bone("LeftHair_2")))
	main._on_remove_bone_pressed()
	_check(rig.find_bone("RightHair_2") < 0 and rig.find_bone("LeftHair_3") < 0 and rig.find_bone("LeftHair_1") >= 0, "a bone is removed with those below it, on both sides")
	await main.skinner.finished
	_check(rig.find_bone("Tail_3") != tail and is_equal_approx(body.get_weight(tip, rig.find_bone("Tail_3")), 0.5), "the paint stays with its bone")
	_check_weights(rig)
	main._undo.undo()
	await main.skinner.finished
	_check(rig.find_bone("Tail_3") == tail and is_equal_approx(body.get_weight(tip, tail), 0.5), "removing can be undone")
	_check_export(rig)

	_rename(main, "LeftHair_1", "LeftBraid")
	_check(rig.find_bone("RightBraid") >= 0 and rig.find_bone("LeftHair_1") < 0, "a bone and its twin are renamed")
	_rename(main, "LeftHair_2", "Head")
	_check(rig.find_bone("LeftHair_2") >= 0, "two bones cannot have the same name")
	main._undo.undo()
	_check(rig.find_bone("LeftHair_1") >= 0, "renaming can be undone")
	_check_export(rig)


# The weights of a file stay as they are when a chain is added.
func _check_chains_on_file(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	main.show_example()
	await physics_frame
	await physics_frame
	var before := rig.get_bones()
	var rest := rig.get_bone_global_rest(rig.find_bone("pelvis"))
	var weights := _get_weights(rig)
	main._select(rig.get_joint(rig.find_bone("pelvis")))
	main.bone_panel.get_node("%AddChain").button_pressed = true
	main.camera.position = Vector3(0, 0.9, 3)
	main.camera.rotation = Vector3.ZERO
	_draw_chain(main, [Vector3(0, 1.0, 0), Vector3(0, 1.3, 0)])
	_check(rig.get_bone_count() == before.names.size() + 3, "a chain can be added to the skeleton of a file")
	_check(rig.keeps_weights and _get_weights(rig) == weights, "the weights of the file stay")
	_check(rig.get_bone_global_rest(rig.find_bone("pelvis")).is_equal_approx(rest), "the bones of the file keep their direction")
	_check_export(rig)
	main._undo.undo()
	_check(rig.get_bones().names == before.names and rig.is_skinned(), "that can be undone")


# Draws with the mouse from one place on the model to another.
func _draw_chain(main: Node, places: Array) -> void:
	var points := PackedVector2Array()
	# Without a window, the screen is too small to draw on.
	root.size = Vector2i(1280, 800)
	for place: Vector3 in places:
		points.append(main.camera.unproject_position(place))
	main.chain_drawer._finish(points)


func _rename(main: Node, from: String, to: String) -> void:
	var names: PackedStringArray = main.rig.get_bones().names
	main.rename_bone(names.find(from), to, main.is_mirrored())


func _find_furthest(points: PackedVector3Array, direction: Vector3) -> Vector3:
	var best := points[0]
	for point in points:
		if point.dot(direction) > best.dot(direction):
			best = point
	return best


func _find_nearest(points: PackedVector3Array, place: Vector3) -> int:
	var best := 0
	for i in points.size():
		if points[i].distance_to(place) < points[best].distance_to(place):
			best = i
	return best


# A person made of boxes that faces +Z before it is turned.
func _import_person(main: Node, arm_angle: float, degrees: float, extra := [], is_bare := false) -> void:
	var parts: Array = [
		[Vector3(0, 1.15, 0), Vector3(0.34, 0.6, 0.2), 0.0],
		[Vector3(0, 1.5, 0), Vector3(0.1, 0.2, 0.1), 0.0],
		[Vector3(0, 1.67, 0.02), Vector3(0.16, 0.24, 0.2), 0.0],
	]
	for side: float in [-1.0, 1.0]:
		parts.append([Vector3(side * 0.12, 0.47, 0), Vector3(0.13, 0.86, 0.14), 0.0])
		parts.append([Vector3(side * 0.12, 0.04, 0.06), Vector3(0.1, 0.08, 0.26), 0.0])
		var turn := Basis(Vector3.BACK, -side * deg_to_rad(arm_angle))
		parts.append([Vector3(side * 0.2, 1.4, 0) + turn * Vector3(side * 0.3, 0, 0), Vector3(0.7, 0.08, 0.08), turn])
	_import_boxes(main, parts + extra, degrees, is_bare)


# An animal made of boxes that faces +Z before it is turned. Its back is at 1.
func _import_animal(main: Node, is_horse: bool, degrees: float) -> void:
	var parts: Array = [
		[Vector3(0, 0.8, 0), Vector3(0.36, 0.4, 1.3), 0.0],
		[Vector3(0, 0.75, -0.85), Vector3(0.08, 0.08, 0.5), -0.6],
	]
	if is_horse:
		parts[1] = [Vector3(0, 0.6, -0.72), Vector3(0.08, 0.7, 0.08), 0.0]
		parts.append([Vector3(0, 1.25, 0.72), Vector3(0.16, 0.8, 0.25), 0.4])
		parts.append([Vector3(0, 1.45, 1.05), Vector3(0.16, 0.2, 0.55), 0.6])
	else:
		parts.append([Vector3(0, 1.0, 0.75), Vector3(0.18, 0.2, 0.5), -0.4])
		parts.append([Vector3(0, 1.1, 1.1), Vector3(0.18, 0.2, 0.45), 0.0])
	for x: float in [-0.12, 0.12]:
		for z: float in [-0.5, 0.5]:
			parts.append([Vector3(x, 0.32, z), Vector3(0.1, 0.64, 0.12), 0.0])
	_import_boxes(main, parts, degrees)


# Every box has a middle, a size, and an angle around X or a rotation. With a
# fourth value it is inside out. Bare boxes only have points and triangles.
func _import_boxes(main: Node, parts: Array, degrees: float, is_bare := false) -> void:
	var scene := Node3D.new()
	for part: Array in parts:
		var box := BoxMesh.new()
		box.size = part[1]
		box.subdivide_width = 3
		box.subdivide_height = 7
		box.subdivide_depth = 7
		var mesh_instance := MeshInstance3D.new()
		var mesh := ArrayMesh.new()
		var arrays := box.get_mesh_arrays()
		if is_bare:
			var bare := []
			bare.resize(Mesh.ARRAY_MAX)
			bare[Mesh.ARRAY_VERTEX] = arrays[Mesh.ARRAY_VERTEX]
			bare[Mesh.ARRAY_INDEX] = arrays[Mesh.ARRAY_INDEX]
			arrays = bare
		if part.size() > 3:
			arrays[Mesh.ARRAY_INDEX].reverse()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh_instance.mesh = mesh
		var place := Transform3D(part[2] if part[2] is Basis else Basis(Vector3.RIGHT, part[2]), part[0])
		mesh_instance.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(degrees))) * place
		scene.add_child(mesh_instance)
		mesh_instance.owner = scene
	var path := OS.get_temp_dir().path_join("rigstep_test_boxes_%d.glb" % OS.get_process_id())
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	document.append_from_scene(scene, state)
	document.write_to_filesystem(state, path)
	scene.free()
	main.import_model(path)
	DirAccess.remove_absolute(path)


func _check_animal_joints(rig: Rig, what: String, is_horse: bool) -> void:
	var at := func(bone: String) -> Vector3:
		_check(rig.find_bone(bone) >= 0, "%s: %s exists" % [what, bone]) if rig.find_bone(bone) < 0 else null
		return rig.joint_positions[rig.find_bone(bone)]
	var nose: Vector3 = at.call("Nose")
	_check(nose.z > 1.1 and nose.y > 1.0, "%s: the nose is at the front" % what)
	_check(at.call("Head").z < nose.z - 0.1 and at.call("Head").y > 0.9, "%s: the head joint is behind it" % what)
	_check(at.call("Tail4").z < at.call("Hips").z - 0.1 and at.call("Tail4").y < at.call("Hips").y, "%s: the tail hangs behind the hips" % what)
	_check(at.call("Hips").y > 0.7 and at.call("Hips").y < 1.0 and at.call("Hips").z < 0.0, "%s: the hips are in the body" % what)
	var are_in_legs := true
	for leg: Array in [["FrontLeft", 0.12, 0.5], ["FrontRight", -0.12, 0.5], ["BackLeft", 0.12, -0.5], ["BackRight", -0.12, -0.5]]:
		for bone: String in ["Foot", "Toes"]:
			var joint: Vector3 = at.call(leg[0] + bone)
			are_in_legs = are_in_legs and absf(joint.x - leg[1]) < 0.05 and absf(joint.z - leg[2]) < 0.06 and joint.y > 0.0
	_check(are_in_legs, "%s: the lower joints are inside the legs" % what)


# Y runs along every bone, and one turn around X bends both sides alike.
func _check_rests(rig: Rig, what: String) -> void:
	var is_right := true
	var nose := rig.find_bone("Nose")
	for bone in rig.get_bone_count():
		var rest := rig.get_bone_global_rest(bone)
		is_right = is_right and rest.origin.is_equal_approx(rig.joint_positions[bone])
		var children := rig.get_bone_children(bone)
		if bone > 0 and children.size() == 1:
			is_right = is_right and rest.basis.y.dot((rig.joint_positions[children[0]] - rest.origin).normalized()) > 0.999
			# The side of an animal's bones points left.
			is_right = is_right and (rest.basis.x.x > 0.5 or nose < 0)
	if nose >= 0:
		var head := rig.find_bone("Head")
		is_right = is_right and rig.get_bone_global_rest(head).basis.y.dot((rig.joint_positions[nose] - rig.joint_positions[head]).normalized()) > 0.999
	_check(is_right, "%s: every bone points along itself" % what)


func _check_animal_weights(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	main._compute_weights()
	await main.skinner.finished
	_check_weights(rig)
	var sums := _get_sums(rig)
	var is_complete := true
	for bone: String in ["Hips", "Chest", "Neck", "Head", "Tail", "FrontLeftLowerLeg", "BackRightFoot", "BackLeftToes"]:
		is_complete = is_complete and sums[rig.find_bone(bone)] > 1.0
	_check(is_complete, "every part of the animal follows its bone")
	_check(is_zero_approx(sums[rig.find_bone("Nose")]), "the nose moves nothing by itself")


func _check_example(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	main.show_example()
	_check(rig.is_skinned() and rig.keeps_weights, "the example has a skeleton and weights")
	var surfaces := 0
	for mesh_instance: MeshInstance3D in rig.meshes.get_children():
		surfaces += mesh_instance.mesh.get_surface_count()
	_check(surfaces == 3, "the example keeps its eyes and eyebrows")
	_check_export(rig)
	_check(main._selected != null and rig.meshes.get_child(0).get_surface_override_material(0) != null, "the example shows the weights of a bone")
	_check(rig.get_twin(rig.find_bone("upperarm_l")) == rig.find_bone("upperarm_r"), "the example has two matching sides")
	await _check_examples(main, "upperarm_l", "hand_l", "the example")


# Example poses and animations have to fit any skeleton of a person.
func _check_examples(main: Main, arm: String, hand: String, what: String) -> void:
	var rig := main.rig
	var bar: TestBar = main.get_node("%TestBar")
	var find := func(bone: String) -> Vector3: return rig.get_bone_global_pose(rig.find_bone(bone)).origin
	var height := main.model.get_bounds().size.y
	var hips := "pelvis" if rig.find_bone("pelvis") >= 0 else "Hips"
	var foot := "foot_l" if rig.find_bone("foot_l") >= 0 else "LeftFoot"
	var hips_at_rest: Vector3 = find.call(hips)
	var foot_at_rest: Vector3 = find.call(foot)
	_check(not bar.visible, "%s: the examples wait for a test pose" % what)
	main.show_example_pose("T-Pose")
	_check(main.is_test_posing() and bar.visible and bar.get_node("%Pose").visible, "%s: an example pose is a test pose" % what)
	var along: Vector3 = (find.call(hand) - find.call(arm)).normalized()
	_check(along.x > 0.98, "%s: the arm points to the side in a T-pose (%.3f)" % [what, along.x])
	var t_pose := rig.get_pose()
	main.show_example_pose("Arms Up")
	_check(find.call(hand).y > find.call("Head").y, "%s: the hands go over the head" % what)
	main.show_example_pose("Crouch")
	_check(find.call(hips).y < hips_at_rest.y - height * 0.15, "%s: the hips go down in a crouch" % what)
	_check(absf(find.call(foot).y - foot_at_rest.y) < height * 0.06, "%s: the foot stays on the ground" % what)
	main.undo()
	main.undo()
	_check(_is_same_pose(rig.get_pose(), t_pose), "%s: every example pose can be undone" % what)

	main.play_animation("Walk")
	await process_frame
	await process_frame
	var step := rig.get_pose()
	var start := main.animator.get_time()
	while absf(main.animator.get_time() - start) < 0.1:
		await process_frame
	_check(main.animator.is_playing() and rig.get_pose() != step and bar.get_node("%Player").visible, "%s: an animation plays" % what)
	main.get_node("%Paint").button_pressed = true
	var paused := rig.get_pose()
	await process_frame
	await process_frame
	_check(not main.animator.is_playing() and rig.get_pose() == paused, "%s: painting pauses the animation" % what)
	main.get_node("%Paint").button_pressed = false
	main.undo()
	_check(_is_same_pose(rig.get_pose(), t_pose), "%s: a whole animation is one step to undo" % what)
	main.play_animation("Walk")
	main.get_node("%TestPose").button_pressed = false
	await process_frame
	await process_frame
	_check(not main.animator.is_playing() and not rig.is_posed() and not bar.visible, "%s: the animation ends with the test pose" % what)


func _is_same_pose(a: Array[Transform3D], b: Array[Transform3D]) -> bool:
	for bone in a.size():
		if not a[bone].is_equal_approx(b[bone]):
			return false
	return true


# A body with an arm that hangs next to it, one unit wide each, with a gap that
# is much smaller than the distance from the bones to the surface.
func _check_travel_weights() -> void:
	const BODY := 0
	const ARM := 1
	const HAND := 2
	var solver := AutoWeights.new()
	solver.add_bone(BODY, Vector3(0, 0, 0), Vector3(0, 10, 0), -1)
	solver.add_bone(ARM, Vector3(2.7, 9, 0), Vector3(2.7, 3, 0), BODY)
	# This bone is outside the model, right in front of the body.
	solver.add_bone(HAND, Vector3(1.75, 2, 1.5), Vector3(1.75, 0, 1.5), ARM)
	_add_box(solver, Vector3(0, 5, 0), Vector3(3, 10, 2))
	_add_box(solver, Vector3(2.7, 5, 0), Vector3(2, 10, 1))
	_add_box(solver, Vector3(1.6, 9.5, 0), Vector3(1, 0.6, 0.8))
	# A plate on the side of the body, that does not touch it.
	_add_box(solver, Vector3(1.57, 5, 0), Vector3(0.06, 1, 1))
	solver.solve()
	# Higher up, the arm is attached to the body.
	_check(_get_extreme_weight(solver, 0, BODY, 6.5) > 0.95, "an arm does not pull at the body next to it")
	_check(_get_extreme_weight(solver, 0, BODY, 8.0) > 0.85, "an arm hardly pulls at the body below its joint")
	var arm_weight := _get_extreme_weight(solver, 1, ARM, 10.0)
	solver.reaches[ARM] = 0.5
	solver.weigh()
	_check(_get_extreme_weight(solver, 1, ARM, 10.0) < arm_weight, "a bone with less reach gets less weight")
	solver.reaches[ARM] = 1.0
	solver.weigh()
	_check(is_equal_approx(_get_extreme_weight(solver, 1, ARM, 10.0), arm_weight), "the normal reach gives the old weights back")
	_check(_get_extreme_weight(solver, 1, BODY, 7.0, true) < 0.05, "the body does not pull at the arm")
	_check(_get_extreme_weight(solver, 3, BODY, 8.0) > 0.95, "a loose plate follows what it lies on")

	# Without any connection, only the bone inside each part counts.
	solver = AutoWeights.new()
	solver.add_bone(BODY, Vector3(0, 0, 0), Vector3(0, 10, 0), -1)
	solver.add_bone(ARM, Vector3(2.7, 9, 0), Vector3(2.7, 3, 0), BODY)
	_add_box(solver, Vector3(0, 5, 0), Vector3(3, 10, 2))
	_add_box(solver, Vector3(2.7, 5, 0), Vector3(2, 10, 1))
	_add_box(solver, Vector3(50, 5, 0), Vector3(1, 1, 1))
	solver.solve()
	_check(_get_extreme_weight(solver, 0, BODY, 10.0) > 0.99, "separate parts keep their own bones")
	_check(_get_extreme_weight(solver, 2, ARM, 10.0) > 0.5, "a part that no bone can reach still gets weights")


# Two bars next to each other, with a small gap between them.
func _check_paint_surface(rig: Rig) -> void:
	var solver := AutoWeights.new()
	_add_box(solver, Vector3(0, 5, 0), Vector3(1, 10, 1))
	_add_box(solver, Vector3(1.2, 5, 0), Vector3(1, 10, 1))
	var surface := PaintSurface.new(PaintedWeights.new(solver.mesh, rig), rig)
	var left := surface.pick(Vector3(0.4, 5, 5), Vector3.FORWARD)
	var right := surface.pick(Vector3(0.8, 5, 5), Vector3.FORWARD)
	var above := surface.pick(Vector3(0.4, 6, 5), Vector3.FORWARD)
	_check(left != null and left.position.is_equal_approx(Vector3(0.4, 5, 0.5)), "the mouse finds the front of the model")
	_check(surface.pick(Vector3(5, 5, 5), Vector3.FORWARD) == null, "the mouse can miss the model")
	_check_small_triangles(rig)
	_check(surface.is_connected_to(left, above), "a stroke continues along the surface")
	_check(not surface.is_connected_to(left, right), "a stroke does not jump to a part next to it")
	var is_kept := true
	for point: int in surface.spread(left, 1.0):
		is_kept = is_kept and solver.mesh.points[point].x <= 0.5
	_check(is_kept, "a brush stays on the connected part")
	var hops := surface.get_hops(left.points[0], 2)
	_check(hops[left.points[0]] == 0 and hops.values().max() == 2, "the hover area ends after its number of connections")


# Godot's own rays go straight through triangles this small.
func _check_small_triangles(rig: Rig) -> void:
	var solver := AutoWeights.new()
	_add_box(solver, Vector3.ZERO, Vector3(0.01, 0.02, 0.01))
	var surface := PaintSurface.new(PaintedWeights.new(solver.mesh, rig), rig)
	var spot := surface.pick(Vector3(0.0013, 0.0017, 1), Vector3.FORWARD)
	_check(spot != null and spot.position.distance_to(Vector3(0.0013, 0.0017, 0.005)) < 0.0001, "a small model can be painted")


func _check_painting(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	var painter: Painter = main.get_node("Painter")
	var weights: PaintedWeights = main.skinner.weights
	var elbow := rig.find_bone("LeftLowerArm")
	var upper := rig.find_bone("LeftUpperArm")
	main._focus()
	main._select(rig.get_joint(elbow))
	main.get_node("%Paint").button_pressed = true
	_check(rig.get_joint(elbow).visible and not rig.get_joint(rig.find_bone("Head")).visible, "only the bone to paint shows")

	var spot := (rig.joint_positions[upper] + rig.joint_positions[elbow]) / 2.0
	var original := _get_sums(rig)
	_stroke(main, [spot, spot.lerp(rig.joint_positions[elbow], 0.3)])
	var painted := _get_sums(rig)
	_check(painted[elbow] > original[elbow] + 1.0, "a stroke gives the bone more weight")
	_check(painted[upper] < original[upper] - 1.0, "the other bones make room")
	var other_side := rig.get_twin(elbow)
	_check(painted[other_side] > original[other_side] + 1.0, "a stroke is mirrored")
	_check_weights(rig)
	main._get_history().undo()
	_check(_is_same(_get_sums(rig), original) and not weights.is_painted(), "a stroke can be undone")
	main._get_history().redo()
	_check(_is_same(_get_sums(rig), painted), "a stroke can be redone")

	# The automatic weights below the paint change, but the paint does not.
	var fixed := {}
	for id: int in weights.get_painted():
		fixed[id] = weights.get_painted()[id].duplicate()
	main._set_joints(_moved(rig, elbow, Vector3(0.03, 0, 0)))
	await main.skinner.finished
	var is_kept := true
	for id: int in fixed:
		for bone: int in fixed[id]:
			is_kept = is_kept and absf(weights.get_weight(id, bone) - fixed[id][bone]) < 0.001
	_check(is_kept and not fixed.is_empty(), "painted weights stay when a joint moves")
	_check(not _is_same(_get_sums(rig), painted), "the weights around the paint follow the joint")
	_check_weights(rig)
	main._set_joints(_moved(rig, elbow, Vector3(-0.03, 0, 0)))
	await main.skinner.finished

	_use_tool(main, PaintPanel.Tool.SUBTRACT)
	var before := _get_sums(rig)
	_stroke(main, [rig.joint_positions[elbow].lerp(rig.joint_positions[rig.find_bone("LeftHand")], 0.5)])
	_check(_get_sums(rig)[elbow] < before[elbow] - 0.5, "weight can be taken away, also from the only bone")
	_check_weights(rig)
	_use_tool(main, PaintPanel.Tool.SMOOTH)
	var rough := _get_sums(rig)
	_stroke(main, [rig.joint_positions[elbow].lerp(rig.joint_positions[rig.find_bone("LeftHand")], 0.5)])
	_check(not _is_same(_get_sums(rig), rough), "weights can be smoothed")
	_check_weights(rig)

	# Automatic weights leave the eyes alone, but painting can move them.
	var eye := rig.find_bone("LeftEye")
	main._select(rig.get_joint(eye))
	_use_tool(main, PaintPanel.Tool.ADD)
	_stroke(main, [rig.joint_positions[rig.find_bone("Head")] + Vector3.UP * 0.05])
	_check(_get_sums(rig)[eye] > 0.1, "a bone without automatic weights can be painted")
	_check_export(rig)


func _check_lasso(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	var painter: Painter = main.get_node("Painter")
	var weights: PaintedWeights = main.skinner.weights
	var leg := rig.find_bone("LeftLowerLeg")
	main._select(rig.get_joint(leg))
	_use_tool(main, PaintPanel.Tool.LASSO)
	for through: bool in [false, true]:
		main.get_node("%PaintPanel").get_node("%SelectThrough").button_pressed = through
		_draw_lasso(main, rig.joint_positions[leg], Vector3(0.08, 0.08, 0))
		var has_back := false
		for point: int in painter._selected:
			has_back = has_back or weights.mesh.points[point].z < rig.joint_positions[leg].z - 0.03
		_check(not painter._selected.is_empty() and has_back == through, "a lasso %s the back" % ("also selects" if through else "leaves out"))
	_check(not painter._selected_twins.is_empty(), "a lasso is mirrored")
	var before := _get_sums(rig)
	painter._on_weight_drag_started()
	var is_set := true
	for weight: float in [1.0, 0.0, 0.7]:
		painter._set_selected_weight(weight)
	for point: int in painter._selected:
		is_set = is_set and absf(weights.get_weight(point, leg) - 0.7) < 0.001
	for point: int in painter._selected_twins:
		is_set = is_set and absf(weights.get_weight(point, rig.get_twin(leg)) - 0.7) < 0.001
	painter._on_weight_drag_ended()
	_check(is_set, "the slider sets the weight of the selection on both sides")
	_check_weights(rig)
	main._get_history().undo()
	_check(_is_same(_get_sums(rig), before), "the slider makes one step to undo")

	_draw_lasso(main, rig.joint_positions[leg] * Vector3(0, 1, 1), Vector3(0.3, 0.08, 0))
	painter._on_weight_drag_started()
	painter._set_selected_weight(1.0)
	painter._on_weight_drag_ended()
	var is_split := true
	for point: int in painter._selected:
		var on_left := weights.mesh.points[point].x > 0.0
		is_split = is_split and weights.get_weight(point, leg if on_left else rig.get_twin(leg)) > 0.99
	_check(is_split, "a lasso over both sides gives each side its own bone")
	main._get_history().undo()


func _check_rigid(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	var painter: Painter = main.get_node("Painter")
	var weights: PaintedWeights = main.skinner.weights
	var panel: PaintPanel = main.get_node("%PaintPanel")
	var leg := rig.find_bone("LeftLowerLeg")
	var before := _get_sums(rig)
	panel.get_node("%SnapToEdges").button_pressed = true
	_draw_lasso(main, rig.joint_positions[leg], Vector3(0.08, 0.08, 0))
	panel.get_node("%SnapToEdges").button_pressed = false
	var plate := painter._selected.keys()
	var twins := painter._selected_twins.keys()
	_check(not plate.is_empty() and not twins.is_empty(), "a snapping lasso selects a part, on both sides")
	panel.get_node("%MakeRigid").pressed.emit()
	var is_rigid := func() -> bool:
		return plate.all(func(point: int) -> bool: return weights.get_weight(point, leg) == 1.0) \
				and twins.all(func(point: int) -> bool: return weights.get_weight(point, rig.get_twin(leg)) == 1.0)
	_check(is_rigid.call(), "a rigid part follows one bone")
	_check_weights(rig)
	painter._on_weight_drag_started()
	painter._set_selected_weight(0.2)
	painter._on_weight_drag_ended()
	_check(is_rigid.call(), "painting leaves a rigid part alone")
	main.start_weights()
	await main.skinner.finished
	_check(is_rigid.call(), "computing weights leaves it alone too")
	main.get_node("%Paint").button_pressed = true
	_use_tool(main, PaintPanel.Tool.LASSO)
	panel.get_node("%SelectThrough").button_pressed = true
	_draw_lasso(main, rig.joint_positions[leg], Vector3(0.12, 0.12, 0))
	panel.get_node("%Release").pressed.emit()
	_check(not plate.any(weights.is_rigid) and not weights.is_painted(), "releasing it gives back the automatic weights")
	main._get_history().undo()
	_check(is_rigid.call(), "releasing can be undone")
	main._get_history().undo()
	await main.skinner.finished
	main._get_history().undo()
	_check(_is_same(_get_sums(rig), before), "making it rigid can be undone")


# A flat square with a raised plate in the middle.
func _check_snapping() -> void:
	var size := 41
	var builder := SurfaceTool.new()
	builder.begin(Mesh.PRIMITIVE_TRIANGLES)
	for x in size:
		for y in size:
			var is_plate := absi(x - 20) <= 8 and absi(y - 20) <= 8
			builder.add_vertex(Vector3(x, y, 1.5 if is_plate else 0.0) / size)
	for x in size - 1:
		for y in size - 1:
			var corner := x * size + y
			for index: int in [corner, corner + 1, corner + size, corner + size, corner + 1, corner + size + 1]:
				builder.add_index(index)
	var scene := MeshInstance3D.new()
	scene.mesh = builder.commit()
	var model := Model.new()
	model.add_child(scene)
	model._meshes.append(scene)
	var mesh := MeshPoints.new()
	mesh.add_mesh(scene.mesh, Transform3D.IDENTITY)
	var snapper := EdgeSnapper.new(mesh, model)
	# The line of the user is off to one side.
	var inside := {}
	var unsure := {}
	var plate := {}
	for x in size:
		for y in size:
			var from_line := maxi(absi(x - 22), absi(y - 21)) - 9
			if from_line < -4:
				inside[x * size + y] = true
			elif from_line <= 4:
				unsure[x * size + y] = 1.0 - absf(from_line) / 5.0
			# The row at the foot of the plate can go either way.
			var from_center := maxi(absi(x - 20), absi(y - 20))
			if from_center != 9:
				plate[x * size + y] = from_center < 9
	var found := inside.duplicate()
	for point in snapper.snap(inside, unsure):
		found[point] = true
	var wrong := 0
	for point: int in plate:
		wrong += int(found.has(point) != plate[point])
	_check(wrong <= 5, "a sloppy selection snaps to the edge of a plate (%d points are off)" % wrong)
	model.free()


func _draw_lasso(main: Node, center: Vector3, size: Vector3) -> void:
	var painter: Painter = main.get_node("Painter")
	var corners: Array[Vector2] = []
	for corner: Vector3 in [Vector3(-1, -1, 0), Vector3(1, -1, 0), Vector3(1, 1, 0), Vector3(-1, 1, 0)]:
		corners.append(painter.camera.unproject_position(center + corner * size))
	painter._start_lasso(corners[0])
	for corner in corners.slice(1):
		painter._extend_lasso(corner)
	painter._finish()


func _check_painting_in_pose(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	var weights: PaintedWeights = main.skinner.weights
	var elbow := rig.find_bone("LeftLowerArm")
	main._select(rig.get_joint(elbow))
	_use_tool(main, PaintPanel.Tool.ADD)
	var before := _get_sums(rig)
	main.get_node("%TestPose").button_pressed = true
	main._start_drag()
	rig.turn_joint(rig.find_bone("LeftUpperArm"), Vector3.BACK, -0.8, true)
	main._finish_drag()
	main.painter._surface.outdated = true
	var upper: Vector3 = rig.get_bone_global_pose(rig.find_bone("LeftUpperArm")).origin
	_stroke(main, [(upper + rig.get_bone_global_pose(elbow).origin) / 2.0])
	var painted := _get_sums(rig)
	_check(painted[elbow] > before[elbow], "a bent model can be painted")
	main.get_node("%TestPose").button_pressed = false
	_check(_is_same(_get_sums(rig), painted), "the paint stays after the test pose")
	main._get_history().undo()
	_check(_is_same(_get_sums(rig), before), "it can still be undone then")
	main._get_history().redo()

	# A step that was undone during the pose does not come back later.
	main.get_node("%TestPose").button_pressed = true
	_stroke(main, [rig.joint_positions[elbow]])
	main._get_history().undo()
	main.get_node("%TestPose").button_pressed = false
	main._get_history().undo()
	_check(_is_same(_get_sums(rig), before), "undone paint does not come back after the test pose")
	main._get_history().redo()


func _check_computing_over_paint(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	var weights: PaintedWeights = main.skinner.weights
	var painted := _get_sums(rig)
	main._on_skin_pressed()
	await main.skinner.finished
	_check(not weights.is_painted() and not _is_same(_get_sums(rig), painted), "computing weights removes the paint")
	main._get_history().undo()
	await main.skinner.finished
	_check(_is_same(_get_sums(rig), painted), "the paint can be brought back")
	main.get_node("%Paint").button_pressed = false
	_check(main.painter.bone == -1 and rig.get_joint(rig.find_bone("Head")).visible, "all joints show after painting")


func _check_painting_over_file(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	var weights: PaintedWeights = main.skinner.weights
	var original := _get_sums(rig)
	var elbow := rig.find_bone("LeftLowerArm")
	main._focus()
	main._select(rig.get_joint(elbow))
	main.get_node("%Paint").button_pressed = true
	_stroke(main, [(rig.joint_positions[elbow] + rig.joint_positions[rig.find_bone("LeftUpperArm")]) / 2.0])
	var painted := _get_sums(rig)
	_check(not _is_same(painted, original), "weights of the file can be painted over")
	main._on_skin_pressed()
	await main.skinner.finished
	_check(not rig.keeps_weights, "computing weights replaces those of the file")
	main._get_history().undo()
	_check(rig.keeps_weights and _is_same(_get_sums(rig), painted), "the weights of the file and the paint can be brought back")
	main._get_history().undo()
	_check(_is_same(_get_sums(rig), original), "after that, the stroke can be undone")


func _use_tool(main: Node, tool: PaintPanel.Tool) -> void:
	main.get_node("%PaintPanel").get_node("Rows/Tools").get_child(tool).button_pressed = true


# Paints over places inside the model, as seen from the camera.
func _stroke(main: Node, places: Array[Vector3]) -> void:
	var painter: Painter = main.get_node("Painter")
	painter._start_stroke(painter.camera.unproject_position(places[0]))
	_check(painter.is_busy(), "the stroke starts on the model")
	for place in places.slice(1):
		painter._continue_stroke(painter.camera.unproject_position(place))
	painter._finish()


# The sum of the weights of every bone, on the skinned model itself.
func _get_sums(rig: Rig) -> PackedFloat32Array:
	var sums := PackedFloat32Array()
	sums.resize(rig.get_bone_count())
	for mesh_instance: MeshInstance3D in rig.meshes.get_children():
		for surface in mesh_instance.mesh.get_surface_count():
			var arrays := mesh_instance.mesh.surface_get_arrays(surface)
			for i in arrays[Mesh.ARRAY_BONES].size():
				sums[arrays[Mesh.ARRAY_BONES][i]] += arrays[Mesh.ARRAY_WEIGHTS][i]
	return sums


func _is_same(a: PackedFloat32Array, b: PackedFloat32Array) -> bool:
	for i in a.size():
		if absf(a[i] - b[i]) > 0.05:
			return false
	return true


func _add_box(solver: AutoWeights, center: Vector3, size: Vector3) -> void:
	var box := BoxMesh.new()
	box.size = size
	box.subdivide_width = 7
	box.subdivide_height = 19
	box.subdivide_depth = 7
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	solver.mesh.add_mesh(mesh, Transform3D(Basis.IDENTITY, center))


# The smallest weight of a bone, or the largest, in the part below a height.
func _get_extreme_weight(solver: AutoWeights, surface: int, bone: int, below: float, largest := false) -> float:
	var result := 0.0 if largest else 1.0
	var points: PackedInt32Array = solver.mesh.surface_points[surface]
	for vertex in points.size():
		if solver.mesh.points[points[vertex]].y > below:
			continue
		var weight := 0.0
		for slot in range(vertex * 4, vertex * 4 + 4):
			if solver.surface_bones[surface][slot] == bone:
				weight += solver.surface_weights[surface][slot]
		result = maxf(result, weight) if largest else minf(result, weight)
	return result


func _check_toggles(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	var camera: FlyCamera = main.get_node("FlyCamera")
	var snap: CheckBox = main.get_node("%SnapToMiddle")
	var only: CheckBox = main.get_node("%OnlySelected")
	var original := rig.joint_positions.duplicate()
	var hand := rig.find_bone("LeftHand")
	var finger := rig.find_bone("LeftIndexDistal")

	only.button_pressed = true
	_check(rig.get_joint(hand).visible, "every joint shows while none is selected")
	main._select(rig.get_joint(hand))
	_check(rig.get_joint(hand).visible and rig.get_joint(finger).visible, "the selected joint and those below it show")
	_check(not rig.get_joint(rig.find_bone("LeftLowerArm")).visible, "the parent of the selected joint is hidden")
	_check(not rig.get_joint(rig.find_bone("RightHand")).visible, "the other side is hidden")
	_check(not rig.get_joint(hand).bone_mesh.visible, "no bone runs to the hidden parent")
	only.button_pressed = false
	_check(rig.get_joint(rig.find_bone("Head")).visible, "every joint shows again")

	# Drag the knee, which starts in front of the leg, straight from the front.
	var knee := rig.find_bone("LeftLowerLeg")
	rig.move_joint(knee, Vector3(0.11, 0.5, 0.3), true, true)
	await physics_frame
	await physics_frame
	main._select(rig.get_joint(knee))
	var mouse := camera.unproject_position(Vector3(0.11, 0.5, 0.3))
	snap.button_pressed = false
	main._drag_joint(mouse)
	_check(absf(rig.joint_positions[knee].z - 0.3) < 0.001, "a joint keeps its depth without snapping")
	snap.button_pressed = true
	main._drag_joint(mouse)
	_check(absf(rig.joint_positions[knee].z) < 0.05, "a joint snaps to the middle of the model")
	rig.set_joint_positions(original)


func _check_roll(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	var left := rig.find_bone("LeftLowerArm")
	var right := rig.find_bone("RightLowerArm")
	var before := rig.get_bone_global_rest(left).basis
	var hand := rig.get_bone_global_rest(rig.find_bone("LeftHand"))
	var along := (rig.joint_positions[rig.find_bone("LeftHand")] - rig.joint_positions[left]).normalized()
	rig.roll_bone(left, 0.5, true)
	var after := rig.get_bone_global_rest(left).basis
	_check(after.is_equal_approx(Basis(along, 0.5) * before), "a bone rolls around its own length")
	_check(rig.get_bone_global_rest(rig.find_bone("LeftHand")).is_equal_approx(hand), "rolling a bone leaves its children")
	_check(_is_mirrored(after, rig.get_bone_global_rest(right).basis), "the other bone rolls the opposite way")
	rig.roll_bone(left, -0.5, true)

	var head := rig.find_bone("Head")
	var eye := rig.find_bone("LeftEye")
	var original := rig.joint_positions.duplicate()
	var head_basis := rig.get_bone_global_rest(head).basis
	rig.move_joint(eye, rig.joint_positions[eye] + Vector3(0, 0, 0.06), true)
	_check(rig.get_bone_global_rest(head).basis.is_equal_approx(head_basis), "moving the eyes does not tilt the head")
	rig.set_joint_positions(original)


func _check_exact_moves(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	var left := rig.find_bone("LeftLowerArm")
	var right := rig.find_bone("RightLowerArm")
	main._select(rig.get_joint(left))
	var before := rig.joint_positions.duplicate()
	main._start_drag()
	main._on_controls_moved(Vector3.BACK, 40.0)
	main._finish_drag()
	var moved := rig.joint_positions[left] - before[left]
	_check(moved.z > 0.0 and is_zero_approx(moved.x) and is_zero_approx(moved.y), "an arrow moves a joint along its own axis only")
	main._undo.undo()
	_check(rig.joint_positions[left].is_equal_approx(before[left]), "a move with an arrow can be undone")
	# In front of the model, where dragging would snap to the middle.
	var front: float = main.model.get_bounds().end.z + 0.1
	main._on_controls_position_entered(2, front)
	_check(is_equal_approx(rig.joint_positions[left].z, front), "an entered position does not snap to the middle")
	_check(is_equal_approx(rig.joint_positions[right].z, front), "an entered position is mirrored")
	main._undo.undo()
	_check(rig.joint_positions[left].is_equal_approx(before[left]), "an entered position can be undone")


func _check_skinned_roll(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	var model: Model = main.get_node("Model")
	var bone := rig.find_bone("LeftLowerArm")
	var weights := _get_weights(rig)
	var rest := rig.get_bone_global_rest(bone)
	main._start_drag()
	rig.roll_bone(bone, 0.5, true)
	main._finish_drag()
	var skin: Skin = rig.meshes.get_child(0).skin
	var in_place := rig.get_bone_global_rest(bone) * skin.get_bind_pose(bone)
	_check(in_place.is_equal_approx(model.get_meshes()[0].transform), "rolling a bone does not bend the model")
	_check(_get_weights(rig) == weights and rig.meshes.visible, "rolling a bone keeps the weights")
	main._get_history().undo()
	_check(rig.get_bone_global_rest(bone).is_equal_approx(rest), "a roll can be undone")
	main._get_history().redo()
	_check(not rig.get_bone_global_rest(bone).is_equal_approx(rest), "a roll can be redone")
	_check_undo_steps(main, bone)


# Two steps in a row, because the second one must not change the first.
func _check_undo_steps(main: Node, bone: int) -> void:
	var rig: Rig = main.get_node("Rig")
	var rolls: Array[PackedFloat32Array] = [rig.bone_rolls.duplicate()]
	for i in 2:
		main._start_drag()
		rig.roll_bone(bone, 0.3, true)
		main._finish_drag()
		rolls.append(rig.bone_rolls.duplicate())
	main._get_history().undo()
	main._get_history().undo()
	_check(rig.bone_rolls == rolls[0], "two rolls can be undone")
	main._get_history().redo()
	_check(rig.bone_rolls == rolls[1], "the first roll can be redone")
	main._get_history().redo()
	_check(rig.bone_rolls == rolls[2], "the second roll can be redone")


func _check_reach(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	var skinner: Skinner = main.get_node("Skinner")
	var slider: HSlider = main.get_node("%Reach")
	var left := rig.find_bone("LeftLowerArm")
	var right := rig.find_bone("RightLowerArm")
	main._select(rig.get_joint(rig.find_bone("LeftEye")))
	_check(not slider.editable, "a bone without weights has no reach")
	main._select(rig.get_joint(left))
	_check(slider.editable, "the reach of a bone can be changed")
	var mesh_instance: MeshInstance3D = rig.meshes.get_child(0)
	_check(mesh_instance.get_surface_override_material(0) != null, "the weights of the selected bone show")
	main.get_node("%ShowWeights").button_pressed = false
	_check(mesh_instance.get_surface_override_material(0) == null, "the weights can be hidden")
	main.get_node("%ShowWeights").button_pressed = true

	var weights := _get_weights(rig)
	slider.drag_started.emit()
	slider.value = 50
	await skinner.finished
	slider.drag_ended.emit(true)
	_check(_get_weights(rig) != weights, "the reach changes the weights")
	_check(is_equal_approx(rig.bone_reaches[right], 0.5), "the other side reaches as far")
	_check(rig.meshes.get_child(0).get_surface_override_material(0) != null, "the new weights show")
	main._get_history().undo()
	await skinner.finished
	_check(_get_weights(rig) == weights and slider.value == 100, "the reach can be undone")


func _check_test_pose(main: Node) -> void:
	var rig: Rig = main.get_node("Rig")
	var test_pose: CheckBox = main.get_node("%TestPose")
	var left := rig.find_bone("LeftUpperArm")
	var right := rig.find_bone("RightUpperArm")
	main._select(rig.get_joint(left))
	var controls: JointControls = main.get_node("%JointControls")
	var selected: Joint = main._selected
	await process_frame
	await process_frame
	main._select(rig.get_joint(rig.find_bone("Chest")))
	await process_frame
	await process_frame
	var middle: float = controls.fields[0].value
	controls.fields[0].value = middle + 0.1
	await process_frame
	await process_frame
	_check(is_equal_approx(controls.fields[0].value, middle), "a refused position does not stay in the field")
	main._select(selected)
	await process_frame
	await process_frame
	_check(controls.visible and not controls.rings.turn_x.visible, "only the roll ring shows while fitting")
	_check(controls.arrows.visible and controls.fields[0].editable, "a joint can be moved while fitting")
	test_pose.button_pressed = true
	await process_frame
	await process_frame
	_check(controls.rings.turn_x.visible and controls.rings.turn_z.visible, "all rings show in a test pose")
	_check(not controls.arrows.visible and not controls.fields[0].editable, "a joint cannot be moved in a test pose")
	var rest := rig.get_bone_global_rest(left)
	main._start_drag()
	rig.turn_joint(left, Vector3(1, 2, 3).normalized(), 0.7, true)
	main._finish_drag()
	var hands := [rig.get_bone_global_pose(rig.find_bone("LeftHand")), rig.get_bone_global_pose(rig.find_bone("RightHand"))]
	_check((hands[0].origin * Vector3(-1, 1, 1)).distance_to(hands[1].origin) < 0.001, "the other arm turns along")
	_check(_is_mirrored(rig.get_bone_global_pose(left).basis, rig.get_bone_global_pose(right).basis), "the other joint is mirrored")
	_check(rig.get_bone_global_rest(left).is_equal_approx(rest), "a test pose does not change the skeleton")
	main._get_history().undo()
	_check(rig.get_bone_global_pose(left).is_equal_approx(rest), "a test pose can be undone")
	main._get_history().redo()
	test_pose.button_pressed = false
	_check(rig.get_bone_global_pose(left).is_equal_approx(rest), "leaving the test pose resets it")


# Mirrored axes may point the opposite way: a basis cannot be mirrored itself.
func _is_mirrored(left: Basis, right: Basis) -> bool:
	var flip := Basis.from_scale(Vector3(-1, 1, 1))
	var mirrored := flip * left
	for column in 3:
		if absf(absf(mirrored[column].normalized().dot(right[column].normalized())) - 1.0) > 0.001:
			return false
	return true


# Exports the rig, imports it again and keeps its skeleton.
func _check_existing_skeleton(main: Node, folder: String) -> void:
	var model: Model = main.get_node("Model")
	var rig: Rig = main.get_node("Rig")
	var dialog: ConfirmationDialog = main.get_node("%SkeletonDialog")
	var path := OS.get_temp_dir().path_join("rigstep_test_rigged_%d.glb" % OS.get_process_id())
	var joints := {}
	for bone in rig.get_bone_count():
		joints[rig.get_bone_name(bone)] = rig.joint_positions[bone]
	var bounds := model.get_bounds()
	RigExporter.save(rig, path)
	var scene := RigExporter.create_scene(rig, path.get_file().get_basename())
	_check(RigExporter.create_file(scene) == FileAccess.get_file_as_bytes(path), "the browser gets the same file")
	scene.free()

	main.import_model(path)
	DirAccess.remove_absolute(path)
	_check(dialog.visible, "a file with a skeleton asks what to do")
	dialog.get_cancel_button().pressed.emit()
	_check(not rig.is_created() and model.is_loaded(), "the skeleton can be left out")
	main._ask_about_skeleton()
	dialog.get_ok_button().pressed.emit()
	_check(rig.get_bone_count() == joints.size(), "the skeleton of the file is used")
	_check(model.get_bounds().is_equal_approx(bounds), "the model keeps its size and place")
	for bone in rig.get_bone_count():
		if rig.joint_positions[bone].distance_to(joints[rig.get_bone_name(bone)]) > 0.001:
			_check(false, "%s stays in place" % rig.get_bone_name(bone))
	_check(rig.is_skinned(), "the weights of the file are used")
	_check_weights(rig)

	var weights := _get_weights(rig)
	main._set_joints(_moved(rig, rig.find_bone("LeftLowerArm"), Vector3(0.05, 0, 0)))
	_check(_get_weights(rig) == weights, "weights of the file are kept when a joint moves")
	var bone := rig.find_bone("LeftLowerArm")
	var skin: Skin = rig.meshes.get_child(0).skin
	var in_place := rig.get_bone_global_rest(bone) * skin.get_bind_pose(bone)
	_check(in_place.is_equal_approx(model.get_meshes()[0].transform), "moving a joint does not bend the model")
	_check_export(rig)
	await _check_painting_over_file(main)

	main.import_model(folder + "character.glb")
	_check(model.source_rig == null and not dialog.visible, "a file without a skeleton does not ask")


func _moved(rig: Rig, bone: int, offset: Vector3) -> PackedVector3Array:
	var positions := rig.joint_positions.duplicate()
	positions[bone] += offset
	return positions


func _get_weights(rig: Rig) -> PackedFloat32Array:
	var mesh_instance: MeshInstance3D = rig.meshes.get_child(0)
	return mesh_instance.mesh.surface_get_arrays(0)[Mesh.ARRAY_WEIGHTS]


func _check_weights(rig: Rig) -> void:
	var weights := _get_weights(rig)
	var wrong := 0
	for i in range(0, weights.size(), 4):
		if absf(weights[i] + weights[i + 1] + weights[i + 2] + weights[i + 3] - 1.0) > 0.01:
			wrong += 1
	_check(wrong == 0, "the weights of every vertex add up to one")


func _check_export(rig: Rig) -> void:
	var path := OS.get_temp_dir().path_join("rigstep_test_%d.glb" % OS.get_process_id())
	_check(RigExporter.save(rig, path) == OK, "the rig is exported")
	var state := GLTFState.new()
	_check(GLTFDocument.new().append_from_file(path, state) == OK, "the export can be read")
	var joints := {}
	for skin in state.json.get("skins", []):
		for node in skin.joints:
			joints[state.json.nodes[node].name] = true
	for bone in rig.get_bone_count():
		if not joints.has(rig.get_bone_name(bone)):
			_check(false, "%s is exported as a skin joint" % rig.get_bone_name(bone))
	_check(joints.size() == rig.get_bone_count(), "every bone is a skin joint")
	DirAccess.remove_absolute(path)


func _check(passed: bool, what: String) -> void:
	print("%s  %s" % ["ok  " if passed else "FAIL", what])
	if not passed:
		_failures += 1
