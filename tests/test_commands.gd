extends SceneTree
## Rigs the test character with commands, like an AI app does.
##
## Run: godot --headless --path . -s tests/test_commands.gd

var _failures := 0
var _main: Main
var _commands: Commands
var _temp := OS.get_temp_dir().path_join("rigstep_commands_%d.glb" % OS.get_process_id())


func _initialize() -> void:
	# The settings of the user stay as they are.
	CommandServer.settings_path = OS.get_temp_dir().path_join("rigstep_access_%d.cfg" % OS.get_process_id())
	_main = load("res://main/main.tscn").instantiate()
	root.add_child(_main)
	await process_frame
	_commands = _main.get_node("Commands")

	_check_list()
	await _check_input()
	await _check_rigging()
	await _check_chains()
	await _check_weights()
	await _check_files()
	await _check_bridge()
	await _check_server()
	_check_setup()
	_check_remembering()
	_check_answers()
	await _check_suggestion()
	await _check_guide()
	await _check_tail()
	await _check_cloth()
	DirAccess.remove_absolute(_temp)
	DirAccess.remove_absolute(CommandServer.settings_path)
	await process_frame
	_main.free()
	print("FAILED: %d" % _failures if _failures else "All tests passed.")
	quit(1 if _failures else 0)


func _check_list() -> void:
	var names := {}
	for tool in CommandList.TOOLS:
		names[tool.name] = true
		_check(_commands.has_method(tool.name) and tool.description and tool.inputSchema.type == "object", "%s can be used" % tool.name)
		for key: String in tool.inputSchema.get("required", []):
			_check(tool.inputSchema.properties.has(key), "%s of %s is described" % [key, tool.name])
	_check(names.size() == CommandList.TOOLS.size(), "every command has a name of its own")


func _check_input() -> void:
	await _expect_error("nothing", {}, "no command", "an unknown command is refused")
	await _expect_error("free", {}, "no command", "other methods cannot be called")
	await _expect_error("add_skeleton", {}, "template is missing", "a missing input is refused")
	await _expect_error("add_skeleton", {template = "bird"}, "one of", "an unknown template is refused")
	await _expect_error("add_skeleton", {template = "quadruped", neck_bones = 2.5}, "whole number", "half a bone is refused")
	await _expect_error("add_skeleton", {template = "quadruped", neck_bones = 99.0}, "between", "too many bones are refused")
	await _expect_error("add_skeleton", {template = "humanoid", color = "red"}, "not known", "an unknown input is refused")
	await _expect_error("move_joint", {bone = "Head", position = [1.0, 2.0]}, "number of items", "a place needs three numbers")
	await _expect_error("move_joint", {bone = "Head", position = [1.0, 2.0, "3"]}, "a number", "a place needs numbers")
	await _expect_error("get_bones", {}, "no skeleton", "there are no bones yet")
	await _expect_error("compute_weights", {}, "no skeleton", "weights need a skeleton")
	await _expect_error("add_skeleton", {template = "humanoid"}, "No model", "a skeleton needs a model")
	await _expect_error("import_model", {path = "character.glb"}, "full path", "a relative path is refused")
	await _expect_error("import_model", {path = _temp}, "no file", "a missing file is refused")


func _check_rigging() -> void:
	var rig := _main.rig
	await _run("import_model", {path = ProjectSettings.globalize_path("res://tests/character.glb")})
	_check(_main.model.is_loaded(), "a model is opened")
	await _expect_error("add_skeleton", {template = "file"}, "need each other", "a skeleton from a file needs a file")
	await _expect_error("add_skeleton", {template = "file", file = "C:/no_such_file.glb"}, "no such file", "a missing file is refused")
	await _run("add_skeleton", {template = "file", file = ProjectSettings.globalize_path("res://example/character.glb")})
	_check(_main.rig.find_bone("upperarm_l") >= 0, "a skeleton can come from a file")
	await _run("add_skeleton", {template = "quadruped", neck_bones = 3.0, tail_bones = 0.0})
	_check(rig.find_bone("Neck3") >= 0 and rig.find_bone("Tail") < 0, "the bones of an animal can be chosen")
	await _run("add_skeleton", {template = "humanoid"})
	_check(rig.find_bone("LeftUpperArm") >= 0, "a skeleton is added")
	_check((await _run("get_bones", {})).text.contains("\nHips | Root | ["), "the bones are listed")

	var elbow := rig.find_bone("LeftLowerArm")
	var twin := rig.find_bone("RightLowerArm")
	var before := rig.joint_positions.duplicate()
	var to := before[elbow] + Vector3(0.01, 0.02, 0.0)
	await _run("move_joint", {bone = "LeftLowerArm", position = [to.x, to.y, to.z]})
	_check(rig.joint_positions[elbow].is_equal_approx(to) and is_equal_approx(rig.joint_positions[twin].y, to.y), "a joint moves, and the other side too")
	_check((await _run("undo", {})).text == "Undone: Move Joint." and rig.joint_positions == before, "a move can be undone")
	await _run("redo", {})
	_check(rig.joint_positions[elbow].is_equal_approx(to), "and done again")
	await _run("undo", {})
	await _run("move_joint", {bone = "LeftLowerArm", position = [to.x, to.y, to.z], mirror = false, alone = true})
	_check(rig.joint_positions[twin] == before[twin] and rig.joint_positions[rig.find_bone("LeftHand")] == before[rig.find_bone("LeftHand")], "a joint moves alone")
	await _expect_error("move_joint", {bone = "LeftLowerArm"}, "either", "a move needs a place")
	await _expect_error("move_joint", {bone = "Wheel", position = [0.0, 0.0, 0.0]}, "no bone Wheel", "an unknown bone is refused")

	await _expect_error("move_joint", {bone = "LeftLowerLeg", picture_point = [500.0, 500.0]}, "take_picture first", "pointing needs a picture")
	await _expect_error("take_picture", {}, "without a window", "there are no pictures without a window")
	_point("front")
	var knee := rig.joint_positions[rig.find_bone("LeftLowerLeg")]
	var place := _commands.picture.get_point(Vector3(knee.x, knee.y + 0.05, 0))
	await _run("move_joint", {bone = "LeftLowerLeg", picture_point = [place.x, place.y]})
	var moved := rig.joint_positions[rig.find_bone("LeftLowerLeg")]
	_check(absf(moved.y - knee.y - 0.05) < 0.005 and absf(moved.z) < 0.05, "a joint moves to the middle of a place in the picture")
	await _expect_error("move_joint", {bone = "LeftLowerLeg", picture_point = [1.0, 1.0]}, "next to the model", "a place next to the model is refused")

	await _run("roll_bone", {bone = "LeftLowerArm", degrees = 30.0})
	_check(is_equal_approx(rig.bone_rolls[elbow], PI / 6.0) and is_equal_approx(rig.bone_rolls[twin], -PI / 6.0), "a bone rolls")

	# The user is in the middle of a drag.
	_main._dragging = true
	await _expect_error("undo", {}, "busy", "a command waits for the user")
	_main._dragging = false


func _check_chains() -> void:
	var rig := _main.rig
	_point("front")
	var top := _commands.picture.get_point(rig.joint_positions[rig.find_bone("LeftUpperLeg")])
	var bottom := _commands.picture.get_point(rig.joint_positions[rig.find_bone("LeftLowerLeg")])
	var count := rig.get_bone_count()
	await _run("add_chain", {parent = "Hips", name = "Skirt", points = [[top.x, top.y], [bottom.x, bottom.y]], bone_count = 2.0})
	_check(rig.get_bone_count() == count + 4 and rig.find_bone("RightSkirt_2") >= 0, "a chain comes on both sides")
	await _run("rename_bone", {bone = "LeftSkirt_1", name = "LeftCoat"})
	_check(rig.find_bone("RightCoat") >= 0, "a bone of a chain is renamed")
	await _expect_error("rename_bone", {bone = "Hips", name = "Pelvis"}, "template", "a bone of the template keeps its name")
	await _expect_error("remove_bone", {bone = "Hips"}, "template", "a bone of the template stays")
	_check((await _run("remove_bone", {bone = "LeftCoat"})).text == "Removed 4 bones.", "a chain is removed")
	await _expect_error("add_chain", {parent = "Hips", name = "Skirt", points = [[1.0, 1.0], [1.0, 90.0]]}, "next to the model", "a chain next to the model is refused")
	await _expect_error("add_chain", {parent = "Hips", name = "Skirt", points = [[top.x, top.y], [top.x, top.y]]}, "too short", "a chain without a length is refused")


func _check_weights() -> void:
	var rig := _main.rig
	await _expect_error("test_pose", {turns = []}, "no weights", "a test pose needs weights")
	await _expect_error("show_example", {pose = "Sit"}, "no weights", "an example needs weights")
	await _expect_error("export_model", {path = _temp}, "no weights", "an export needs weights")
	await _run("compute_weights", {})
	_check(rig.is_skinned(), "the weights are computed")
	await _run("set_reach", {bone = "LeftLowerArm", percent = 60.0})
	_check(is_equal_approx(rig.bone_reaches[rig.find_bone("RightLowerArm")], 0.6), "the reach changes on both sides")
	await _run("undo", {})
	_check(is_equal_approx(rig.bone_reaches[rig.find_bone("LeftLowerArm")], 1.0), "the reach can be undone")
	await _expect_error("set_reach", {bone = "Jaw", percent = 60.0}, "nothing by itself", "the jaw has no reach")

	var hand := rig.find_bone("LeftHand")
	var other_hand := rig.find_bone("RightHand")
	var before := rig.get_bone_global_pose(hand).origin
	var other_before := rig.get_bone_global_pose(other_hand).origin
	var turns := [{bone = "LeftUpperArm", axis = "z", degrees = 40.0}]
	await _run("test_pose", {turns = turns, mirror = false})
	var after := rig.get_bone_global_pose(hand).origin
	_check(after.y > before.y + 0.1 and rig.get_bone_global_pose(other_hand).origin.is_equal_approx(other_before), "the left arm goes up")
	await _run("test_pose", {turns = turns, mirror = true})
	_check(rig.get_bone_global_pose(hand).origin.is_equal_approx(after), "the next test pose starts from the normal one")
	_check(rig.get_bone_global_pose(other_hand).origin.y > other_before.y + 0.1, "and the other arm can follow")
	await _run("show_example", {pose = "T-Pose"})
	_check(absf(rig.get_bone_global_pose(hand).origin.y - rig.get_bone_global_pose(rig.find_bone("LeftUpperArm")).origin.y) < 0.05, "an example pose shows")
	await _run("show_example", {animation = "Walk", moment = 0.5})
	_check(is_equal_approx(_main.animator.get_time(), _main.animator.get_length() / 2.0) and not _main.animator.is_playing(), "a moment of an animation shows")
	await _run("show_example", {animation = "Walk"})
	_check(_main.animator.is_playing(), "an animation plays for the user")
	_check((await _run("show_example", {})).text.contains("Sword Swing"), "the examples are listed")
	await _expect_error("show_example", {pose = "Sit", animation = "Walk"}, "either", "two examples at once are refused")
	await _expect_error("show_example", {pose = "Fly"}, "no example", "an unknown example is refused")
	await _expect_error("load_animations", {path = "walk.glb"}, "full path", "an animation needs a full path")
	await _expect_error("load_animations", {path = ProjectSettings.globalize_path("res://tests/character.glb")}, "no animation", "a file without animations is refused")
	await _run("test_pose", {turns = []})
	_check(not _main.is_test_posing() and not rig.is_posed(), "the test pose ends")
	_check((await _run("get_state", {})).text.contains("computed by Rigstep"), "the state tells about the weights")


func _check_files() -> void:
	await _run("export_model", {path = _temp})
	_check(FileAccess.file_exists(_temp), "the model is exported")
	await _expect_error("export_model", {path = _temp}, "exists already", "a file is not replaced by accident")
	await _run("export_model", {path = _temp, overwrite = true})
	await _run("import_model", {path = _temp})
	_check(not _main.rig.is_created() and not _main.is_user_busy(), "the skeleton of a file is left out, without a question")
	await _run("import_model", {path = _temp, use_its_skeleton = true})
	_check(_main.rig.is_skinned() and _main.rig.keeps_weights, "or it is used")


func _check_bridge() -> void:
	var bridge := McpBridge.new()
	var answer := await bridge.answer_message({jsonrpc = "2.0", id = 1.0, method = "initialize", params = {protocolVersion = "2025-06-18", capabilities = {}}})
	_check(answer.result.protocolVersion == "2025-06-18" and answer.result.serverInfo.name == "rigstep", "the bridge shakes hands")
	_check(JSON.stringify(answer).contains("\"id\":1,"), "the number of a request stays whole")
	answer = await bridge.answer_message({jsonrpc = "2.0", id = "a", method = "initialize", params = {protocolVersion = "1999-01-01"}})
	_check(answer.id == "a" and answer.result.protocolVersion == McpBridge.LEGACY[0], "an unknown version gets the latest one")
	_check((await bridge.answer_message({jsonrpc = "2.0", method = "notifications/initialized"})).is_empty(), "a notification gets no answer")
	answer = await bridge.answer_message({jsonrpc = "2.0", id = 2.0, method = "tools/list"})
	_check(answer.result.tools.size() == CommandList.TOOLS.size() and not answer.result.has("resultType"), "the bridge lists the tools")
	var meta := {_meta = {McpBridge.VERSION_KEY: "2026-07-28"}}
	answer = await bridge.answer_message({jsonrpc = "2.0", id = 3.0, method = "server/discover", params = meta})
	_check("2026-07-28" in answer.result.supportedVersions and answer.result.resultType == "complete", "the bridge knows the newest version")
	answer = await bridge.answer_message({jsonrpc = "2.0", id = 4.0, method = "tools/list", params = {_meta = {McpBridge.VERSION_KEY: "2030-01-01"}}})
	_check(answer.error.code == -32022, "a version of the future is refused")
	_check((await bridge.answer_message({jsonrpc = "2.0", id = 5.0, method = "resources/list"})).error.code == -32601, "an unknown method is refused")
	_check((await bridge.answer_message({jsonrpc = "2.0", id = 6.0, method = "tools/call", params = {name = "free"}})).error.code == -32602, "an unknown tool is refused")
	_check((await bridge.answer_message([])).error.code == -32600, "something else is refused")
	bridge.free()


func _check_server() -> void:
	var server: CommandServer = _main.get_node("CommandServer")
	_check(not server.is_running(), "AI access is off at the start")
	server._key = "test"
	# So a window that is open with AI access does not get in the way.
	CommandServer.port = 47614
	_check(server.start(), "AI access is turned on")
	var bridge := McpBridge.new()
	root.add_child(bridge)
	var call_state := {jsonrpc = "2.0", id = 1.0, method = "tools/call", params = {name = "get_state", arguments = {}}}
	bridge._key = "wrong"
	_check((await bridge.answer_message(call_state)).result.isError, "a wrong key is refused")
	bridge._key = "test"
	var answer := await bridge.answer_message(call_state)
	_check(not answer.result.isError and answer.result.content[0].text.begins_with("Model: "), "a command goes through the bridge to the window")
	call_state.params = {name = "undo", arguments = {steps = 2.0}}
	_check((await bridge.answer_message(call_state)).result.isError, "a mistake comes back as an answer")
	_check(await _post(["Authorization: Bearer test", "Origin: https://example.com"]) == 403, "a website is refused")
	_check(await _post([]) == 401, "a program without the key is refused")
	_check(await _post(["Authorization: Bearer test"], "nonsense") == 400, "nonsense is refused")
	_check(await _post(["Authorization: Bearer test"]) == 200, "a program with the key is not")
	server.stop()
	call_state.params = {name = "get_state"}
	_check((await bridge.answer_message(call_state)).result.content[0].text == McpBridge.NOT_OPEN, "the bridge tells when access is off")
	bridge.queue_free()


func _post(headers: Array, body := "{}") -> int:
	var request := HTTPRequest.new()
	root.add_child(request)
	request.request("http://%s:%d/get_state" % [CommandServer.HOST, CommandServer.port], headers, HTTPClient.METHOD_POST, body)
	var response: Array = await request.request_completed
	request.queue_free()
	return response[1]


func _check_setup() -> void:
	var dialog: AiAccess = _main.get_node("%AiAccessDialog")
	var setup: Variant = JSON.parse_string(dialog.get_setup(AiAccess.App.CLAUDE_DESKTOP))
	_check(setup.mcpServers.rigstep.command == OS.get_executable_path(), "the setup starts this program")
	_check(dialog.get_setup(AiAccess.App.CODEX).ends_with(" ++ --mcp test"), "the setup has the key")


func _check_remembering() -> void:
	var server: CommandServer = _main.get_node("CommandServer")
	var dialog: AiAccess = _main.get_node("%AiAccessDialog")
	server._key = ""
	var key := server.get_key()
	dialog._on_enabled_toggled(true)
	server.stop()
	server.restore()
	_check(server.is_running(), "AI access is on again the next time")
	dialog._on_enabled_toggled(false)
	server.restore()
	_check(not server.is_running(), "or stays off when the user turned it off")
	server._key = ""
	_check(server.get_key() == key, "and the key stays the same")


func _check_answers() -> void:
	var part := func(is_there: bool) -> Dictionary: return {what_you_see = "", present = is_there}
	var seen := {description = "A dog.", arms = 0, legs = 4, hair = part.call(false), tail = part.call(true), skirt = part.call(false), cape = part.call(false), wings = part.call(false)}
	var suggestion := _read(200, {message = {content = JSON.stringify(seen)}})
	_check(suggestion.problem.is_empty() and suggestion.is_quadruped() and suggestion.has_tail and not suggestion.has_hair, "an answer is understood")
	seen.erase("tail")
	_check(_read(200, {message = {content = JSON.stringify(seen)}}).problem == Suggester.NO_ANSWER, "half an answer is refused")
	_check(_read(200, {message = {content = "It is a dog"}}).problem == Suggester.NO_ANSWER, "an answer without a form is refused")
	_check(_read(200, []).problem == Suggester.NO_ANSWER, "something else is refused")
	_check(_read(404, {error = "model not found"}).problem == Suggester.NO_MODEL, "a missing model is explained")
	_check(Suggester.read_answer(HTTPRequest.RESULT_CANT_CONNECT, 0, []).problem == Suggester.NO_OLLAMA, "a missing Ollama is explained")


func _read(status: int, answer: Variant) -> Suggestion:
	return Suggester.read_answer(HTTPRequest.RESULT_SUCCESS, status, JSON.stringify(answer).to_utf8_buffer())


func _check_suggestion() -> void:
	var options: SkeletonOptions = _main.get_node("%SkeletonOptions")
	options.choose(SkeletonOptions.Template.HUMANOID)
	var dog := Suggestion.new()
	dog.legs = 4
	options.show_suggestion(dog)
	_check(options.is_quadruped() and options.get_profile().find_bone("Tail") < 0, "a dog without a tail gets no tail bones")
	dog.has_tail = true
	options.show_suggestion(dog)
	_check(options.get_profile().find_bone("Tail4") >= 0 and options.get_parts().is_empty(), "a dog with a tail gets them from the skeleton")
	var lion := Suggestion.new()
	lion.arms = 2
	lion.legs = 2
	lion.has_hair = true
	lion.has_tail = true
	lion.has_skirt = true
	options.show_suggestion(lion)
	_check(not options.is_quadruped() and options.get_parts().size() == 3, "a lion on two legs is a humanoid with loose parts")
	var centaur := Suggestion.new()
	centaur.arms = 2
	centaur.legs = 4
	centaur.has_wings = true
	options.show_suggestion(centaur)
	var advice: String = options.get_node("%Advice").text
	_check(advice.contains("No skeleton fits") and advice.contains("wings") and options.get_parts().is_empty(), "a centaur with wings is explained")
	options.show_suggestion(null)
	_check(not options.get_node("%Suggest").disabled and not options.get_node("%Advice").visible, "the user can stop waiting")


func _check_guide() -> void:
	var rig := _main.rig
	await _run("import_model", {path = ProjectSettings.globalize_path("res://tests/character.glb")})
	var options: SkeletonOptions = _main.get_node("%SkeletonOptions")
	options.choose(SkeletonOptions.Template.HUMANOID)
	options.get_node("%Skirt").button_pressed = true
	options.get_node("%Cape").button_pressed = true
	await _main._on_skeleton_options_confirmed()
	await physics_frame
	await physics_frame
	var panel := _main.bone_panel
	var snap: BaseButton = _main.get_node("%SnapToMiddle")
	_check(panel.is_guiding() and panel.is_adding_chain() and not snap.button_pressed, "the first part is ready to draw")
	_check(_main.get_selected_bone() == rig.find_bone("UpperChest") and panel.get_chain_name() == "Cape", "it hangs on the right bone")
	panel._on_next_part_pressed()
	_check(_main.get_selected_bone() == rig.find_bone("Hips") and panel.get_chain_name() == "Skirt", "then comes the next part")
	_point("front")
	var top := _commands.picture.get_point(rig.joint_positions[rig.find_bone("LeftUpperLeg")])
	var bottom := _commands.picture.get_point(rig.joint_positions[rig.find_bone("LeftLowerLeg")])
	_main._on_chain_drawer_drawn(_main.chain_drawer.trace([top, bottom], _commands.picture.camera, false))
	_check(rig.find_bone("LeftSkirt_1") >= 0 and panel.is_guiding(), "after a chain, the user can draw another one")
	panel._on_next_part_pressed()
	_check(not panel.is_guiding() and not panel.is_adding_chain() and snap.button_pressed, "after the last one, everything is as before")
	_main.load_model(ProjectSettings.globalize_path("res://tests/character.glb"))
	_check(options.get_parts().is_empty(), "a new model starts without parts")


func _check_tail() -> void:
	var rig := _main.rig
	var curve := Curve3D.new()
	curve.add_point(Vector3(0, 0.9, -0.05), Vector3.ZERO, Vector3(0, 0, -0.3))
	curve.add_point(Vector3(0, 0.35, -0.6), Vector3(0, 0.3, 0), Vector3(0, -0.1, -0.1))
	curve.add_point(Vector3(0, 0.4, -0.9), Vector3(0, -0.1, 0.1))
	await _run("import_model", {path = _save_with(_create_tube(curve, 0.025))})
	await _run("add_skeleton", {template = "humanoid"})
	await _run("place_part", {part = "tail"})
	var count := 0
	var furthest := 0.0
	for bone in rig.get_bone_count():
		if rig.get_bone_name(bone).begins_with("Tail_"):
			count += 1
			var at := rig.joint_positions[bone]
			furthest = maxf(furthest, curve.get_closest_point(at).distance_to(at))
	_check(count >= 4 and count <= 8, "a tail is found and gets bones for its length")
	_check(count > 0 and furthest < 0.03, "they run through its middle")
	_check(rig.get_bone_name(rig.get_bone_parent(rig.find_bone("Tail_1"))) == "Hips" and rig.joint_positions[rig.find_bone("Tail_1")].z > rig.joint_positions[rig.find_bone("Tail_%d" % count)].z, "from the hips to the tip")
	await _run("undo", {})
	_check(rig.find_bone("Tail_1") < 0, "undo takes the tail away")

	var options: SkeletonOptions = _main.get_node("%SkeletonOptions")
	options.choose(SkeletonOptions.Template.HUMANOID)
	options.get_node("%Tail").button_pressed = true
	await _main._on_skeleton_options_confirmed()
	await _wait()
	_check(rig.find_bone("Tail_1") >= 0 and _main.bone_panel.is_guiding() and _main.get_status().contains("placed the tail"), "the guide places the tail itself")
	_main.undo()
	_check(rig.find_bone("Tail_1") < 0 and _main.bone_panel.is_guiding() and _main.get_selected_bone() == rig.find_bone("Hips"), "and the user can draw it after undoing that")

	var cloth := BoxMesh.new()
	cloth.size = Vector3(0.2, 0.5, 0.02)
	await _run("import_model", {path = _save_with(cloth, Vector3(0, 0.75, -0.2))})
	await _run("add_skeleton", {template = "humanoid"})
	await _expect_error("place_part", {part = "tail"}, "could not find a tail", "a piece of cloth is not a tail")
	await _run("add_skeleton", {template = "quadruped"})
	await _expect_error("place_part", {part = "tail"}, "already", "an animal has a tail already")


func _check_cloth() -> void:
	var rig := _main.rig
	await _run("import_model", {path = ProjectSettings.globalize_path("res://tests/character.glb")})
	await _run("add_skeleton", {template = "humanoid"})
	await _expect_error("place_part", {part = "skirt"}, "could not find a skirt", "bare legs are not a skirt")
	await _expect_error("place_part", {part = "cape"}, "could not find a cape", "a bare back is not a cape")
	var hips := rig.joint_positions[rig.find_bone("Hips")]
	var shoulder := rig.joint_positions[rig.find_bone("LeftUpperArm")]
	var height := _main.model.get_bounds().size.y

	var skirt := CylinderMesh.new()
	skirt.top_radius = height * 0.13
	skirt.bottom_radius = height * 0.2
	skirt.height = height * 0.32
	skirt.rings = 12
	skirt.cap_top = false
	skirt.cap_bottom = false
	var hem := hips.y + height * 0.02 - skirt.height
	await _run("import_model", {path = _save_with(skirt, Vector3(hips.x, hem + skirt.height / 2.0, hips.z))})
	await _run("add_skeleton", {template = "humanoid"})
	var before := rig.get_bone_count()
	await _run("place_part", {part = "skirt"})
	var lowest := INF
	var is_even := true
	var roots := 0
	for bone in range(before, rig.get_bone_count()):
		lowest = minf(lowest, rig.get_bone_end(bone).y)
		is_even = is_even and (rig.get_twin(bone) >= 0 or absf(rig.joint_positions[bone].x - hips.x) < height * 0.01)
		roots += int(rig.get_bone_name(rig.get_bone_parent(bone)) == "Hips")
	_check(roots == 8, "a skirt gets a chain on every side")
	_check(absf(lowest - hem) < height * 0.05, "down to its hem")
	_check(is_even, "the same on the left and the right")
	await _run("undo", {})
	_check(rig.get_bone_count() == before, "undo takes all of them away at once")

	var cape := BoxMesh.new()
	cape.size = Vector3(height * 0.3, height * 0.6, height * 0.01)
	cape.subdivide_height = 20
	await _run("import_model", {path = _save_with(cape, Vector3(hips.x, shoulder.y + height * 0.02 - cape.size.y / 2.0, hips.z - height * 0.15))})
	await _run("add_skeleton", {template = "humanoid"})
	before = rig.get_bone_count()
	await _run("place_part", {part = "cape"})
	roots = 0
	for bone in range(before, rig.get_bone_count()):
		roots += int(rig.get_bone_name(rig.get_bone_parent(bone)) == "UpperChest")
	_check(roots == 3 and rig.find_bone("LeftCape2_1") >= 0, "a cape gets chains in the middle and at both sides")

	var options: SkeletonOptions = _main.get_node("%SkeletonOptions")
	options.choose(SkeletonOptions.Template.HUMANOID)
	options.get_node("%Skirt").button_pressed = true
	options.get_node("%Cape").button_pressed = true
	await _main._on_skeleton_options_confirmed()
	await _wait()
	_check(rig.find_bone("Cape_1") >= 0 and _main.bone_panel.get_chain_name() == "Cape", "the guide places the cape itself")
	_main.bone_panel._on_next_part_pressed()
	await _wait()
	_check(_main.get_status().contains("could not find the skirt"), "and asks to draw what it cannot find")
	_main.bone_panel._on_next_part_pressed()


func _wait() -> void:
	for i in 4:
		await process_frame


# The test character with something added to it, as a file.
func _save_with(mesh: Mesh, at := Vector3.ZERO) -> String:
	var source := GLTFState.new()
	var document := GLTFDocument.new()
	document.append_from_file(ProjectSettings.globalize_path("res://tests/character.glb"), source)
	var scene := document.generate_scene(source)
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.position = at
	scene.add_child(part)
	part.owner = scene
	var state := GLTFState.new()
	document.append_from_scene(scene, state)
	document.write_to_filesystem(state, _temp)
	scene.free()
	return _temp


func _create_tube(curve: Curve3D, radius: float) -> Mesh:
	const RINGS := 40
	const SIDES := 8
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for ring in RINGS + 1:
		var place := curve.sample_baked_with_rotation(curve.get_baked_length() * ring / RINGS)
		# The tip is closed.
		var size := radius if ring < RINGS else 0.0
		for side in SIDES:
			tool.add_vertex(place * (Vector3.RIGHT.rotated(Vector3.BACK, TAU * side / SIDES) * size))
	for ring in RINGS:
		for side in SIDES:
			var a := ring * SIDES + side
			var b := ring * SIDES + (side + 1) % SIDES
			for index: int in [a, a + SIDES, b, b, a + SIDES, b + SIDES]:
				tool.add_index(index)
	return tool.commit()


# Puts the camera for pictures in place. Without a window there is no picture.
func _point(view: String) -> void:
	var bounds := _main.model.get_bounds()
	_commands.picture.aim(view, bounds.get_center(), bounds.get_longest_axis_size(), 1.0)
	_commands._pictured = _main.model.get_points()


func _run(command: String, arguments: Dictionary) -> Commands.Result:
	var result: Commands.Result = await _commands.run(command, arguments)
	if result.is_error:
		_check(false, "%s works: %s" % [command, result.text])
	return result


func _expect_error(command: String, arguments: Dictionary, text: String, what: String) -> void:
	var result: Commands.Result = await _commands.run(command, arguments)
	_check(result.is_error and result.text.contains(text), what)


func _check(passed: bool, what: String) -> void:
	print("%s  %s" % ["ok  " if passed else "FAIL", what])
	if not passed:
		_failures += 1
