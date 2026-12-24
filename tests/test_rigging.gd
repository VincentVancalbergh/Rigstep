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

	skinner.skin(model, rig)
	await skinner.finished
	_check(rig.is_skinned(), "the model is skinned")
	_check_weights(rig)
	var before := _get_weights(rig)
	main._set_joints(_moved(rig, elbow, Vector3(-0.08, 0, 0)))
	await skinner.finished
	_check(_get_weights(rig) != before, "weights follow a moved joint")

	_check_export(rig)
	await process_frame
	main.free()
	print("FAILED: %d" % _failures if _failures else "All tests passed.")
	quit(1 if _failures else 0)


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
