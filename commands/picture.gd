class_name Picture
extends SubViewport
## Takes pictures of the model for other programs, without moving the camera of
## the user.
##
## The pictures have no perspective. Their size is fixed, so a place in one of
## them always has the same numbers.

## The layer of the joints and bones. The grid is on a third one.
const SKELETON_LAYER := 2
const DIRECTIONS := {
	front = Vector3.BACK, back = Vector3.FORWARD, left = Vector3.RIGHT, right = Vector3.LEFT,
	front_left = Vector3(1, 0, 1), front_right = Vector3(-1, 0, 1), top = Vector3.UP, bottom = Vector3.DOWN,
}

@onready var camera: Camera3D = $Camera3D


## Looks at [param center] from one of [constant DIRECTIONS].
func aim(view: String, center: Vector3, model_size: float, zoom: float) -> void:
	var direction: Vector3 = DIRECTIONS[view].normalized()
	camera.size = model_size * 1.08 / zoom
	camera.near = model_size * 0.01
	camera.far = model_size * 6.0
	var up := Vector3.UP if absf(direction.y) < 0.5 else Vector3.FORWARD * direction.y
	camera.look_at_from_position(center + direction * model_size * 3.0, center, up)
	camera.force_update_transform()


## Returns the picture as a JPEG file, or nothing without a graphics card.
func take(show_skeleton: bool, pixels := 1000) -> PackedByteArray:
	if DisplayServer.get_name() == "headless":
		return []
	camera.set_cull_mask_value(SKELETON_LAYER, show_skeleton)
	render_target_update_mode = SubViewport.UPDATE_ONCE
	# This also works while the window is minimized.
	RenderingServer.force_draw(false)
	var image := get_texture().get_image()
	if pixels != size.x:
		image.resize(pixels, pixels, Image.INTERPOLATE_LANCZOS)
	return image.save_jpg_to_buffer(0.9)


func get_point(place: Vector3) -> Vector2:
	return camera.unproject_position(place)
