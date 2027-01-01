class_name McpBridge
extends Node
## Connects an AI app to the window of Rigstep.
##
## AI apps start this as a second copy of Rigstep without a window. They talk to
## it in the Model Context Protocol, with one JSON message per line on the
## standard input and output. It answers questions about the tools itself, so the
## AI app can start before Rigstep. The commands go to [CommandServer].

## Versions in which every request tells its version itself.
const MODERN: Array[String] = ["2026-07-28"]
## Versions that start with a handshake, the latest one first.
const LEGACY: Array[String] = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
const VERSION_KEY := "io.modelcontextprotocol/protocolVersion"
const SERVER_KEY := "io.modelcontextprotocol/serverInfo"
## How long the tools stay the same, in milliseconds.
const TOOLS_AGE := 3600000

const INSTRUCTIONS := """Rigstep gives a 3D character a skeleton and skin weights. The user has the app open and sees every change. Order of work: get_state, take_picture to see what the character is, add_skeleton, take_picture to check the joints, move_joint where needed, compute_weights, show_example for a person or test_pose for others, with take_picture to see how it bends, export_model.
Rigstep finds joints with its own geometry, usually within 2% of the height. Only correct what is clearly wrong in a picture, and look again after it. A place in a picture is less exact than a position from get_bones.
Before importing, adding a skeleton or replacing a file, ask the user when that throws away work. Tails, capes and skirts get chains with place_part, and hair with add_chain. Painting weights is done by the user in the app."""
const NOT_OPEN := "Rigstep does not answer. Ask the user to open Rigstep, press AI Access and turn it on. When it is on already, the key may be an old one: then the setup under AI Access has to be copied again."

var _key := ""
var _reader := Thread.new()


func _ready() -> void:
	var arguments := OS.get_cmdline_user_args()
	var at := arguments.find(Main.BRIDGE_ARGUMENT)
	if at < 0:
		return
	if at + 1 < arguments.size():
		_key = arguments[at + 1]
	_reader.start(_read_input)


# Runs on a thread, because reading waits for the other side.
func _read_input() -> void:
	# Only a pipe tells Windows when the input is over.
	if OS.get_name() == "Windows" and OS.get_stdin_type() != OS.STD_HANDLE_PIPE:
		printerr("Only an AI app can start Rigstep with %s." % Main.BRIDGE_ARGUMENT)
		_close.call_deferred()
		return
	var line := PackedByteArray()
	while true:
		# One byte at a time, because on Windows Godot does not tell how much of a
		# larger buffer was filled.
		var data := OS.read_buffer_from_stdin(1)
		if data.is_empty():
			break
		if data[0] == 10:
			_receive.call_deferred(line.get_string_from_utf8())
			line.clear()
		else:
			line.append(data[0])
	_close.call_deferred()


func _close() -> void:
	_reader.wait_to_finish()
	get_tree().quit()


func _receive(line: String) -> void:
	if line.strip_edges().is_empty():
		return
	var json := JSON.new()
	if json.parse(line) != OK:
		_send(_create_error(null, -32700, "This is not JSON."))
		return
	var answer := await answer_message(json.data)
	if answer:
		_send(answer)


func _send(message: Dictionary) -> void:
	print(JSON.stringify(message))


## Returns the answer to a message, or nothing when it needs none.
func answer_message(message: Variant) -> Dictionary:
	if message is not Dictionary or message.get("method") is not String:
		return _create_error(null, -32600, "This is not a request.")
	if not message.has("id"):
		return {}
	var id: Variant = message.id
	# Numbers in JSON become fractions in Godot, and some apps do not take their
	# own number back with a point in it.
	if id is float and id == floorf(id):
		id = int(id)
	var parameters: Dictionary = message.get("params", {}) if message.get("params", {}) is Dictionary else {}
	var meta: Variant = parameters.get("_meta", {})
	var version: Variant = meta.get(VERSION_KEY) if meta is Dictionary else null
	if version != null and version not in MODERN:
		return _create_error(id, -32022, "Unsupported protocol version", {supported = MODERN + LEGACY, requested = version})

	var result := {}
	match message.method:
		"initialize":
			var wanted: Variant = parameters.get("protocolVersion")
			result = {
				protocolVersion = wanted if wanted in LEGACY else LEGACY[0],
				capabilities = {tools = {}}, serverInfo = _get_server_info(), instructions = INSTRUCTIONS,
			}
		"server/discover":
			result = {supportedVersions = MODERN + LEGACY, capabilities = {tools = {}}, instructions = INSTRUCTIONS, ttlMs = TOOLS_AGE, cacheScope = "public"}
		"ping":
			pass
		"tools/list":
			result = {tools = CommandList.TOOLS}
			if version != null:
				result.merge({ttlMs = TOOLS_AGE, cacheScope = "public"})
		"tools/call":
			var tool_name: Variant = parameters.get("name")
			var arguments: Variant = parameters.get("arguments", {})
			if tool_name is not String or CommandList.find(tool_name).is_empty() or (arguments is not Dictionary and arguments != null):
				return _create_error(id, -32602, "Unknown tool or wrong arguments: %s" % tool_name)
			result = await _call_tool(tool_name, arguments if arguments else {})
		_:
			return _create_error(id, -32601, "Method not found: %s" % message.method)
	if version != null:
		result.resultType = "complete"
		result._meta = {SERVER_KEY: _get_server_info()}
	return {jsonrpc = "2.0", id = id, result = result}


func _get_server_info() -> Dictionary:
	return {name = "rigstep", title = "Rigstep", version = ProjectSettings.get_setting("application/config/version")}


func _create_error(id: Variant, code: int, text: String, data := {}) -> Dictionary:
	var error := {code = code, message = text}
	if data:
		error.data = data
	return {jsonrpc = "2.0", id = id, error = error}


# Several of these can wait at the same time, so each has a node of its own.
func _call_tool(tool_name: String, arguments: Dictionary) -> Dictionary:
	var request := HTTPRequest.new()
	add_child(request)
	var url := "http://%s:%d/%s" % [CommandServer.HOST, CommandServer.port, tool_name]
	var headers := PackedStringArray(["Authorization: Bearer " + _key, "Content-Type: application/json"])
	request.request(url, headers, HTTPClient.METHOD_POST, JSON.stringify(arguments))
	var response: Array = await request.request_completed
	request.queue_free()
	var answer: Variant = null
	if response[0] == HTTPRequest.RESULT_SUCCESS and response[1] == 200:
		answer = JSON.parse_string((response[3] as PackedByteArray).get_string_from_utf8())
	if answer is not Dictionary:
		return {content = [{type = "text", text = NOT_OPEN}], isError = true}
	var content := [{type = "text", text = answer.text}]
	if answer.picture:
		content.append({type = "image", data = answer.picture, mimeType = "image/jpeg"})
	return {content = content, isError = answer.is_error}
