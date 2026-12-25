class_name Joint
extends Area3D
## A handle the user can grab to move one joint of the rig.

signal grabbed(joint: Joint)

@export var selected_material: Material

var bone := -1
## Distance to the nearest other joint.
var spacing := 0.0
var selected := false:
	set(value):
		selected = value
		ball.material_override = selected_material if selected else _normal_material

@onready var ball: MeshInstance3D = $Ball
@onready var bone_mesh: MeshInstance3D = $Bone
@onready var collision: CollisionShape3D = $CollisionShape3D
@onready var _normal_material: Material = ball.material_override


func set_radius(radius: float) -> void:
	ball.scale = Vector3.ONE * radius
	# A little larger than it looks, so small joints are easy to grab.
	(collision.shape as SphereShape3D).radius = radius * 1.5


## Draws the bone that runs from [param parent_position] to this joint.
func draw_bone_from(parent_position: Vector3) -> void:
	var to_parent := parent_position - position
	var length := to_parent.length()
	bone_mesh.visible = length > 0.0001
	if not bone_mesh.visible:
		return
	var width := ball.scale.x * 0.6
	var up := -to_parent / length
	bone_mesh.position = to_parent / 2.0
	bone_mesh.basis = Basis(Quaternion(Vector3.UP, up)).scaled_local(Vector3(width, length, width))


func _on_input_event(_camera: Node, event: InputEvent, _position: Vector3, _normal: Vector3, _shape: int) -> void:
	if event.is_action_pressed("select") and not Input.is_action_pressed("orbit"):
		grabbed.emit(self)
