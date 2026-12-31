extends SceneTree
## Checks the VR view without a headset:
## godot --headless --path . -s tests/test_vr.gd

const MODEL := "res://tests/character.glb"
const QR_CODE := "9c04583d59a609a1bf44db6e5070b6f70178c00f0da6f5a566bdde1aad8ec0b9"

var _failures := 0


func _initialize() -> void:
	var view: VrView = load("res://vr/vr_view.tscn").instantiate()
	root.add_child(view)
	await process_frame
	_check(view.get_node("%MessagePanel").visible and not root.use_xr, "without a headset, the window tells what to do")

	view.show_model(MODEL, 0.0)
	var bounds := view.model.transform * view.model.get_bounds()
	_check(view.model.scale.is_equal_approx(Vector3.ONE), "a model starts at its real size")
	_check(absf(bounds.position.y) < 0.001 and absf(bounds.get_center().x) < 0.001, "it stands on the floor, in front of the user")
	view.show_model(MODEL, PI / 2.0)
	var turned := view.model.transform * view.model.get_bounds()
	_check(turned.size.z > turned.size.x, "it faces the same way as in the other window")

	view.show_model(MODEL, 0.0)
	var start := view.model.transform
	var left: XRController3D = view.get_node("Origin/LeftHand")
	var right: XRController3D = view.get_node("Origin/RightHand")
	left.position = Vector3(-0.2, 1, -0.3)
	right.position = Vector3(0.2, 1, -0.3)

	right.button_pressed.emit("grip_click")
	var in_hand := right.transform.affine_inverse() * view.model.transform
	right.transform = Transform3D(Basis(Vector3.UP, 0.5), Vector3(0.4, 1.3, -0.5))
	await process_frame
	await process_frame
	_check((right.transform.affine_inverse() * view.model.transform).is_equal_approx(in_hand), "one hand moves and turns the model")
	right.button_released.emit("grip_click")
	var dropped := view.model.transform
	right.position = Vector3(0.2, 1, -0.3)
	await process_frame
	await process_frame
	_check(view.model.transform.is_equal_approx(dropped), "it stays where it is let go")

	left.button_pressed.emit("ax_button")
	_check(view.model.transform.is_equal_approx(start), "a button puts it back")

	left.button_pressed.emit("grip_click")
	right.button_pressed.emit("grip_click")
	var held := view.model.transform.affine_inverse() * left.position
	left.position.x = -0.4
	right.position.x = 0.4
	await process_frame
	await process_frame
	_check(is_equal_approx(view.model.scale.x, 2.0), "two hands make it larger")
	_check((view.model.transform * held).is_equal_approx(left.position), "the hands keep hold of the same place")
	right.button_released.emit("grip_click")
	left.position.y += 0.1
	await process_frame
	await process_frame
	_check(is_equal_approx(view.model.scale.x, 2.0) and (view.model.transform * held).is_equal_approx(left.position), "letting one hand go does not make it jump")
	left.button_released.emit("grip_click")

	view.show_room(true)
	_check(view.environment.background_mode == Environment.BG_COLOR and view.environment.background_color == VrView.KEY_COLOR, "without blending, the room is a color that can be replaced")
	_check(not view.get_node("Grid").visible and not root.transparent_bg, "the grid does not cover the room")
	view.show_room(false)
	_check(view.environment.background_mode == Environment.BG_SKY and view.get_node("Grid").visible, "the room can be hidden again")

	view.show_model("res://no_such_file.glb", 0.0)
	_check((view.get_node("%Message") as Label).text.contains("Could not open"), "a missing file is reported")

	var copy: VrView = load("res://vr/vr_view.tscn").instantiate()
	root.add_child(copy)
	view.show_model(MODEL, PI / 2.0)
	copy.show_copy(view.model)
	_check(copy.model.transform.is_equal_approx(view.model.transform) and copy.model.get_bounds().is_equal_approx(view.model.get_bounds()), "a copy of a model stands in the same place")
	copy.free()
	view.free()

	# This picture was the same as that of another program for the same text.
	var code := QrCode.create_image("https://192.168.1.20:47614/abcdef/")
	_check(code.get_size() == Vector2i(37, 37) and code.get_data().hex_encode().sha256_text() == QR_CODE, "a web address becomes the right QR code")
	_check(QrCode.create_image("x".repeat(QrCode.MAX_LENGTH + 1)) == null, "a text that does not fit gives no QR code")
	var longest := "https://192.168.100.200:%d/abcdef/" % HeadsetServer.FIRST_PORT
	_check(longest.length() <= QrCode.MAX_LENGTH, "every address of the web server fits")
	_check(HeadsetServer.find_addresses().size() == 0 or HeadsetServer.find_addresses()[0].get_slice_count(".") == 4, "the address of this computer can be typed")
	_check(Model.read_as_glb(MODEL) == FileAccess.get_file_as_bytes(MODEL), "a headset gets a GLB file as it is")
	print("FAILED: %d" % _failures if _failures else "All tests passed.")
	quit(1 if _failures else 0)


func _check(is_ok: bool, what: String) -> void:
	print("%s  %s" % ["ok  " if is_ok else "FAIL", what])
	_failures += int(not is_ok)
