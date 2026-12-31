class_name HeadsetPage
extends Control
## The web page that a [HeadsetServer] offers. It gets the model from the
## computer and shows it, in the room of the user when they want that.

var _request: HTTPRequest

@onready var model: Model = $Model


func _ready() -> void:
	var arguments := OS.get_cmdline_user_args()
	var first := arguments.find(VrView.ARGUMENT) + 1
	_load(arguments[first], arguments[first + 1].to_float())


func _process(_delta: float) -> void:
	if _request and _request.get_body_size() > 0:
		%Progress.text = "Getting the model from your computer: %d%%" % (100 * _request.get_downloaded_bytes() / _request.get_body_size())


# The model is next to the page.
func _load(address: String, angle: float) -> void:
	_request = HTTPRequest.new()
	add_child(_request)
	_request.request(JavaScriptBridge.eval("new URL(%s, location.href).href" % JSON.stringify(address)))
	var answer: Array = await _request.request_completed
	_request.queue_free()
	_request = null
	if answer[0] != HTTPRequest.RESULT_SUCCESS or answer[1] != 200:
		%Progress.text = "Rigstep on your computer does not answer. Keep its window for VR open, and load this page again."
		return
	if model.show_scene(Model.read_buffer(answer[3])) != OK:
		%Progress.text = "This browser could not open the model."
		return
	model.turn(angle)
	%Progress.text = "This browser cannot show VR. Open this page in the browser of your headset."
	WebVr.ask_browser(WebVr.ROOM, _offer.bind(%ShowInRoom))
	WebVr.ask_browser(WebVr.VR, _offer.bind(%ShowInVr))


func _offer(button: Button) -> void:
	button.show()
	%Progress.text = "The model is ready. You can close the window on your computer."


func _on_start_pressed(mode: String) -> void:
	var vr: WebVr = load("res://vr/web_vr.tscn").instantiate()
	add_child(vr)
	vr.start(model, mode)
	var problem: String = await vr.ended
	if problem:
		%Progress.text = "VR could not start. " + problem
