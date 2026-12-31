class_name HeadsetServer
extends Node
## A small web server that shows a model in the browser of a VR headset.
##
## It gives the headset the browser version of Rigstep and one model, and
## nothing else. Browsers only allow VR on secure pages, so it makes its own
## certificate. Browsers do not know that one, so they warn the user once.

signal page_opened
signal model_sent

## The basic browser version, packed by web/pack_headset_page.gd.
const PAGE := "res://web/headset_page.zip"
const FIRST_PORT := 47614
const PORTS := 10

const _KEY := "user://headset.key"
const _CERTIFICATE := "user://headset.crt"
const _MODEL := "model.glb"
const _MAX_CLIENTS := 24
const _MAX_REQUEST := 16384
const _PATIENCE := 30_000
# An interrupted write has to be repeated with the same bytes. That only works
# when they fit in one block of the encryption, which is almost 16384 bytes.
const _CHUNK := 16000
# So one client does not keep the others waiting.
const _CHUNKS_IN_A_ROW := 16
# Letters that do not look like others, because some users have to type them.
const _LETTERS := "abcdefghjkmnpqrstuvwxyz"
const _TYPES := {
	html = "text/html; charset=utf-8",
	js = "text/javascript",
	wasm = "application/wasm",
	png = "image/png",
	glb = "model/gltf-binary",
}
# These belong to programs, not to the network that the headset is on.
const _VIRTUAL := ["vethernet", "virtualbox", "vmware", "vmnet", "docker", "wsl", "tailscale", "zerotier", "hamachi", "loopback", "bridge", "utun", "tun", "tap"]


class Client:
	var tcp: StreamPeerTCP
	var tls := StreamPeerTLS.new()
	var request := PackedByteArray()
	var response := PackedByteArray()
	var sent := 0
	var is_done := false
	var name := ""
	var last_active := Time.get_ticks_msec()


var _tcp := TCPServer.new()
var _thread: Thread
var _stopping := false
var _options: TLSOptions
var _port := 0
# Nobody can guess this part of the address, so only who sees it gets the model.
var _secret := ""
var _files: Dictionary[String, PackedByteArray] = {}


static func is_available() -> bool:
	return FileAccess.file_exists(PAGE)


## The addresses of this computer in the network, the most likely one first.
static func find_addresses() -> PackedStringArray:
	var likely := PackedStringArray()
	var others := PackedStringArray()
	for network in IP.get_local_interfaces():
		var name := str(network.friendly).to_lower()
		var is_virtual := _VIRTUAL.any(func(word: String) -> bool: return name.contains(word))
		for address: String in network.addresses:
			if not _is_private(address):
				continue
			if is_virtual:
				others.append(address)
			elif address.begins_with("192.168."):
				likely.insert(0, address)
			else:
				likely.append(address)
	return likely if likely else others


static func _is_private(address: String) -> bool:
	var parts := address.split(".")
	if parts.size() != 4:
		return false
	return parts[0] == "10" or address.begins_with("192.168.") or (parts[0] == "172" and parts[1].to_int() in range(16, 32))


func _exit_tree() -> void:
	stop()


func is_running() -> bool:
	return _thread != null


## Offers a GLB file. The angle is how far it is turned around Y, in radians.
func start(model: PackedByteArray, angle: float) -> Error:
	stop()
	var error := _read_page(angle)
	if error == OK:
		error = _prepare_certificate()
	if error != OK:
		return error
	_files[_MODEL] = model
	error = ERR_CANT_CREATE
	for i in PORTS:
		_port = FIRST_PORT + i
		error = _tcp.listen(_port)
		if error == OK:
			break
	if error != OK:
		return error
	_secret = ""
	for byte in Crypto.new().generate_random_bytes(6):
		_secret += _LETTERS[byte % _LETTERS.length()]
	_stopping = false
	_thread = Thread.new()
	return _thread.start(_serve)


func stop() -> void:
	if _thread:
		_stopping = true
		_thread.wait_to_finish()
		_thread = null
	_tcp.stop()
	_files.clear()


func get_url(address: String) -> String:
	return "https://%s:%d/%s/" % [address, _port, _secret]


# The files in the page are packed one by one, the way browsers unpack them.
func _read_page(angle: float) -> Error:
	var reader := ZIPReader.new()
	var error := reader.open(PAGE)
	if error != OK:
		return error
	for file in reader.get_files():
		_files[file] = reader.read_file(file)
	reader.close()
	# This starts the HeadsetPage instead of the normal window.
	var page := _files["index.html"].decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP).get_string_from_utf8()
	var arguments := JSON.stringify(["--", VrView.ARGUMENT, _MODEL, str(angle)])
	if not page.contains("\"args\":[]"):
		return ERR_FILE_UNRECOGNIZED
	_files["index.html"] = page.replace("\"args\":[]", "\"args\":" + arguments).to_utf8_buffer().compress(FileAccess.COMPRESSION_GZIP)
	return OK


# The same certificate every time, so the browser only warns the first time.
func _prepare_certificate() -> Error:
	var key := CryptoKey.new()
	var certificate := X509Certificate.new()
	var is_known := FileAccess.file_exists(_KEY) and FileAccess.file_exists(_CERTIFICATE)
	if not is_known or key.load(_KEY) != OK or certificate.load(_CERTIFICATE) != OK:
		var crypto := Crypto.new()
		key = crypto.generate_rsa(2048)
		certificate = crypto.generate_self_signed_certificate(key, "CN=Rigstep on your computer,O=Rigstep,C=BE")
		if key == null or certificate == null:
			return ERR_CANT_CREATE
		# Without these files it still works, but the browser warns again.
		key.save(_KEY)
		certificate.save(_CERTIFICATE)
	_options = TLSOptions.server(key, certificate)
	return OK


# This runs in its own thread, so sending does not slow down the window.
func _serve() -> void:
	var clients: Array[Client] = []
	while not _stopping:
		while _tcp.is_connection_available():
			var tcp := _tcp.take_connection()
			if clients.size() < _MAX_CLIENTS:
				var client := Client.new()
				client.tcp = tcp
				client.tcp.set_no_delay(true)
				if client.tls.accept_stream(tcp, _options) == OK:
					clients.append(client)
		var is_busy := false
		for client: Client in clients.duplicate():
			var before := client.sent + client.request.size()
			if not _serve_client(client) or Time.get_ticks_msec() - client.last_active > _PATIENCE:
				client.tls.disconnect_from_stream()
				client.tcp.disconnect_from_host()
				clients.erase(client)
			elif client.sent + client.request.size() != before:
				client.last_active = Time.get_ticks_msec()
				is_busy = true
		if not is_busy:
			OS.delay_msec(2)
	for client in clients:
		client.tcp.disconnect_from_host()


# Returns false when the connection can be closed.
func _serve_client(client: Client) -> bool:
	client.tls.poll()
	if client.tls.get_status() == StreamPeerTLS.STATUS_HANDSHAKING:
		return true
	if client.tls.get_status() != StreamPeerTLS.STATUS_CONNECTED:
		return false
	if client.is_done:
		# Closing now would throw away what is still on its way, so the browser
		# closes the connection.
		return true
	if client.response.is_empty():
		var available := client.tls.get_available_bytes()
		if available > 0:
			client.request.append_array(client.tls.get_partial_data(available)[1])
		var end := client.request.get_string_from_ascii().find("\r\n\r\n")
		if end < 0:
			return client.request.size() < _MAX_REQUEST
		_answer(client)
	for i in _CHUNKS_IN_A_ROW:
		var result := client.tls.put_partial_data(client.response.slice(client.sent, client.sent + _CHUNK))
		if result[0] != OK:
			return false
		client.sent += result[1]
		if result[1] == 0 or client.sent == client.response.size():
			break
	if client.sent < client.response.size():
		return true
	client.is_done = true
	if client.name == _MODEL:
		model_sent.emit.call_deferred()
	return true


func _answer(client: Client) -> void:
	var words := client.request.get_string_from_ascii().get_slice("\r\n", 0).split(" ")
	var path := words[1].get_slice("?", 0) if words.size() == 3 and words[0] == "GET" else ""
	var folder := "/%s/" % _secret
	var name := path.trim_prefix(folder)
	if name.is_empty():
		name = "index.html"
	if not path.begins_with(folder) or name not in _files:
		client.response = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".to_ascii_buffer()
		return
	client.name = name
	var body := _files[name]
	var headers := PackedStringArray([
		"HTTP/1.1 200 OK",
		"Content-Type: " + _TYPES.get(name.get_extension(), "application/octet-stream"),
		"Content-Length: %d" % body.size(),
		"Cache-Control: no-store",
		"Referrer-Policy: no-referrer",
		"X-Content-Type-Options: nosniff",
		"Connection: close",
	])
	if name != _MODEL:
		headers.append("Content-Encoding: gzip")
	client.response = ("\r\n".join(headers) + "\r\n\r\n").to_ascii_buffer() + body
	if name == "index.html":
		page_opened.emit.call_deferred()
