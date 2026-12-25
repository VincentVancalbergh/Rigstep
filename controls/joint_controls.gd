class_name JointControls
extends PanelContainer
## The panel in the corner that moves and turns the selected joint.
##
## The arrows and rings are seen from the same side as the model.

signal drag_started
## Dragged along a direction, by a distance in pixels.
signal moved(axis: Vector3, pixels: float)
signal turned(axis: Vector3, angle: float)
signal drag_ended
signal position_entered(axis: int, value: float)

var _handle: DragHandle
var _shown_position := Vector3.INF

@onready var camera: Camera3D = %Camera
@onready var rings: RotationRings = %Rings
@onready var arrows: Node3D = %Arrows
@onready var fields: Array[SpinBox] = [%X, %Y, %Z]


func _ready() -> void:
	for field in fields:
		# So that keys work for the camera again.
		field.get_line_edit().text_submitted.connect(func(_text: String) -> void: field.get_line_edit().release_focus())


func is_dragging() -> bool:
	return _handle != null


## Chooses round steps that suit the height of the model.
func set_model_height(height: float) -> void:
	for field in fields:
		field.step = pow(10.0, floorf(log(maxf(height, 0.0001)) / log(10.0)) - 3.0)
	_shown_position = Vector3.INF


## Shows the state of a joint. Only its rotation can change when
## [param is_test_pose] is set.
func show_joint(joint_position: Vector3, directions: Basis, view: Basis, is_test_pose: bool) -> void:
	camera.transform = Transform3D(view, view.z * camera.position.length())
	rings.show_directions(directions, is_test_pose)
	arrows.visible = not is_test_pose
	for axis in 3:
		fields[axis].editable = not is_test_pose
		# Not while it stays the same, because that would undo what is typed.
		if joint_position != _shown_position:
			fields[axis].set_value_no_signal(joint_position[axis])
	_shown_position = joint_position


func _on_handle_grabbed(handle: DragHandle) -> void:
	# The click arrives one physics frame late, so the button may be up again.
	if Input.is_action_pressed("select"):
		_handle = handle
		drag_started.emit()


func _on_view_gui_input(event: InputEvent) -> void:
	if _handle == null:
		return
	if event is InputEventMouseMotion:
		var distance := _handle.drag(event.position)
		if _handle is MoveArrow:
			moved.emit(_handle.get_axis(), distance)
		else:
			turned.emit(_handle.get_axis(), distance)
	elif event.is_action_released("select"):
		_handle = null
		drag_ended.emit()


func _on_field_changed(value: float, axis: int) -> void:
	position_entered.emit(axis, value)
	# Shows where the joint really is, also when it could not move there.
	_shown_position = Vector3.INF
