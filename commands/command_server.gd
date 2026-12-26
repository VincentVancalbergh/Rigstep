class_name CommandServer
extends Node
## Takes commands from programs on this computer, over HTTP.
##
## Only for the bridge in [McpBridge], which knows the secret key. A command is
## posted to its own address, such as /take_picture, with its input as JSON.

signal running_changed(is_running: bool)
signal command_finished(command: String, result: Commands.Result)

const HOST := "127.0.0.1"
const MAX_REQUEST := 1 << 20
const MAX_SECONDS := 10.0
const REASONS := {200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 405: "Method Not Allowed", 413: "Content Too Large"}


## One request that is coming in.
class Request:
	var peer: StreamPeerTCP
	var data := PackedByteArray()
	var end := Time.get_ticks_msec() + int(MAX_SECONDS * 1000.0)


## The same for the window and the bridge. Only the tests use others.
static var port := 47613
static var settings_path := "user://ai_access.cfg"

@export var commands: Commands

var _server := TCPServer.new()
var _requests: Array[Request] = []
var _key := ""


func _process(_delta: float) -> void:
	while _server.is_connection_available():
		var request := Request.new()
		request.peer = _server.take_connection()
		_requests.append(request)
	for request: Request in _requests.duplicate():
		_receive(request)


## Returns false when the port is in use, for example by another window.
func start() -> bool:
	if _server.listen(port, HOST) != OK:
		return false
	running_changed.emit(true)
	return true


func stop() -> void:
	_server.stop()
	_requests.clear()
	running_changed.emit(false)


## Turns access on when the user had it on the last time.
func restore() -> void:
	if _load_settings().get_value("access", "enabled", false):
		start()


## Remembers for the next time whether access is on.
func remember(is_enabled: bool) -> void:
	_save_setting("enabled", is_enabled)


func is_running() -> bool:
	return _server.is_listening()


## Keeps other programs and other users of this computer out. It stays the same,
## because it becomes a part of the settings of the AI app.
func get_key() -> String:
	if _key.is_empty():
		_key = _load_settings().get_value("access", "key", "")
	if _key.is_empty():
		_key = Crypto.new().generate_random_bytes(24).hex_encode()
		_save_setting("key", _key)
	return _key


func _load_settings() -> ConfigFile:
	var settings := ConfigFile.new()
	settings.load(settings_path)
	return settings


func _save_setting(setting: String, value: Variant) -> void:
	var settings := _load_settings()
	settings.set_value("access", setting, value)
	settings.save(settings_path)


func _receive(request: Request) -> void:
	request.peer.poll()
	var available := request.peer.get_available_bytes()
	if available > 0:
		request.data.append_array(request.peer.get_data(available)[1])
	elif request.peer.get_status() != StreamPeerTCP.STATUS_CONNECTED or Time.get_ticks_msec() > request.end:
		_requests.erase(request)
		return
	if request.data.size() > MAX_REQUEST:
		_answer(request, 413)
		return
	var head_end := _find_head_end(request.data)
	if head_end < 0:
		return
	var lines := request.data.slice(0, head_end).get_string_from_utf8().split("\r\n")
	var headers := {}
	for line in lines.slice(1):
		headers[line.get_slice(":", 0).to_lower()] = line.substr(line.find(":") + 1).strip_edges()
	# Browsers always send an origin with a request like this, and no website
	# has any business here.
	if headers.has("origin"):
		_answer(request, 403)
	elif headers.get("authorization", "") != "Bearer " + get_key():
		_answer(request, 401)
	elif lines[0].get_slice(" ", 0) != "POST":
		_answer(request, 405)
	elif request.data.size() >= head_end + 4 + int(headers.get("content-length", "0")):
		_run(request, lines[0].get_slice(" ", 1).trim_prefix("/"), request.data.slice(head_end + 4))


func _find_head_end(data: PackedByteArray) -> int:
	var at := data.find(13)
	while at >= 0 and at + 3 < data.size():
		if data[at + 1] == 10 and data[at + 2] == 13 and data[at + 3] == 10:
			return at
		at = data.find(13, at + 1)
	return -1


func _run(request: Request, command: String, body: PackedByteArray) -> void:
	var arguments: Variant = JSON.parse_string(body.get_string_from_utf8())
	if arguments is not Dictionary:
		_answer(request, 400)
		return
	_requests.erase(request)
	var result := await commands.run(command, arguments)
	command_finished.emit(command, result)
	var file := Marshalls.raw_to_base64(result.picture) if result.picture else ""
	_answer(request, 200, {text = result.text.strip_edges(), is_error = result.is_error, picture = file})


func _answer(request: Request, status: int, answer := {}) -> void:
	_requests.erase(request)
	var body := JSON.stringify(answer).to_utf8_buffer()
	var head := "HTTP/1.1 %d %s\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % [status, REASONS[status], body.size()]
	request.peer.put_data(head.to_utf8_buffer() + body)
	request.peer.disconnect_from_host()
