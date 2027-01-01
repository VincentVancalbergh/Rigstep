class_name TestBar
extends PanelContainer
## Example poses and animations to try the weights with.

signal pose_picked(pose: String)
signal animation_picked(animation: String)
signal file_wanted
signal play_toggled(playing: bool)
signal time_drag_started
signal time_changed(seconds: float)
signal time_drag_ended

var _is_dragging_time := false


func _ready() -> void:
	%Pose.get_popup().index_pressed.connect(func(i: int) -> void: pose_picked.emit(%Pose.get_popup().get_item_text(i)))
	%Animation.get_popup().index_pressed.connect(_on_animation_pressed)


## Fills the lists with what fits the skeleton.
func show_examples(animator: TestAnimator) -> void:
	var poses: PopupMenu = %Pose.get_popup()
	poses.clear()
	for pose in animator.get_poses():
		poses.add_item(pose)
	%Pose.visible = poses.item_count > 0
	var animations: PopupMenu = %Animation.get_popup()
	animations.clear()
	animations.add_item("From a File...")
	for names: PackedStringArray in [animator.get_file_animations(), animator.get_animations()]:
		if names:
			animations.add_separator()
		for animation in names:
			animations.add_item(animation)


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


func _on_animation_pressed(i: int) -> void:
	if i == 0:
		file_wanted.emit()
	else:
		animation_picked.emit(%Animation.get_popup().get_item_text(i))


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
