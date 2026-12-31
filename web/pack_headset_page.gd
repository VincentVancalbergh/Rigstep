extends SceneTree
## Packs the basic browser version for the [HeadsetServer] of the desktop app:
## godot --headless --path . -s web/pack_headset_page.gd
##
## Export "Web Basic" first, and the desktop app after this.

const SOURCE := "res://build/web/basic"


func _initialize() -> void:
	var packer := ZIPPacker.new()
	var error := packer.open(HeadsetServer.PAGE)
	var files := DirAccess.get_files_at(SOURCE)
	if error != OK or "index.wasm" not in files:
		printerr("Could not pack the page. Is \"Web Basic\" exported?")
		quit(1)
		return
	for file in files:
		# A server can send these as they are, because browsers can unpack them.
		packer.start_file(file)
		packer.write_file(FileAccess.get_file_as_bytes(SOURCE.path_join(file)).compress(FileAccess.COMPRESSION_GZIP))
		packer.close_file()
	packer.close()
	print("Packed %s: %.1f MB" % [HeadsetServer.PAGE, FileAccess.get_file_as_bytes(HeadsetServer.PAGE).size() / 1048576.0])
	quit()
