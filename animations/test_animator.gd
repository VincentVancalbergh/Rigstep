class_name TestAnimator
extends Node
## Bends the rig like example animations, or like those in a file.

@export var rig: Rig

# The actor that showed the last pose or animation.
var _actor: TestActor
# The one with the animations of a file, or null.
var _from_file: TestActor

@onready var examples: Node = $Examples


## The example animations that fit the rig.
func get_animations() -> PackedStringArray:
	var animations := PackedStringArray()
	for actor in _get_fitting_examples():
		animations.append_array(actor.get_animations())
	return animations


## The example poses that fit the rig.
func get_poses() -> PackedStringArray:
	var poses := PackedStringArray()
	for actor in _get_fitting_examples():
		poses.append_array(actor.get_poses())
	return poses


## The animations of the file that was loaded last, when they fit the rig.
func get_file_animations() -> PackedStringArray:
	return _from_file.get_animations() if _from_file and _from_file.fits(rig) else PackedStringArray()


## Loads the animations of a file. Returns what is wrong, or an empty text.
func load_file(path: String, scene: Node = null) -> String:
	if scene == null:
		scene = Model.read_skeleton_file(path)
	if scene == null:
		return "it cannot be read"
	var actor := _create_actor(scene)
	if actor == null:
		return "it has no animation of a skeleton"
	actor.name = "FromFile"
	add_child(actor)
	if not actor.fits(rig):
		actor.free()
		return "its bones have other names than those here"
	# The name of an example always means the example.
	var examples_here := get_animations()
	for library_name in actor.player.get_animation_library_list():
		var library := actor.player.get_animation_library(library_name)
		for animation in library.get_animation_list():
			# Blender puts the name of the skeleton in front.
			var short := animation.get_slice("|", animation.get_slice_count("|") - 1)
			if short in examples_here:
				short += " (file)"
			if short != animation and not library.has_animation(short):
				library.rename_animation(animation, short)
	forget_file()
	_from_file = actor
	return ""


func forget_file() -> void:
	if _from_file:
		if _actor == _from_file:
			_actor = null
		_from_file.free()
		_from_file = null


func show_pose(pose: String) -> void:
	for actor in _get_fitting_examples():
		if pose in actor.get_poses():
			_use(actor)
			actor.show_pose(rig, pose)
			return


func show_moment(animation: String, time: float) -> void:
	_use(_find_actor(animation))
	_actor.show_moment(rig, animation, time)


func play(animation: String) -> void:
	_use(_find_actor(animation))
	_actor.play(rig, animation)


func pause() -> void:
	if _actor:
		_actor.player.pause()


## Forgets the last animation.
func stop() -> void:
	_use(null)


func is_playing() -> bool:
	return _actor != null and _actor.player.is_playing()


## The animation that is playing or paused, or an empty text.
func get_animation() -> String:
	return _actor.animation if _actor else ""


func get_time() -> float:
	return _actor.player.current_animation_position


func get_length() -> float:
	return _actor.player.current_animation_length


func get_length_of(animation: String) -> float:
	return _find_actor(animation).player.get_animation(animation).length


func _use(actor: TestActor) -> void:
	if _actor and _actor != actor:
		_actor.stop()
	_actor = actor


func _get_fitting_examples() -> Array[TestActor]:
	var fitting: Array[TestActor] = []
	for actor: TestActor in examples.get_children():
		if rig.is_created() and actor.fits(rig):
			fitting.append(actor)
	return fitting


func _find_actor(animation: String) -> TestActor:
	if animation in get_file_animations():
		return _from_file
	for actor in _get_fitting_examples():
		if animation in actor.get_animations():
			return actor
	return null


# Returns null when nothing in the scene animates a skeleton. The scene is freed
# or becomes a part of the actor.
func _create_actor(scene: Node) -> TestActor:
	var skeletons := scene.find_children("*", "Skeleton3D", true, false)
	for player: AnimationPlayer in scene.find_children("*", "AnimationPlayer", true, false):
		for skeleton: Skeleton3D in skeletons:
			if not _is_animated(player, skeleton):
				continue
			for mesh: Node in scene.find_children("*", "ImporterMeshInstance3D", true, false) + scene.find_children("*", "MeshInstance3D", true, false):
				mesh.queue_free()
			var actor := TestActor.new()
			actor.add_child(scene)
			actor.skeleton = skeleton
			actor.player = player
			actor.hide()
			return actor
	scene.free()
	return null


func _is_animated(player: AnimationPlayer, skeleton: Skeleton3D) -> bool:
	var root := player.get_node(player.root_node)
	for animation in player.get_animation_list():
		var tracks := player.get_animation(animation)
		for track in tracks.get_track_count():
			if tracks.track_get_type(track) == Animation.TYPE_ROTATION_3D and root.get_node_or_null(NodePath(tracks.track_get_path(track).get_concatenated_names())) == skeleton:
				return true
	return false
