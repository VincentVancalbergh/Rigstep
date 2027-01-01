class_name Browser
extends Node
## Opens and saves files when Rigstep runs in a web browser.
##
## A web page cannot look at the disk. The user picks files in a window of the
## browser, and what Rigstep saves goes to the downloads.

signal pick_failed(reason: String)

const MODEL_TYPES: Array[String] = ["glb", "gltf", "fbx"]
# A glTF file can come with files for its shapes and pictures.
const ACCEPTED_MODELS := ".glb,.gltf,.bin,.png,.jpg,.jpeg,.webp"
# For a skeleton or an animation.
const ACCEPTED_SKELETONS := ACCEPTED_MODELS + ",.fbx"

## What the status bar says also goes to the page, for screen readers and tests.
@export var status: Label

var _canvas: JavaScriptObject
var _told := ""
var _folder: DirAccess
var _model := ""
var _then: Callable
var _input: JavaScriptObject
var _reader: JavaScriptObject
var _next := 0
# JavaScript only keeps weak references to these.
var _on_picked := JavaScriptBridge.create_callback(_read_first)
var _on_read := JavaScriptBridge.create_callback(_write_file)
var _on_failed := JavaScriptBridge.create_callback(_fail)


static func is_used() -> bool:
	return OS.has_feature("web")


## Opens Rigstep in another tab, with the example.
static func open_example() -> void:
	JavaScriptBridge.eval("window.open(location.pathname + '?example', '_blank')")


static func has_example_in_address() -> bool:
	return bool(JavaScriptBridge.eval("new URLSearchParams(location.search).has('example')"))


static func download(data: PackedByteArray, file_name: String) -> void:
	JavaScriptBridge.download_buffer(data, file_name, "model/gltf-binary")


func _ready() -> void:
	set_process(is_used())
	if is_used():
		_canvas = JavaScriptBridge.get_interface("document").getElementById("canvas")
		# Without this, the browser keeps an old version until all tabs are closed.
		JavaScriptBridge.pwa_update_available.connect(_update)
		if JavaScriptBridge.pwa_needs_update():
			_update()


func _process(_delta: float) -> void:
	if status.text != _told:
		_told = status.text
		_canvas.setAttribute("aria-label", _told)


## Shows the window of the browser to pick files. [param then] gets the path of a
## copy, which exists until the next time. Call this right after a click, because
## browsers refuse it at other times.
func pick_file(accepted: String, then: Callable) -> void:
	_then = then
	_input = JavaScriptBridge.get_interface("document").createElement("input")
	_input.type = "file"
	_input.multiple = true
	_input.accept = accepted
	_input.onchange = _on_picked
	_input.click()


func _read_first(_arguments: Array) -> void:
	_folder = DirAccess.create_temp("import")
	_model = ""
	_next = 0
	if _folder:
		_read_next()
	else:
		pick_failed.emit("there is no room for it")


func _read_next() -> void:
	if _next >= _input.files.length:
		_finish()
		return
	_reader = JavaScriptBridge.create_object("FileReader")
	_reader.onload = _on_read
	_reader.onerror = _on_failed
	_reader.readAsArrayBuffer(_input.files.item(_next))


func _write_file(_arguments: Array) -> void:
	var file_name := str(_input.files.item(_next).name).get_file()
	var path := _folder.get_current_dir().path_join(file_name)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null or not file.store_buffer(JavaScriptBridge.js_buffer_to_packed_byte_array(_reader.result)):
		pick_failed.emit("there is no room for it")
		return
	file.close()
	if file_name.get_extension().to_lower() in MODEL_TYPES:
		_model = path
	_next += 1
	_read_next()


func _finish() -> void:
	if _model:
		_then.call(_model)
	else:
		pick_failed.emit("pick a GLB or glTF file")
	_input = null
	_reader = null


func _fail(_arguments: Array) -> void:
	pick_failed.emit("the browser could not read it")


func _update() -> void:
	# This loads the page again, so never while the user is working.
	if owner == null or not (owner as Main).model.is_loaded():
		JavaScriptBridge.pwa_update()
