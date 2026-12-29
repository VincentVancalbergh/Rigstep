class_name SkeletonOptions
extends ConfirmationDialog
## Asks which skeleton to add.

signal suggest_pressed

enum Template { HUMANOID, QUADRUPED }

const DEFAULT_TAIL_BONES := 4

@export var humanoid: SkeletonProfile
@export var quadruped: SkeletonProfile


func _ready() -> void:
	# Ollama does not take questions from web pages.
	%Suggest.visible = not Browser.is_used()
	_on_template_selected(%Template.selected)


func is_quadruped() -> bool:
	return %Template.selected == Template.QUADRUPED


func get_profile() -> SkeletonProfile:
	if not is_quadruped():
		return humanoid
	var profile := QuadrupedFit.resize_chain(quadruped, "Neck", int(%NeckBones.value))
	return QuadrupedFit.resize_chain(profile, "Tail", int(%TailBones.value))


## What finds the joints on the model.
func create_fit(mesh: MeshPoints, for_quadruped := is_quadruped()) -> RefCounted:
	return QuadrupedFit.new(mesh) if for_quadruped else HumanoidFit.new(mesh)


## True when the head is where Rigstep would look for the tail.
func is_reversed() -> bool:
	return is_quadruped() and %Reversed.button_pressed


## Fills in the dialog.
func choose(template: Template, neck_bones := 2, tail_bones := DEFAULT_TAIL_BONES, reversed := false) -> void:
	forget_suggestion()
	%Template.select(template)
	_on_template_selected(template)
	%NeckBones.value = neck_bones
	%TailBones.value = tail_bones
	%Reversed.button_pressed = reversed


## The loose parts that the user wants to give bones.
func get_parts() -> Array[LoosePart]:
	var parts: Array[LoosePart] = []
	if %Hair.button_pressed:
		parts.append(LoosePart.create_hair())
	# The skeleton of an animal has a tail of its own.
	if %Tail.button_pressed and not is_quadruped():
		parts.append(LoosePart.create_tail())
	# The cape first, because it can hang over the back of the skirt.
	if %Cape.button_pressed:
		parts.append(LoosePart.create_cape())
	if %Skirt.button_pressed:
		parts.append(LoosePart.create_skirt())
	return parts


## Call this for a new model.
func forget_suggestion() -> void:
	for part: CheckBox in [%Hair, %Tail, %Skirt, %Cape]:
		part.button_pressed = false
	_show_advice("")


func show_waiting() -> void:
	%Suggest.disabled = true
	_show_advice("Looking at the model... This takes about half a minute, and longer the first time.")


## Fills in what the suggestion says, or tells why there is none. Without one the
## user stopped waiting.
func show_suggestion(suggestion: Suggestion) -> void:
	%Suggest.disabled = false
	if suggestion == null or suggestion.problem:
		_show_advice(suggestion.problem if suggestion else "")
		return
	if suggestion.is_humanoid() or suggestion.is_quadruped():
		var template := Template.QUADRUPED if suggestion.is_quadruped() else Template.HUMANOID
		%Template.select(template)
		_on_template_selected(template)
	%TailBones.value = DEFAULT_TAIL_BONES if suggestion.has_tail else 0
	%Hair.button_pressed = suggestion.has_hair
	%Tail.button_pressed = suggestion.has_tail
	%Skirt.button_pressed = suggestion.has_skirt
	%Cape.button_pressed = suggestion.has_cape
	var text := suggestion.description
	if not suggestion.is_humanoid() and not suggestion.is_quadruped():
		text += "\nNo skeleton fits this well yet, because it seems to have %d arms and %d legs." % [suggestion.arms, suggestion.legs]
	if suggestion.has_wings:
		text += "\nIt has wings. Those need bones that are animated by hand, which Rigstep cannot add yet."
	_show_advice(text + "\nThis can be wrong, so check it before you go on.")


func _show_advice(text: String) -> void:
	%Advice.text = text
	%Advice.visible = not text.is_empty()
	# The label needs a moment to know how high it is.
	reset_size.call_deferred()


func _on_suggest_pressed() -> void:
	suggest_pressed.emit()


func _on_template_selected(template: int) -> void:
	%QuadrupedRows.visible = template == Template.QUADRUPED
	%Tail.visible = template != Template.QUADRUPED
	reset_size()
