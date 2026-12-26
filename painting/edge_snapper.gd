class_name EdgeSnapper
extends RefCounted
## Moves the border of a selection to the edge of what was selected, such as an
## armor plate.
##
## The border goes where the surface has a crease, or another colour or metal.
## Without a clear edge, it stays where the user drew it.

## How strongly a crease and a change of the material count.
const CREASE := 1.0
const MATERIAL := 6.0
## A ridge is more often in the middle of a plate than at its edge.
const RIDGE := 0.35
## Creases sharper than this are all the same, and so are changes of material.
const SHARPEST_CREASE := 5.0
const SHARPEST_CHANGE := 2.0
## How strongly the border keeps to the line of the user.
const LINE := 0.8
## How much the distance counts, so a border without any edge ends up halfway.
const DISTANCE := 0.07
const STEP := 0.1
## Differences count for this many times the usual distance between neighbours,
## so they mean the same in a rough and a fine mesh.
const SPAN := 3.0
const TEXTURE_SIZE := 512

var _mesh: MeshPoints
# The usual distance between two neighbours.
var _spacing: float
var _normals: PackedVector3Array
# The alpha is how much a point is metal.
var _colors: PackedColorArray


func _init(mesh: MeshPoints, model: Model) -> void:
	_mesh = mesh
	_mesh.connect_points()
	_spacing = _find_spacing()
	_find_normals()
	_find_colors(model)


## Divides the points near the line of the user. [param unsure] has how close
## each of them is to that line, from 0 to 1. The other points of the model are
## certain: they are in [param inside] or not. Returns the unsure points that
## belong inside.
func snap(inside: Dictionary, unsure: Dictionary) -> PackedInt32Array:
	# Both sides grow towards each other, over smooth places first. They meet at
	# the sharpest edge between them.
	var steps: Array[PackedInt32Array] = []
	var efforts := {}
	var sides := {}
	for point: int in unsure:
		for other in _mesh.neighbours[point]:
			if not unsure.has(other) and not sides.has(other):
				sides[other] = inside.has(other)
				_put(steps, other, 0.0, efforts)
	var result := PackedInt32Array()
	var is_done := {}
	var step := 0
	while step < steps.size():
		var next := 0
		while next < steps[step].size():
			var point := steps[step][next]
			next += 1
			if is_done.has(point):
				continue
			is_done[point] = true
			if unsure.has(point) and sides[point]:
				result.append(point)
			for other in _mesh.neighbours[point]:
				if is_done.has(other) or not unsure.has(other):
					continue
				var length := _mesh.points[point].distance_to(_mesh.points[other]) / _spacing
				var effort := maxf(efforts[point] + DISTANCE * length, _compare(point, other) + LINE * unsure[other])
				if effort < efforts.get(other, INF):
					sides[other] = sides[point]
					_put(steps, other, effort, efforts)
		step += 1
	return result


func _put(steps: Array[PackedInt32Array], point: int, effort: float, efforts: Dictionary) -> void:
	efforts[point] = effort
	var step := int(effort / STEP)
	while steps.size() <= step:
		steps.append(PackedInt32Array())
	steps[step].append(point)


# How different two neighbours are, for their distance.
func _compare(point: int, other: int) -> float:
	var way := _mesh.points[other] - _mesh.points[point]
	var turn := _normals[other] - _normals[point]
	var bend := turn.length()
	if turn.dot(way) > 0.0:
		bend *= RIDGE
	var a := _colors[point]
	var b := _colors[other]
	var change := Vector4(a.r - b.r, a.g - b.g, a.b - b.b, a.a - b.a).length()
	var scale := _spacing * SPAN / maxf(way.length(), _spacing * 0.5)
	return CREASE * minf(bend * scale, SHARPEST_CREASE) ** 2 + MATERIAL * minf(change * scale, SHARPEST_CHANGE) ** 2


func _find_spacing() -> float:
	var sum := 0.0
	var count := 0
	for i in range(0, _mesh.triangles.size(), 3):
		sum += _mesh.points[_mesh.triangles[i]].distance_to(_mesh.points[_mesh.triangles[i + 1]])
		count += 1
	return maxf(sum / maxi(count, 1), 0.000001)


func _find_normals() -> void:
	var points := _mesh.points
	var sums := PackedVector3Array()
	sums.resize(points.size())
	for i in range(0, _mesh.triangles.size(), 3):
		var a := _mesh.triangles[i]
		var b := _mesh.triangles[i + 1]
		var c := _mesh.triangles[i + 2]
		var normal := (points[c] - points[a]).cross(points[b] - points[a])
		sums[a] += normal
		sums[b] += normal
		sums[c] += normal
	for i in sums.size():
		sums[i] = sums[i].normalized()
	# Averages, because generated models are never quite smooth. A point counts as
	# much as its neighbours together, so a crease in a rough mesh stays sharp.
	_normals = sums.duplicate()
	for i in sums.size():
		_normals[i] *= maxf(_mesh.neighbours[i].size(), 1.0)
		for other in _mesh.neighbours[i]:
			_normals[i] += sums[other]
		_normals[i] = _normals[i].normalized()


func _find_colors(model: Model) -> void:
	_colors.resize(_mesh.points.size())
	var surface := 0
	for source in model.get_meshes():
		for i in source.mesh.get_surface_count():
			_read_material(source.mesh.surface_get_material(i) as BaseMaterial3D, source.mesh.surface_get_arrays(i), _mesh.surface_points[surface])
			surface += 1
	for pass_number in 2:
		var averages := _colors.duplicate()
		for point in averages.size():
			for other in _mesh.neighbours[point]:
				averages[point] += _colors[other]
			averages[point] /= _mesh.neighbours[point].size() + 1.0
		_colors = averages


func _read_material(material: BaseMaterial3D, arrays: Array, ids: PackedInt32Array) -> void:
	if material == null:
		return
	var places: Variant = arrays[Mesh.ARRAY_TEX_UV]
	var albedo := _get_image(material.albedo_texture) if places else null
	var metal := _get_image(material.metallic_texture) if places else null
	for vertex in ids.size():
		var color := material.albedo_color
		if albedo:
			color *= _get_pixel(albedo, places[vertex])
		color.a = material.metallic
		if metal:
			color.a *= _get_pixel(metal, places[vertex])[material.metallic_texture_channel] if material.metallic_texture_channel < 4 else 1.0
		_colors[ids[vertex]] = color


static func _get_image(texture: Texture2D) -> Image:
	var image := texture.get_image() if texture else null
	if image == null:
		return null
	if image.is_compressed():
		image.decompress()
	image.resize(TEXTURE_SIZE, TEXTURE_SIZE, Image.INTERPOLATE_BILINEAR)
	return image


static func _get_pixel(image: Image, place: Vector2) -> Color:
	var pixel := Vector2i((place.posmod(1.0) * TEXTURE_SIZE).floor())
	return image.get_pixelv(pixel.clampi(0, TEXTURE_SIZE - 1))
