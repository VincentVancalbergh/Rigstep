extends SceneTree
## Offers the example to a headset, for tests/test_browser.mjs.


func _initialize() -> void:
	var server := HeadsetServer.new()
	root.add_child(server)
	server.model_sent.connect(print.bind("model sent"))
	var error := server.start(Model.read_as_glb("res://example/character.glb"), 0.0)
	print(server.get_url("127.0.0.1") if error == OK else "ERROR " + error_string(error))
