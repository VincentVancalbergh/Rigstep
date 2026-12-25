class_name RotationRing
extends DragHandle
## A ring the user can drag to turn something around the axis of the ring.

# Below this, the ring is seen so much from the side that the mouse cannot
# follow it around.
const MIN_FACING := 0.35

## A little thicker than the visible ring, so it is easy to grab.
@export var grab_mesh: Mesh

var _camera: Camera3D
var _axis := Vector3.UP
var _last_mouse := Vector2.ZERO
var _follows_circle := false
var _last_direction := Vector3.ZERO
var _turn_per_pixel := Vector2.ZERO


func _ready() -> void:
	super()
	$CollisionShape3D.shape = grab_mesh.create_trimesh_shape()


func start_drag(camera: Camera3D, mouse: Vector2) -> void:
	_camera = camera
	_axis = get_axis()
	_last_mouse = mouse
	var to_camera := camera.global_position - global_position
	_follows_circle = absf(_axis.dot(to_camera.normalized())) > MIN_FACING
	if _follows_circle:
		_last_direction = _get_direction(mouse)
		return
	# Seen from the side: the front of the ring moves along with the mouse.
	var front := to_camera.slide(_axis).normalized() * global_basis.y.length()
	var point := global_position + front
	var step := _axis.cross(front) * 0.1
	var pixels_per_turn := (camera.unproject_position(point + step) - camera.unproject_position(point)) / 0.1
	_turn_per_pixel = pixels_per_turn / pixels_per_turn.length_squared()


## Returns how far the ring turned since the last call, in radians.
func drag(mouse: Vector2) -> float:
	var moved := mouse - _last_mouse
	_last_mouse = mouse
	if not _follows_circle:
		return moved.dot(_turn_per_pixel)
	var direction := _get_direction(mouse)
	if direction.is_zero_approx():
		return 0.0
	var angle := 0.0
	if not _last_direction.is_zero_approx():
		angle = _last_direction.signed_angle_to(direction, _axis)
	_last_direction = direction
	return angle


# From the center of the ring to the mouse, on the plane of the ring.
func _get_direction(mouse: Vector2) -> Vector3:
	var plane := Plane(_axis, global_position)
	var hit: Variant = plane.intersects_ray(_camera.project_ray_origin(mouse), _camera.project_ray_normal(mouse))
	return Vector3.ZERO if hit == null else (hit - global_position).normalized()
