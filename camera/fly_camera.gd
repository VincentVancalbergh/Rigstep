class_name FlyCamera
extends Camera3D
## Moves like the viewport camera of a game editor.

@export var fly_speed := 2.0
@export var fast_multiplier := 3.0
@export var look_sensitivity := 0.003

## Distance to the point the camera orbits around, straight ahead.
var focus_distance := 3.0


func _process(delta: float) -> void:
	if not is_flying():
		return
	var move := Input.get_vector("fly_left", "fly_right", "fly_forward", "fly_back")
	var direction := basis * Vector3(move.x, 0, move.y)
	direction.y += Input.get_axis("fly_down", "fly_up")
	var speed := fly_speed
	if Input.is_action_pressed("fly_fast"):
		speed *= fast_multiplier
	position += direction * speed * delta


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("fly"):
		get_viewport().gui_release_focus()
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event.is_action_released("fly"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event.is_action_pressed("zoom_in"):
		_scroll(1.0)
	elif event.is_action_pressed("zoom_out"):
		_scroll(-1.0)
	elif event is InputEventMouseMotion:
		_mouse_moved(event.relative)


func is_flying() -> bool:
	return Input.mouse_mode == Input.MOUSE_MODE_CAPTURED


## Puts the camera in front of [param point], far enough to see [param size].
func focus_on(point: Vector3, size: float) -> void:
	focus_distance = maxf(size, 0.05) / tan(deg_to_rad(fov / 2.0))
	position = point + basis.z * focus_distance


## Turns to look level at the model, where an angle of 0 is from the front.
func look_from(angle: float) -> void:
	rotation = Vector3(0, angle, 0)


func _mouse_moved(relative: Vector2) -> void:
	if is_flying():
		_turn(relative)
	elif Input.is_action_pressed("pan"):
		var step := focus_distance * 0.0015
		position += basis * Vector3(-relative.x, relative.y, 0) * step
	elif Input.is_action_pressed("orbit"):
		var focus := position - basis.z * focus_distance
		_turn(relative)
		position = focus + basis.z * focus_distance


func _turn(relative: Vector2) -> void:
	rotation.y -= relative.x * look_sensitivity
	rotation.x = clampf(rotation.x - relative.y * look_sensitivity, -PI / 2, PI / 2)


func _scroll(direction: float) -> void:
	if is_flying():
		fly_speed = clampf(fly_speed * pow(1.2, direction), 0.05, 100.0)
	else:
		position -= basis.z * direction * focus_distance * 0.1
