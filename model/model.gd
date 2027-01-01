class_name Model
extends Node3D
## The imported model, shown without a skeleton.
##
## Its surface is copied to [StaticBody3D] shapes so joints can be dropped
## inside the mesh with ordinary physics raycasts.

const RAY_LENGTH := 1000.0
const MAX_HITS := 64
## Plain white hides the shape, so surfaces without colours look like clay. This
## is not exported.
const CLAY: Material = preload("res://model/clay.material.tres")

## The skeleton that came with the file, or null when it had none.
var source_rig: SourceRig
## How far the model was turned after it was loaded, around Y in radians.
var angle := 0.0

var _meshes: Array[MeshInstance3D] = []
var _points: MeshPoints

@onready var body: StaticBody3D = $Body


## Replaces the current model with a glTF or GLB file.
func load_file(path: String) -> Error:
	return show_scene(read_file(path)) if FileAccess.file_exists(path) else ERR_FILE_NOT_FOUND


## Reads a glTF or GLB file, for [method show_scene]. This does not touch the
## scene, so it can run on a worker thread. Returns null when it fails.
static func read_file(path: String) -> Node:
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var error := document.append_from_file(path, state)
	return document.generate_scene(state) if error == OK else null


## Reads a file for its skeleton or animations, also an FBX file. Some files only
## have bones and no mesh, so those are not marked as a skeleton.
static func read_skeleton_file(path: String) -> Node:
	for all_are_bones: bool in [false, true]:
		var is_fbx := path.get_extension().to_lower() == "fbx"
		var document: GLTFDocument = FBXDocument.new() if is_fbx else GLTFDocument.new()
		var state: GLTFState = FBXState.new() if is_fbx else GLTFState.new()
		state.import_as_skeleton_bones = all_are_bones
		if document.append_from_file(path, state) != OK:
			return null
		var scene := document.generate_scene(state)
		if scene is Skeleton3D:
			# Without anything else in the file, it is at the top.
			var top := Node3D.new()
			top.add_child(scene)
			return top
		if scene == null or all_are_bones or scene.find_children("*", "Skeleton3D", true, false):
			return scene
		scene.free()
	return null


## The same for a GLB file in memory.
static func read_buffer(data: PackedByteArray) -> Node:
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var error := document.append_from_buffer(data, "", state)
	return document.generate_scene(state) if error == OK else null


## Returns the content of a file as GLB, with all files that belong to it. It is
## empty when that fails.
static func read_as_glb(path: String) -> PackedByteArray:
	if path.get_extension().to_lower() == "glb":
		return FileAccess.get_file_as_bytes(path)
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var error := document.append_from_file(path, state)
	return document.generate_buffer(state) if error == OK else PackedByteArray()


## Replaces the current model with the same as another, only to look at.
func show_copy(other: Model) -> void:
	clear()
	angle = other.angle
	for source in other.get_meshes():
		var copy := source.duplicate() as MeshInstance3D
		add_child(copy)
		_meshes.append(copy)


## Replaces the current model with what was read from a file.
func show_scene(scene: Node) -> Error:
	if scene == null:
		return ERR_FILE_CORRUPT
	if scene.find_children("*", "MeshInstance3D", true, false).is_empty():
		scene.free()
		return ERR_INVALID_DATA

	clear()
	add_child(scene)
	source_rig = _read_rig(scene)
	for mesh_instance: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		_meshes.append(_copy_mesh(mesh_instance))
	scene.free()
	return OK


func clear() -> void:
	for mesh_instance in _meshes:
		mesh_instance.free()
	_meshes.clear()
	_points = null
	angle = 0.0
	source_rig = null
	for shape in body.get_children():
		shape.free()


func is_loaded() -> bool:
	return not _meshes.is_empty()


func get_meshes() -> Array[MeshInstance3D]:
	return _meshes


## The points of all meshes, which stay the same whatever the skeleton does.
func get_points() -> MeshPoints:
	if _points == null:
		_points = MeshPoints.new()
		for mesh_instance in _meshes:
			_points.add_mesh(mesh_instance.mesh, mesh_instance.transform)
	return _points


## Turns the model around its origin, by an angle around Y in radians.
func turn(extra_angle: float) -> void:
	_points = null
	angle += extra_angle
	for shape in body.get_children():
		shape.free()
	for mesh_instance in _meshes:
		mesh_instance.transform = Transform3D(Basis(Vector3.UP, extra_angle), Vector3.ZERO) * mesh_instance.transform
		_add_shape(mesh_instance)


func get_bounds() -> AABB:
	var bounds := AABB()
	for i in _meshes.size():
		var mesh_bounds := _meshes[i].transform * _meshes[i].get_aabb()
		bounds = mesh_bounds if i == 0 else bounds.merge(mesh_bounds)
	return bounds


## Returns the point halfway between the surface the ray enters and the surface
## where it leaves the model again, or null when the ray misses. It is never
## deeper than [param max_depth] below the surface.
func find_middle(from: Vector3, direction: Vector3, max_depth := INF) -> Variant:
	var entry: Variant = null
	var last := Vector3.ZERO
	var depth := 0
	var query := PhysicsRayQueryParameters3D.create(from, from + direction * RAY_LENGTH)
	query.hit_back_faces = true
	for i in MAX_HITS:
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if hit.is_empty():
			break
		last = hit.position
		if _get_face_normal(hit).dot(direction) < 0.0:
			depth += 1
			if entry == null:
				entry = last
		elif entry != null:
			depth -= 1
			if depth <= 0:
				break
		query.from = last + direction * 0.0001
	if entry == null:
		return null
	return entry + direction * minf(entry.distance_to(last) / 2.0, max_depth)


## True when a place is in or on the model. Hair often is a heap of loose
## strands with holes, so it only looks whether the model is all around.
func contains(at: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	var near := PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = get_bounds().size.y * 0.015
	near.shape = sphere
	near.transform.origin = at
	if space.intersect_shape(near, 1):
		return true
	var hits := 0
	for direction: Vector3 in [Vector3.LEFT, Vector3.RIGHT, Vector3.UP, Vector3.DOWN, Vector3.FORWARD, Vector3.BACK]:
		var query := PhysicsRayQueryParameters3D.create(at, at + direction * RAY_LENGTH)
		query.hit_back_faces = true
		hits += int(not space.intersect_ray(query).is_empty())
	# A skirt is open at the bottom.
	return hits >= 5


# The normal in the raycast result always faces the ray, so it cannot tell the
# front of the model from the back. The winding of the triangle can.
func _get_face_normal(hit: Dictionary) -> Vector3:
	var collision := body.get_child(hit.shape) as CollisionShape3D
	var faces: PackedVector3Array = collision.get_meta("faces")
	var i: int = hit.face_index * 3
	return Plane(faces[i], faces[i + 1], faces[i + 2]).normal


func _read_rig(scene: Node) -> SourceRig:
	var skeletons := scene.find_children("*", "Skeleton3D", true, false)
	if skeletons.is_empty():
		return null
	var result := SourceRig.new()
	for skeleton: Skeleton3D in skeletons:
		skeleton.reset_bone_poses()
		result.add_skeleton(skeleton)
	if result.bone_names.is_empty():
		return null
	for mesh_instance: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		result.add_mesh(mesh_instance)
	result.has_animations = not scene.find_children("*", "AnimationPlayer", true, false).is_empty()
	return result


## Where the mesh is while the skeleton is at rest.
static func get_rest_transform(source: MeshInstance3D) -> Transform3D:
	var skeleton := source.get_node_or_null(source.skeleton) as Skeleton3D
	if source.skin and skeleton:
		return _get_bind_transform(source.skin, 0, skeleton)
	return source.global_transform


static func _get_bind_transform(skin: Skin, bind: int, skeleton: Skeleton3D) -> Transform3D:
	var bone := SourceRig.get_bind_bone(skin, bind, skeleton)
	return skeleton.global_transform * skeleton.get_bone_global_rest(bone) * skin.get_bind_pose(bind)


# True when every bone leaves the mesh in the same place.
func _is_undeformed(source: MeshInstance3D, skeleton: Skeleton3D, expected: Transform3D) -> bool:
	var bounds := source.get_aabb()
	var tolerance := (expected * bounds).size.length() * 0.001
	for bind in source.skin.get_bind_count():
		var actual := _get_bind_transform(source.skin, bind, skeleton)
		for corner in 8:
			var point := bounds.get_endpoint(corner)
			if (actual * point).distance_to(expected * point) > tolerance:
				return false
	return true


func _copy_mesh(source: MeshInstance3D) -> MeshInstance3D:
	var copy := MeshInstance3D.new()
	copy.name = source.name
	copy.mesh = source.mesh
	copy.transform = get_rest_transform(source)
	var skeleton := source.get_node_or_null(source.skeleton) as Skeleton3D
	if source.skin and skeleton and not _is_undeformed(source, skeleton, copy.transform):
		# The bones bend the mesh even at rest. Keep the shape they give it.
		copy.mesh = source.bake_mesh_from_current_skeleton_pose()
		copy.transform = skeleton.global_transform
	copy.mesh = _add_normals(copy.mesh)
	for surface in copy.mesh.get_surface_count():
		copy.set_surface_override_material(surface, find_clay(copy.mesh, surface))
	add_child(copy)
	_add_shape(copy)
	return copy


## The clay for a surface that has no colours, or null for its own material.
static func find_clay(mesh: Mesh, surface: int) -> Material:
	var material := mesh.surface_get_material(surface) as BaseMaterial3D
	if material == null:
		return null if mesh.surface_get_material(surface) else CLAY
	var is_plain := material.albedo_texture == null and material.emission_texture == null and not material.emission_enabled
	var is_white := material.albedo_color.get_luminance() > 0.95 and material.albedo_color.a == 1.0
	return CLAY if is_plain and is_white and not material.vertex_color_use_as_albedo else null


# Some files only have points and triangles. Without the directions of the
# surface, light cannot show any shape. The vertices keep their order, because
# weights are kept by their number.
static func _add_normals(mesh: Mesh) -> Mesh:
	if mesh.get_blend_shape_count() > 0 or range(mesh.get_surface_count()).all(_has_normals.bind(mesh)):
		return mesh
	var result := ArrayMesh.new()
	for surface in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(surface)
		var flags := 0
		if arrays[Mesh.ARRAY_WEIGHTS] and arrays[Mesh.ARRAY_WEIGHTS].size() == arrays[Mesh.ARRAY_VERTEX].size() * 8:
			flags = Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
		if not _has_normals(surface, mesh):
			arrays[Mesh.ARRAY_NORMAL] = _find_normals(arrays)
		result.add_surface_from_arrays(mesh.surface_get_primitive_type(surface), arrays, [], {}, flags)
		result.surface_set_material(surface, mesh.surface_get_material(surface))
		result.surface_set_name(surface, mesh.surface_get_name(surface))
	return result


# Points and lines have no surface.
static func _has_normals(surface: int, mesh: Mesh) -> bool:
	return mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES or mesh.surface_get_format(surface) & Mesh.ARRAY_FORMAT_NORMAL


# Vertices at the same place share a normal, so no seams show.
static func _find_normals(arrays: Array) -> PackedVector3Array:
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var corners: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] else PackedInt32Array(range(vertices.size()))
	var firsts := {}
	var same := PackedInt32Array()
	same.resize(vertices.size())
	for i in vertices.size():
		same[i] = firsts.get_or_add(vertices[i], i)
	var normals := PackedVector3Array()
	normals.resize(vertices.size())
	for i in range(0, corners.size() - 2, 3):
		var a := vertices[corners[i]]
		# A large triangle counts for more. Godot sees the front clockwise.
		var normal := (vertices[corners[i + 2]] - a).cross(vertices[corners[i + 1]] - a)
		for corner in 3:
			normals[same[corners[i + corner]]] += normal
	for i in vertices.size():
		normals[i] = normals[same[i]].normalized() if same[i] == i else normals[same[i]]
	return normals


func _add_shape(mesh_instance: MeshInstance3D) -> void:
	var faces := mesh_instance.transform * mesh_instance.mesh.get_faces()
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	shape.backface_collision = true
	var collision := CollisionShape3D.new()
	collision.shape = shape
	collision.set_meta("faces", faces)
	body.add_child(collision)
