class_name TestBar
extends PanelContainer
## Example poses and animations to try the weights with.

signal pose_picked(pose: String)
signal animation_picked(animation: String)
signal play_toggled(playing: bool)
signal time_drag_started
signal time_changed(seconds: float)
signal time_drag_ended

var _is_dragging_time := false


## Fills the lists with what the animator offers.
func show_examples(animator: TestAnimator) -> void:
	for pose in animator.get_poses():
		%Pose.get_popup().add_item(pose)
	for animation in animator.get_animations():
		%Animation.get_popup().add_item(animation)
	%Pose.get_popup().index_pressed.connect(func(i: int) -> void: pose_picked.emit(%Pose.get_popup().get_item_text(i)))
	%Animation.get_popup().index_pressed.connect(func(i: int) -> void: animation_picked.emit(%Animation.get_popup().get_item_text(i)))


## Examples need the arms and legs of a person.
func set_usable(usable: bool) -> void:
	%Examples.visible = usable
	%NotUsable.visible = not usable


## Shows what the animator does now.
func show_state(animator: TestAnimator) -> void:
	var animation := animator.get_animation()
	%Player.visible = animation != ""
	if animation == "":
		return
	%Name.text = animation
	%Play.set_pressed_no_signal(animator.is_playing())
	%Play.text = "Pause" if animator.is_playing() else "Play"
	if not _is_dragging_time:
		%Time.max_value = animator.get_length()
		%Time.set_value_no_signal(animator.get_time())


func is_dragging() -> bool:
	return _is_dragging_time


func _on_play_toggled(playing: bool) -> void:
	play_toggled.emit(playing)


func _on_time_drag_started() -> void:
	_is_dragging_time = true
	time_drag_started.emit()


func _on_time_value_changed(seconds: float) -> void:
	# A click next to the handle also starts a drag, so this is always in one.
	if _is_dragging_time:
		time_changed.emit(seconds)


func _on_time_drag_ended(_has_changed: bool) -> void:
	_is_dragging_time = false
	time_drag_ended.emit()
