class_name WeightView
extends Node
## Colours the skinned model by the influence of one bone, and marks where the
## brush is.

const TEXTURE_WIDTH := 1024


## The values of all vertices of one surface, as a texture for the shader.
class VertexTexture:
	var values: PackedFloat32Array
	var texture: ImageTexture
	var _format: Image.Format
	var _height: int

	func _init(count: int, channels: int) -> void:
		_format = {1: Image.FORMAT_RF, 2: Image.FORMAT_RGF, 3: Image.FORMAT_RGBF}[channels]
		_height = ceili(float(count) / TEXTURE_WIDTH)
		values.resize(TEXTURE_WIDTH * _height * channels)

	# From outside, every write would copy all values.
	func put(index: int, value: float) -> void:
		values[index] = value

	func upload() -> void:
		var image := Image.create_from_data(TEXTURE_WIDTH, _height, false, _format, values.to_byte_array())
		if texture:
			texture.update(image)
		else:
			texture = ImageTexture.create_from_image(image)


@export var material: ShaderMaterial

var _weights: PaintedWeights
var _bone := -1
# One of each per surface.
var _materials: Array[ShaderMaterial] = []
var _values: Array[VertexTexture] = []
var _marks: Array[VertexTexture] = []
var _marked := {}


## Shows how much every vertex follows [param bone], or the normal look of the
## model when it is -1.
func show_bone(rig: Rig, weights: PaintedWeights, bone: int) -> void:
	_weights = weights
	_bone = bone
	_materials.clear()
	_values.clear()
	_marks.clear()
	_marked.clear()
	for mesh_instance: MeshInstance3D in rig.meshes.get_children():
		for surface in mesh_instance.mesh.get_surface_count():
			if bone < 0:
				mesh_instance.set_surface_override_material(surface, Model.find_clay(mesh_instance.mesh, surface))
			else:
				var colored: ShaderMaterial = material.duplicate()
				_materials.append(colored)
				_values.append(_create_values(_materials.size() - 1))
				colored.set_shader_parameter("weights", _values[-1].texture)
				mesh_instance.set_surface_override_material(surface, colored)


## Shows the weights of some points again, after they changed.
func update_points(points: Array) -> void:
	if _materials.is_empty():
		return
	var changed := {}
	for point: int in points:
		var vertices := _weights.get_vertices(point)
		for i in range(0, vertices.size(), 2):
			_values[vertices[i]].put(vertices[i + 1], _weights.get_vertex_weight(vertices[i], vertices[i + 1], _bone))
			changed[vertices[i]] = true
	for surface: int in changed:
		_values[surface].upload()


## Marks points with a colour that the weights do not use. The first value of a
## mark is the strength of that colour, and the second one is 1 where the edge
## of the brush can show.
func set_marks(marks: Dictionary) -> void:
	if _materials.is_empty() or (marks.is_empty() and _marked.is_empty()):
		return
	if _marks.is_empty():
		_create_marks()
	var changed := {}
	for point: int in _marked:
		if not marks.has(point):
			_set_mark(point, Vector2.ZERO, changed)
	for point: int in marks:
		_set_mark(point, marks[point], changed)
	_marked = marks
	for surface: int in changed:
		_marks[surface].upload()


## Shows the edge of the brush around these places on the model at rest.
func set_brush(centers: Array[Vector3], radius: float) -> void:
	if _marks.is_empty():
		return
	for colored in _materials:
		colored.set_shader_parameter("brush_radius", radius if centers else 0.0)
		if centers:
			colored.set_shader_parameter("brush_center", centers[0])
			colored.set_shader_parameter("other_center", centers[-1])


func _set_mark(point: int, mark: Vector2, changed: Dictionary) -> void:
	var vertices := _weights.get_vertices(point)
	for i in range(0, vertices.size(), 2):
		_marks[vertices[i]].put(vertices[i + 1] * 2, mark.x)
		_marks[vertices[i]].put(vertices[i + 1] * 2 + 1, mark.y)
		changed[vertices[i]] = true


func _create_values(surface: int) -> VertexTexture:
	var bones := _weights.bones[surface]
	var weights := _weights.weights[surface]
	var count := _weights.mesh.surface_points[surface].size()
	var influences := _weights.get_influences(surface)
	var result := VertexTexture.new(count, 1)
	var values := result.values
	for i in weights.size():
		if bones[i] == _bone:
			values[i / influences] += weights[i]
	result.values = values
	result.upload()
	return result


func _create_marks() -> void:
	for surface in _materials.size():
		var ids := _weights.mesh.surface_points[surface]
		var marks := VertexTexture.new(ids.size(), 2)
		marks.upload()
		_marks.append(marks)
		_materials[surface].set_shader_parameter("marks", marks.texture)
		var positions := VertexTexture.new(ids.size(), 3)
		var values := positions.values
		for vertex in ids.size():
			for axis in 3:
				values[vertex * 3 + axis] = _weights.mesh.points[ids[vertex]][axis]
		positions.values = values
		positions.upload()
		_materials[surface].set_shader_parameter("rest_positions", positions.texture)
