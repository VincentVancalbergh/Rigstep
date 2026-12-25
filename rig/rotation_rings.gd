class_name RotationRings
extends Node3D
## The rings around the selected joint: one to roll its bone, and two more to
## turn it in any direction.

signal grabbed(ring: RotationRing)

@onready var roll: RotationRing = $Roll
@onready var turn_x: RotationRing = $TurnX
@onready var turn_z: RotationRing = $TurnZ


## Puts the rings around a joint. The bone runs along the Y axis of
## [param directions], and the dot on the roll ring marks its X axis.
func place(center: Vector3, directions: Basis, radius: float, free: bool) -> void:
	transform = Transform3D(directions.scaled_local(Vector3.ONE * radius), center)
	turn_x.visible = free
	turn_z.visible = free
	show()


func _on_ring_grabbed(ring: RotationRing) -> void:
	grabbed.emit(ring)
