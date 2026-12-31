class_name VrDialog
extends AcceptDialog
## Lets the user choose how to look at the model in VR: through the software of
## a headset on this computer, or in the browser of the headset itself.

## The user chose the software on this computer. False when it did not start.
signal opened(is_open: bool)

# Every square of the QR code gets the same whole number of pixels.
const SQUARE := 6

var _path := ""
var _angle := 0.0

@onready var server: HeadsetServer = $HeadsetServer


func offer(path: String, angle: float) -> void:
	_path = path
	_angle = angle
	%ShowRoom.set_pressed_no_signal(VrView.get_room_choice() == true)
	%RoomHelp.visible = %ShowRoom.button_pressed
	_show_page(false)
	%Start.disabled = not HeadsetServer.is_available()
	%Progress.text = "" if HeadsetServer.is_available() else "This copy of Rigstep was built without the page for the headset."
	popup_centered()


func _show_page(is_shown: bool) -> void:
	%Start.visible = not is_shown
	%Page.visible = is_shown
	# The code needs the room.
	%Computer.visible = not is_shown
	%Separator.visible = not is_shown
	reset_size()
	move_to_center()


func _on_show_room_toggled(is_shown: bool) -> void:
	VrView.save_room_choice(is_shown)
	%RoomHelp.visible = is_shown
	reset_size()


func _on_open_pressed() -> void:
	hide()
	opened.emit(VrView.open(_path, _angle))


func _on_start_pressed() -> void:
	%Start.disabled = true
	%Progress.text = "Preparing the model..."
	# A glTF file with separate pictures takes a while.
	var result: Array[PackedByteArray] = [PackedByteArray()]
	var task := WorkerThreadPool.add_task(func() -> void: result[0] = Model.read_as_glb(_path))
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	%Start.disabled = false
	if not visible:
		return
	var addresses := HeadsetServer.find_addresses()
	if result[0].is_empty():
		%Progress.text = "Could not read the model."
	elif addresses.is_empty():
		%Progress.text = "This computer is not connected to a network."
	elif server.start(result[0], _angle) != OK:
		%Progress.text = "Could not start the web server."
	else:
		%Network.clear()
		for address in addresses:
			%Network.add_item(address)
		%NetworkRow.visible = addresses.size() > 1
		_show_address(addresses[0])
		%Progress.text = "Waiting for the headset..."
		_show_page(true)


func _show_address(address: String) -> void:
	var url := server.get_url(address)
	%Address.text = url
	var image := QrCode.create_image(url)
	image.resize(image.get_width() * SQUARE, image.get_height() * SQUARE, Image.INTERPOLATE_NEAREST)
	%Code.texture = ImageTexture.create_from_image(image)


func _on_network_selected(index: int) -> void:
	_show_address(%Network.get_item_text(index))


func _on_page_opened() -> void:
	%Progress.text = "The headset opened the page and is getting the model..."


func _on_model_sent() -> void:
	%Progress.text = "The headset has the model. You can close this window."


# The page is only there while the user can see its address.
func _on_visibility_changed() -> void:
	if not visible and is_node_ready():
		server.stop()
