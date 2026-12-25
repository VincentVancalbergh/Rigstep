class_name RotationRings
extends Node3D
## One ring to roll the bone of a joint, and two more to turn it in any direction.

signal grabbed(ring: RotationRing)

@onready var roll: RotationRing = $Roll
@onready var turn_x: RotationRing = $TurnX
@onready var turn_z: RotationRing = $TurnZ


## Turns the rings along with a bone. The bone runs along the Y axis of
## [param directions], and the dot on the roll ring marks its X axis.
func show_directions(directions: Basis, free: bool) -> void:
	basis = directions
	turn_x.visible = free
	turn_z.visible = free


func _on_ring_grabbed(ring: RotationRing) -> void:
	grabbed.emit(ring)
