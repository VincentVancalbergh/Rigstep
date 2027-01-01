class_name SkeletonOptions
extends ConfirmationDialog
## Asks which skeleton to add.

signal suggest_pressed
## Only in the browser version, which has its own way to pick files.
signal file_wanted

enum Template { HUMANOID, QUADRUPED, FILE }

const DEFAULT_TAIL_BONES := 4

@export var humanoid: SkeletonProfile
@export var quadruped: SkeletonProfile

var _file: FileSkeleton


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


## The skeleton from a file, or null for one of Rigstep itself.
func get_file() -> FileSkeleton:
	return _file if %Template.selected == Template.FILE else null


## Takes the skeleton from a file. Returns what is wrong, or an empty text.
func load_file(path: String) -> String:
	var scene := Model.read_skeleton_file(path)
	var file: FileSkeleton
	if scene:
		add_child(scene)
		file = FileSkeleton.create(scene)
		scene.free()
	# A file that does not work also replaces the one before it.
	_file = file
	if file == null:
		_on_template_selected(%Template.selected)
		%FileNote.text = "%s has no skeleton that Rigstep can read." % path.get_file()
		return "it has no skeleton that Rigstep can read"
	var text := "%s: %d bones. " % [path.get_file(), file.source.bone_names.size()]
	if file.is_person() or file.is_animal():
		text += "Rigstep knows these bones, so it looks for the joints on the model."
	else:
		text += "Rigstep does not know these bones, so the skeleton only gets the size of the model. Put the joints in place yourself."
	%FileNote.text = text
	_on_template_selected(%Template.selected)
	return ""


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
	# The skeleton of a file is complete.
	if get_file():
		return parts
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
	%FileRows.visible = template == Template.FILE
	%PartsLabel.visible = template != Template.FILE
	%Parts.visible = template != Template.FILE
	get_ok_button().disabled = template == Template.FILE and _file == null
	reset_size()


func _on_choose_file_pressed() -> void:
	if Browser.is_used():
		file_wanted.emit()
	else:
		%FileDialog.popup_centered_ratio()
