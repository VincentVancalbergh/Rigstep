class_name MoveArrow
extends DragHandle
## An arrow the user can drag to move something along one axis.

# An arrow that points almost at the camera is very short on the screen. Do not
# let that make it more than this many times faster.
const MAX_SPEED_UP := 3.0

@export var letter := "X"

var _last_mouse := Vector2.ZERO
var _along := Vector2.ZERO


func _ready() -> void:
	super()
	$Letter.text = letter


func start_drag(camera: Camera3D, mouse: Vector2) -> void:
	_last_mouse = mouse
	var center := camera.unproject_position(global_position)
	var arrow := camera.unproject_position(global_position + get_axis()) - center
	var full_length := camera.unproject_position(global_position + camera.global_basis.x).distance_to(center)
	_along = arrow.normalized() * minf(full_length / maxf(arrow.length(), 0.001), MAX_SPEED_UP)


## Returns the distance in pixels, as if the arrow is seen from the side.
func drag(mouse: Vector2) -> float:
	var moved := mouse - _last_mouse
	_last_mouse = mouse
	return moved.dot(_along)
