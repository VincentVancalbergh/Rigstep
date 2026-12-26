class_name Skinner
extends Node
## Binds the model to the rig, with automatic weights or those of the file.

signal finished

const CUSTOM_FORMATS := (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) \
		| (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT) \
		| (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT) \
		| (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT)

## The weights of the model, or null when there are none yet.
var weights: PaintedWeights

var _busy := false
var _again := false
# Keeps the distances, so other reaches do not have to measure them again.
var _solver: AutoWeights
# The weights of the skinned model as the graphics card has them.
var _skin_data := {}


func is_busy() -> bool:
	return _busy


## Computes the weights on a worker thread and shows the skinned model when
## they are done. A call while busy starts over with the latest joints.
func skin(model: Model, rig: Rig) -> void:
	_solver = null
	_run(model, rig)


## Computes the weights again for other reaches, while the joints are the same.
func reweigh(model: Model, rig: Rig) -> void:
	_run(model, rig)


## True when there are automatic weights that [method reweigh] can change.
func can_reweigh() -> bool:
	return _solver != null


## Call this when the skeleton is removed.
func forget() -> void:
	_solver = null
	weights = null


## Leaves the automatic weights, to use those of the file again.
func forget_automatic() -> void:
	_solver = null


func _run(model: Model, rig: Rig) -> void:
	if _busy:
		_again = true
		return
	_busy = true
	var solver: AutoWeights
	while true:
		_again = false
		var is_measured := _solver != null
		if not is_measured:
			_solver = _collect(model, rig)
		solver = _solver
		solver.set_reaches(rig.bone_reaches)
		var task := WorkerThreadPool.add_task(solver.weigh if is_measured else solver.solve)
		while not WorkerThreadPool.is_task_completed(task):
			await get_tree().process_frame
		WorkerThreadPool.wait_for_task_completion(task)
		if not _again:
			break
	_busy = false
	if model.is_loaded() and rig.is_created():
		_apply(solver.surface_bones, solver.surface_weights, model, rig)
	finished.emit()


## Shows the model with the weights that came with the file.
func skin_from_source(model: Model, rig: Rig) -> void:
	_apply(model.source_rig.surface_bones, model.source_rig.surface_weights, model, rig)


## Changes the weights of some points of the skinned model, to see a stroke
## while it is made. [method show_painted] has to follow when it is done.
func show_live(rig: Rig, points: Array) -> void:
	var changed := {}
	for point: int in points:
		var vertices := weights.get_vertices(point)
		for i in range(0, vertices.size(), 2):
			changed.get_or_add(vertices[i], []).append(vertices[i + 1])
	var first := 0
	for skinned: MeshInstance3D in rig.meshes.get_children():
		var mesh: ArrayMesh = skinned.mesh
		for i in mesh.get_surface_count():
			if changed.has(first + i):
				_update_skin_data(mesh, i, first + i, changed[first + i])
		first += mesh.get_surface_count()
	# Godot bends the model again only when a bone moves.
	rig.set_bone_pose(0, rig.get_bone_pose(0))


# Every vertex has its bones first and then its weights, as 16-bit numbers.
func _update_skin_data(mesh: ArrayMesh, mesh_surface: int, surface: int, vertices: Array) -> void:
	if not _skin_data.has(surface):
		_skin_data[surface] = RenderingServer.mesh_get_surface(mesh.get_rid(), mesh_surface).skin_data
	var data: PackedByteArray = _skin_data[surface]
	var count := weights.get_influences(surface)
	var bones := weights.bones[surface]
	var values := weights.weights[surface]
	for vertex: int in vertices:
		for i in count:
			var at := (vertex * count * 2 + i) * 2
			data.encode_u16(at, bones[vertex * count + i])
			data.encode_u16(at + count * 2, roundi(values[vertex * count + i] * 65535.0))
	_skin_data[surface] = data
	mesh.surface_update_skin_region(mesh_surface, 0, data)


## Gives the skinned model the weights that were painted.
func show_painted(model: Model, rig: Rig) -> void:
	_skin_data.clear()
	var surface := 0
	var sources := model.get_meshes()
	for i in sources.size():
		var skinned: MeshInstance3D = rig.meshes.get_child(i)
		skinned.mesh = _add_weights(sources[i].mesh, weights.bones, weights.weights, surface)
		surface += sources[i].mesh.get_surface_count()


## Keeps the weights, but makes the current joints the rest pose.
func rebind(model: Model, rig: Rig) -> void:
	var sources := model.get_meshes()
	for i in sources.size():
		(rig.meshes.get_child(i) as MeshInstance3D).skin = _create_skin(sources[i].transform, rig)


func _collect(model: Model, rig: Rig) -> AutoWeights:
	var solver := AutoWeights.new()
	for bone in rig.get_bone_count():
		if not rig.unweighted_bones.has(bone):
			var parent := rig.get_bone_parent(bone)
			while parent >= 0 and rig.unweighted_bones.has(parent):
				parent = rig.get_bone_parent(parent)
			solver.add_bone(bone, rig.joint_positions[bone], rig.get_bone_end(bone), parent, rig.get_chain_length(bone))
	solver.mesh = model.get_points()
	return solver


# The paint stays on top of the new weights.
func _apply(base_bones: Array[PackedInt32Array], base_weights: Array[PackedFloat32Array], model: Model, rig: Rig) -> void:
	if weights == null:
		weights = PaintedWeights.new(model.get_points(), rig)
	weights.set_base(base_bones, base_weights)
	_skin_data.clear()
	rig.clear_skin()
	var surface := 0
	for source in model.get_meshes():
		var skinned := MeshInstance3D.new()
		skinned.name = source.name
		skinned.mesh = _add_weights(source.mesh, weights.bones, weights.weights, surface)
		skinned.skin = _create_skin(source.transform, rig)
		rig.meshes.add_child(skinned)
		skinned.skeleton = skinned.get_path_to(rig)
		surface += source.mesh.get_surface_count()


func _add_weights(source: Mesh, bones: Array[PackedInt32Array], values: Array[PackedFloat32Array], first_surface: int) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	mesh.resource_name = source.resource_name
	var source_array := source as ArrayMesh
	if source_array:
		mesh.blend_shape_mode = source_array.blend_shape_mode
		for i in source_array.get_blend_shape_count():
			mesh.add_blend_shape(source_array.get_blend_shape_name(i))
	for i in source.get_surface_count():
		var arrays := source.surface_get_arrays(i)
		arrays[Mesh.ARRAY_BONES] = bones[first_surface + i]
		arrays[Mesh.ARRAY_WEIGHTS] = values[first_surface + i]
		# Files can have eight bones per vertex instead of four.
		var has_eight: bool = arrays[Mesh.ARRAY_WEIGHTS].size() == arrays[Mesh.ARRAY_VERTEX].size() * 8
		var flags := Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS if has_eight else 0
		# Texture coordinates after the second set are custom arrays, and Godot
		# has to be told how those are stored.
		if source_array:
			flags |= source_array.surface_get_format(i) & CUSTOM_FORMATS
		mesh.add_surface_from_arrays(source.surface_get_primitive_type(i), arrays, source.surface_get_blend_shape_arrays(i), {}, flags)
		mesh.surface_set_material(i, source.surface_get_material(i))
		if source_array:
			mesh.surface_set_name(i, source_array.surface_get_name(i))
	return mesh


# Every bone gets a bind, also the ones without weights. That is what makes
# Godot export them as joints of the skin instead of plain nodes.
func _create_skin(mesh_transform: Transform3D, rig: Rig) -> Skin:
	var skin := Skin.new()
	for bone in rig.get_bone_count():
		skin.add_bind(bone, rig.get_bone_global_rest(bone).affine_inverse() * mesh_transform)
		skin.set_bind_name(bone, rig.get_bone_name(bone))
	return skin
