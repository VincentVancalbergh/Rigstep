class_name WebVr
extends SubViewport
## Shows a model in a VR headset from a web page, with WebXR.
##
## It draws in a viewport of its own, which goes away at the end. Godot throws
## the pictures of the headset away when VR ends, and a viewport that used them
## stays black after that. That must not happen to the page itself.

## The user stopped, or VR could not start. This node is of no use after that.
signal ended(problem: String)

## The two kinds of WebXR: in a room of its own, or in the room of the user.
const VR := "immersive-vr"
const ROOM := "immersive-ar"

# Godot cleans up as soon as VR ends. This listens first, so the viewport can
# stop using the pictures before that.
const _TELL_WHEN_ENDING := """
(() => {
	const request = navigator.xr.requestSession;
	navigator.xr.requestSession = async function (...settings) {
		navigator.xr.requestSession = request;
		const session = await request.apply(navigator.xr, settings);
		session.addEventListener('end', () => window.rigstepVrEnds());
		return session;
	};
})()
"""

# JavaScript only keeps a weak reference to this.
var _on_ending := JavaScriptBridge.create_callback(_stop_drawing)

@onready var view: VrView = $VrView


## Asks the browser whether it can show this kind of VR. The answer comes later,
## and only when it is yes.
static func ask_browser(mode: String, when_possible: Callable) -> void:
	# Godot draws in a way that not every browser with WebXR knows.
	var can_draw := bool(JavaScriptBridge.eval("typeof XRWebGLBinding !== 'undefined' && 'createProjectionLayer' in XRWebGLBinding.prototype"))
	var headset := XRServer.find_interface("WebXR")
	if headset == null or not can_draw:
		return
	# By name, because only the browser version of Godot knows WebXR.
	headset.connect("session_supported", func(answered: String, is_supported: bool) -> void:
		if answered == mode and is_supported and when_possible.is_valid():
			when_possible.call())
	headset.call("is_session_supported", mode)


## Call this right after a click, because browsers refuse it at other times.
func start(model: Model, mode: String) -> void:
	view.show_copy(model)
	JavaScriptBridge.get_interface("window").rigstepVrEnds = _on_ending
	JavaScriptBridge.eval(_TELL_WHEN_ENDING)
	var headset := XRServer.find_interface("WebXR")
	headset.connect("session_started", view.enter_browser)
	headset.connect("session_ended", _on_session_ended)
	headset.connect("session_failed", _finish)
	headset.set("session_mode", mode)
	headset.set("optional_features", "local-floor")
	headset.set("requested_reference_space_types", "local-floor, local")
	headset.initialize()


func _stop_drawing(_arguments: Array) -> void:
	use_xr = false
	render_target_update_mode = SubViewport.UPDATE_DISABLED


func _on_session_ended() -> void:
	_finish("")


func _finish(problem: String) -> void:
	var headset := XRServer.find_interface("WebXR")
	headset.disconnect("session_ended", _on_session_ended)
	headset.disconnect("session_failed", _finish)
	# This can happen at once, before anyone listens.
	ended.emit.call_deferred(problem)
	# Godot still links the empty viewport to the pictures of the headset, and
	# reports an error in every frame of the next time when it is gone.
	view.queue_free()
