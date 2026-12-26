class_name ModelGrip
extends Node
## Moves a node with the controllers. One hand moves and turns it, two hands
## also make it larger or smaller.
##
## The hands do not have to touch the node, so a small model stays visible.

const MIN_SCALE := 0.02
const MAX_SCALE := 50.0
const GRIP := "grip_click"

@export var target: Node3D
@export var left_hand: XRController3D
@export var right_hand: XRController3D

# The hands that hold the node, and where they were in the last frame.
var _holding: Array[XRController3D] = []
var _before: Array[Transform3D] = []


func _ready() -> void:
	for hand: XRController3D in [left_hand, right_hand]:
		hand.button_pressed.connect(_on_button_pressed.bind(hand))
		hand.button_released.connect(_on_button_released.bind(hand))


func _process(_delta: float) -> void:
	var now: Array[Transform3D] = []
	for hand in _holding:
		now.append(hand.global_transform.orthonormalized())
	if now.size() == 1:
		target.global_transform = now[0] * _before[0].affine_inverse() * target.global_transform
	elif now.size() == 2:
		_move_with_two(now)
	_before = now


## Lets go, for example when the node is put back in its place.
func release() -> void:
	_holding.clear()
	_before.clear()


# The line between the hands decides. Turning a hand around that line does
# nothing.
func _move_with_two(now: Array[Transform3D]) -> void:
	var from := _before[1].origin - _before[0].origin
	var to := now[1].origin - now[0].origin
	if from.length() < 0.01 or to.length() < 0.01:
		return
	var old_scale := target.scale.x
	var growth := clampf(old_scale * to.length() / from.length(), MIN_SCALE, MAX_SCALE) / old_scale
	var turn := Basis(Quaternion(from.normalized(), to.normalized())).scaled(Vector3.ONE * growth)
	var old_middle := (_before[0].origin + _before[1].origin) / 2.0
	var middle := (now[0].origin + now[1].origin) / 2.0
	target.global_transform = Transform3D(turn, middle - turn * old_middle) * target.global_transform


func _on_button_pressed(button: String, hand: XRController3D) -> void:
	if button == GRIP and not _holding.has(hand):
		_holding.append(hand)
		_before.append(hand.global_transform.orthonormalized())


func _on_button_released(button: String, hand: XRController3D) -> void:
	var index := _holding.find(hand)
	if button == GRIP and index >= 0:
		_holding.remove_at(index)
		_before.remove_at(index)
