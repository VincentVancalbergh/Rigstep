class_name VrView
extends Node3D
## Shows a model in a VR headset, at its real size.
##
## This runs in a copy of the app of its own, because Godot can only turn VR on
## while it starts.

## Starts this view instead of the normal window. The path of the model and the
## angle around Y in radians follow it.
const ARGUMENT := "--vr"
## Where the feet of the model are: in front of the user, on the floor.
const PLACE := Vector3(0, 0, -1.5)
## Models outside these heights, in metres, are not made at real size. They
## start at the height of a person.
const MIN_HEIGHT := 0.3
const MAX_HEIGHT := 4.0
const PERSON_HEIGHT := 1.75

var _start: Transform3D

@onready var model: Model = %Model
@onready var grip: ModelGrip = $ModelGrip


## Opens a copy of the app in VR. Returns false when that fails.
static func open(path: String, angle: float) -> bool:
	# Godot advises the Mobile renderer, which is faster in a headset.
	return OS.create_instance(["--xr-mode", "on", "--rendering-method", "mobile", "--", ARGUMENT, path, str(angle)]) >= 0


func _ready() -> void:
	get_window().title = "Rigstep - VR"
	var arguments := OS.get_cmdline_user_args()
	var first := arguments.find(ARGUMENT) + 1
	if first > 0 and arguments.size() >= first + 2:
		show_model(arguments[first], arguments[first + 1].to_float())
	_start_headset()


## Loads a model and puts it in front of the user.
func show_model(path: String, angle: float) -> void:
	var error := model.load_file(path)
	if error != OK:
		_show_message("Could not open %s: %s." % [path.get_file(), error_string(error)])
		return
	model.turn(angle)
	var bounds := model.get_bounds()
	var size := bounds.size.y
	var is_real := size >= MIN_HEIGHT and size <= MAX_HEIGHT
	var growth := 1.0 if is_real else PERSON_HEIGHT / maxf(size, 0.0001)
	var feet := bounds.get_center() - Vector3(0, size / 2.0, 0)
	_start = Transform3D(Basis.from_scale(Vector3.ONE * growth), PLACE - feet * growth)
	put_back()


func put_back() -> void:
	grip.release()
	model.transform = _start


func _start_headset() -> void:
	var headset := XRServer.find_interface("OpenXR") as OpenXRInterface
	if headset == null or not headset.is_initialized():
		_show_message("Rigstep could not find a VR headset.\n\nConnect the headset, start its software on this computer (such as Meta Quest Link or SteamVR), close this window and press Open in VR again.\n\nWith SteamVR, choose it as the OpenXR runtime in the settings of SteamVR first.")
		return
	# The headset has its own rhythm, so the window must not slow it down.
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	get_viewport().msaa_3d = Viewport.MSAA_4X
	get_viewport().use_xr = true
	headset.instance_exiting.connect(get_tree().quit)


func _show_message(text: String) -> void:
	%Message.text = text
	%MessagePanel.show()
	%Help.hide()


func _on_hand_button_pressed(button: String) -> void:
	if button == "ax_button":
		put_back()
	elif button == "by_button":
		%Help.visible = not %Help.visible
