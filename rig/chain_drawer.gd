class_name ChainDrawer
extends Node
## Lets the user draw a line on the model, to put a row of bones there.

signal drawn(line: PackedVector3Array)
signal missed

## How many places of the line are looked up in the model.
const SAMPLES := 40
## Over how many of those the depth is evened out, to both sides.
const SMOOTH_REACH := 4
## A shorter line is a click, in pixels.
const MIN_LENGTH := 12.0
## How deep the line is below the surface when it does not go through the
## middle, in heights of the model.
const SKIN_DEPTH := 0.015

@export var camera: FlyCamera
@export var model: Model
@export var snap_to_middle: BaseButton

var enabled := false:
	set(value):
		enabled = value
		_stop()

var _is_drawing := false

@onready var line: Line2D = %Line


func _unhandled_input(event: InputEvent) -> void:
	if _is_drawing and event is InputEventMouseMotion:
		line.add_point(event.position)
	elif _is_drawing and event.is_action_released("select"):
		var points := line.points
		_stop()
		_finish(points)
	elif enabled and event.is_action_pressed("select") and not Input.is_action_pressed("orbit") and not camera.is_flying():
		_is_drawing = true
		line.points = [event.position]
		# The joints in front of the model must not take this click.
		get_viewport().set_input_as_handled()


func is_busy() -> bool:
	return _is_drawing


func _stop() -> void:
	_is_drawing = false
	if line:
		line.clear_points()


func _finish(points: PackedVector2Array) -> void:
	var curve := Curve2D.new()
	for point in points:
		curve.add_point(point)
	if curve.get_baked_length() < MIN_LENGTH:
		return
	var result := trace(points, camera, snap_to_middle.button_pressed)
	if result.is_empty():
		missed.emit()
	else:
		drawn.emit(result)


## Finds the line in the model under [param points], which are places on the
## screen of [param from]. The line runs through the middle of the model or just
## below its surface. It is empty when it misses the model.
func trace(points: PackedVector2Array, from: Camera3D, in_middle: bool) -> PackedVector3Array:
	var curve := Curve2D.new()
	for point in points:
		curve.add_point(point)
	var max_depth := INF if in_middle else model.get_bounds().size.y * SKIN_DEPTH
	var origins := PackedVector3Array()
	var directions := PackedVector3Array()
	var depths := PackedFloat32Array()
	for i in SAMPLES:
		var mouse := curve.sample_baked(curve.get_baked_length() * i / (SAMPLES - 1))
		origins.append(from.project_ray_origin(mouse))
		directions.append(from.project_ray_normal(mouse))
		depths.append(_find_depth(origins[i], directions[i], max_depth))
	if not _fill_gaps(depths):
		return []
	var result := PackedVector3Array()
	for i in SAMPLES:
		var sum := 0.0
		# Fewer near the ends, so those stay where they were drawn.
		var reach := mini(SMOOTH_REACH, mini(i, SAMPLES - 1 - i))
		for j in range(i - reach, i + reach + 1):
			sum += depths[j]
		result.append(origins[i] + directions[i] * sum / (reach * 2 + 1))
	return result


# How far from the camera the line is, or INF next to the model.
func _find_depth(from: Vector3, direction: Vector3, max_depth: float) -> float:
	var middle: Variant = model.find_middle(from, direction, max_depth)
	return INF if middle == null else from.distance_to(middle)


# Next to the model, the line keeps the depth that it had last. Returns false
# when it never touches the model.
func _fill_gaps(depths: PackedFloat32Array) -> bool:
	for step: int in [1, -1]:
		var last := INF
		for i in depths.size():
			var at := i if step > 0 else depths.size() - 1 - i
			if is_finite(depths[at]):
				last = depths[at]
			else:
				depths[at] = last
	return is_finite(depths[0])
