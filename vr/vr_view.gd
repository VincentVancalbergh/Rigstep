class_name VrView
extends Node3D
## Shows a model in a VR headset, at its real size.
##
## On a computer this runs in a copy of the app of its own, because Godot can
## only turn OpenXR on while it starts. In a web page it is part of [WebVr].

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
const ROOM_HELP := "Press a stick: show your room or the grid\n"
## Behind the model when the room is shown but the headset cannot blend. The
## software of the headset can replace this color with its cameras.
const KEY_COLOR := Color(0, 1, 0)
const SETTINGS := "user://vr.cfg"
## Large enough to see what happens in the headset, without covering the work.
const WINDOW_SIZE := Vector2i(480, 300)

var _start: Transform3D
var _shows_room := false

@onready var model: Model = %Model
@onready var grip: ModelGrip = $ModelGrip
@onready var environment: Environment = $WorldEnvironment.environment


## Opens a copy of the app in VR. Returns false when that fails.
static func open(path: String, angle: float) -> bool:
	# Godot advises the Mobile renderer, which is faster in a headset.
	return OS.create_instance(["--xr-mode", "on", "--rendering-method", "mobile", "--", ARGUMENT, path, str(angle)]) >= 0


## What the user chose last, or null when that never happened.
static func get_room_choice() -> Variant:
	var settings := ConfigFile.new()
	settings.load(SETTINGS)
	return settings.get_value("view", "room") if settings.has_section_key("view", "room") else null


static func save_room_choice(is_shown: bool) -> void:
	var settings := ConfigFile.new()
	settings.set_value("view", "room", is_shown)
	settings.save(SETTINGS)


static func _find_headset() -> XRInterface:
	return XRServer.find_interface("WebXR" if Browser.is_used() else "OpenXR")


func _ready() -> void:
	if Browser.is_used():
		return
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
	_place()


## Shows the same as another model, without reading its file again.
func show_copy(other: Model) -> void:
	model.show_copy(other)
	_place()


func _place() -> void:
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


## Shows the room of the user around the model, instead of a floor and a sky.
func show_room(is_shown: bool) -> void:
	_shows_room = is_shown
	var headset := _find_headset()
	var can_blend := _can_blend(headset)
	if can_blend:
		headset.environment_blend_mode = XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND if is_shown else XRInterface.XR_ENV_BLEND_MODE_OPAQUE
	get_viewport().transparent_bg = is_shown and can_blend
	# The sky still lights the model when it is not drawn.
	environment.background_mode = Environment.BG_COLOR if is_shown else Environment.BG_SKY
	environment.background_color = Color.TRANSPARENT if can_blend else KEY_COLOR
	$Grid.visible = not is_shown


func is_showing_room() -> bool:
	return _shows_room


func _can_blend(headset: XRInterface) -> bool:
	return headset != null and headset.is_initialized() and XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND in headset.get_supported_environment_blend_modes()


# Without a choice of the user, the room is only shown when that needs no
# settings outside Rigstep.
func _restore_room(headset: XRInterface) -> void:
	var choice: Variant = get_room_choice()
	show_room(_can_blend(headset) if choice == null else choice)


func _move_window_to_corner() -> void:
	var window := get_window()
	var screen := DisplayServer.screen_get_usable_rect(window.current_screen)
	window.size = WINDOW_SIZE
	window.position = screen.end - WINDOW_SIZE - Vector2i(20, 20)


func _start_headset() -> void:
	var headset := _find_headset()
	if headset == null or not headset.is_initialized():
		_show_message("Rigstep could not find a VR headset.\n\nConnect the headset, start its software on this computer (such as Meta Quest Link or SteamVR), close this window and press Open in VR again.\n\nWith SteamVR, choose it as the OpenXR runtime in the settings of SteamVR first.")
		return
	# The headset has its own rhythm, so the window must not slow it down.
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	get_viewport().msaa_3d = Viewport.MSAA_4X
	get_viewport().use_xr = true
	_restore_room(headset)
	_move_window_to_corner()
	# By name, because the browser version of Godot does not know this signal.
	headset.connect("instance_exiting", get_tree().quit)


## Starts drawing for the headset in a browser.
func enter_browser() -> void:
	get_viewport().msaa_3d = Viewport.MSAA_4X
	get_viewport().use_xr = true
	$UI.hide()
	show_room(_can_blend(_find_headset()))
	if not _shows_room:
		%Help.text = %Help.text.replace(ROOM_HELP, "")


func _show_message(text: String) -> void:
	%Message.text = text
	%MessagePanel.show()
	%Help.hide()


func _on_hand_button_pressed(button: String) -> void:
	if button == "ax_button":
		put_back()
	elif button == "by_button":
		%Help.visible = not %Help.visible
	elif button == "primary_click":
		show_room(not _shows_room)
		save_room_choice(_shows_room)
	elif button == "thumbstick_click" and _can_blend(_find_headset()):
		# In a browser, the user chose this kind of VR on the page.
		show_room(not _shows_room)
