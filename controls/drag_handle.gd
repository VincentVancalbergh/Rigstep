class_name DragHandle
extends Area3D
## A part of the joint controls that lights up under the mouse and can be
## dragged.

signal grabbed(handle: DragHandle)

@export var material: Material
@export var hovered_material: Material
## The parts that light up.
@export var meshes: Array[MeshInstance3D]


func _ready() -> void:
	_show_material(material)


## The direction that dragging moves along or turns around.
func get_axis() -> Vector3:
	return global_basis.y.normalized()


func start_drag(_camera: Camera3D, _mouse: Vector2) -> void:
	pass


## Returns how far the handle was dragged since the last call.
func drag(_mouse: Vector2) -> float:
	return 0.0


func _show_material(shown: Material) -> void:
	for mesh_instance in meshes:
		mesh_instance.material_override = shown


func _on_input_event(camera: Node, event: InputEvent, _position: Vector3, _normal: Vector3, _shape: int) -> void:
	if event.is_action_pressed("select"):
		start_drag(camera, event.position)
		grabbed.emit(self)


func _on_mouse_entered() -> void:
	_show_material(hovered_material)


func _on_mouse_exited() -> void:
	_show_material(material)
