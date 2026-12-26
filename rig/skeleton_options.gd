class_name SkeletonOptions
extends ConfirmationDialog
## Asks which skeleton to add.

enum Template { HUMANOID, QUADRUPED }

@export var humanoid: SkeletonProfile
@export var quadruped: SkeletonProfile


func _ready() -> void:
	_on_template_selected(%Template.selected)


func is_quadruped() -> bool:
	return %Template.selected == Template.QUADRUPED


func get_profile() -> SkeletonProfile:
	if not is_quadruped():
		return humanoid
	var profile := QuadrupedFit.resize_chain(quadruped, "Neck", int(%NeckBones.value))
	return QuadrupedFit.resize_chain(profile, "Tail", int(%TailBones.value))


## What finds the joints on the model.
func create_fit(mesh: MeshPoints) -> RefCounted:
	return QuadrupedFit.new(mesh) if is_quadruped() else HumanoidFit.new(mesh)


## True when the head is where Rigstep would look for the tail.
func is_reversed() -> bool:
	return is_quadruped() and %Reversed.button_pressed


## Fills in the dialog.
func choose(template: Template, neck_bones := 2, tail_bones := 4, reversed := false) -> void:
	%Template.select(template)
	_on_template_selected(template)
	%NeckBones.value = neck_bones
	%TailBones.value = tail_bones
	%Reversed.button_pressed = reversed


func _on_template_selected(template: int) -> void:
	%QuadrupedRows.visible = template == Template.QUADRUPED
	reset_size()
