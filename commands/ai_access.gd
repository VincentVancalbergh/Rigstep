class_name AiAccess
extends AcceptDialog
## Turns access for AI apps on or off, and shows how to connect one.

enum App { CLAUDE_CODE, CLAUDE_DESKTOP, CODEX, OTHER }

const EXPLANATIONS := {
	App.CLAUDE_CODE: "Run this once in a terminal. Then ask Claude to rig the model in Rigstep.",
	App.CLAUDE_DESKTOP: "In Claude, open Settings > Developer > Edit Config. Add this to the file, and start Claude again. When the file already has \"mcpServers\", add only the part about rigstep to it.",
	App.CODEX: "Run this once in a terminal. The Codex app, the Codex command line and the ChatGPT desktop app share this setting. ChatGPT in a browser cannot reach Rigstep.",
	App.OTHER: "Any app that can start a local MCP server can use Rigstep, with this command and these arguments.",
}

@export var server: CommandServer


func _ready() -> void:
	server.running_changed.connect(_on_running_changed)


func _on_about_to_popup() -> void:
	_show_setup(%App.selected)
	reset_size()


func _on_enabled_toggled(enabled: bool) -> void:
	if enabled == server.is_running():
		return
	if not enabled:
		server.stop()
		server.remember(false)
	elif server.start():
		server.remember(true)
	else:
		%Enabled.set_pressed_no_signal(false)
		%Problem.text = "Another window of Rigstep has AI access already. Turn it off there first."
		%Problem.visible = true


func _on_running_changed(is_running: bool) -> void:
	%Enabled.set_pressed_no_signal(is_running)
	%Problem.visible = false


func _on_app_selected(app: int) -> void:
	_show_setup(app)


func _on_copy_pressed() -> void:
	DisplayServer.clipboard_set(%Setup.text)


func _show_setup(app: App) -> void:
	%Explanation.text = EXPLANATIONS[app]
	%Setup.text = get_setup(app)


## What the user has to give to the AI app.
func get_setup(app: App) -> String:
	var command := OS.get_executable_path()
	var arguments := get_arguments()
	# The quotes keep PowerShell from leaving out the dashes.
	match app:
		App.CLAUDE_CODE:
			return "claude mcp add --scope user rigstep \"--\" " + _join(command, arguments)
		App.CODEX:
			return "codex mcp add rigstep \"--\" " + _join(command, arguments)
	return JSON.stringify({mcpServers = {rigstep = {command = command, args = arguments}}}, "  ", false)


## Starts Rigstep as an [McpBridge].
func get_arguments() -> PackedStringArray:
	var arguments := PackedStringArray(["--headless"])
	if OS.has_feature("editor"):
		arguments.append_array(["--path", ProjectSettings.globalize_path("res://").trim_suffix("/")])
	# Two plus signs mean the same to Godot as two dashes, but some terminals
	# leave the dashes out.
	arguments.append_array(["++", Main.BRIDGE_ARGUMENT, server.get_key()])
	return arguments


func _join(command: String, arguments: PackedStringArray) -> String:
	var text := "\"%s\"" % command
	for argument in arguments:
		text += " \"%s\"" % argument if argument.contains(" ") else " " + argument
	return text
