class_name QrCode
## Draws a web address as a QR code.
##
## It always makes the same kind of code: version 3 (29 by 29 squares) with
## medium error correction. That has room for the address of a
## [HeadsetServer], and leaves out most of what the standard needs for others.

const SIZE := 29
const MAX_LENGTH := 42

const _DATA_BYTES := 44
const _CHECK_BYTES := 26
# What the standard gives for medium error correction and the first mask.
const _FORMAT := 0b101010000010010


## Returns an image with one pixel for every square and a white border, or null
## when the text is too long.
static func create_image(text: String) -> Image:
	var bytes := text.to_utf8_buffer()
	if bytes.size() > MAX_LENGTH:
		return null
	var image := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_L8)
	# The squares of the patterns that every code has. The data goes around them.
	var used := BitMap.new()
	used.create(Vector2i(SIZE, SIZE))
	_draw_patterns(image, used)
	var data := _pack(bytes)
	data.append_array(_get_check_bytes(data))
	_draw_data(image, used, data)
	var result := Image.create_empty(SIZE + 8, SIZE + 8, false, Image.FORMAT_L8)
	result.fill(Color.WHITE)
	result.blit_rect(image, Rect2i(0, 0, SIZE, SIZE), Vector2i(4, 4))
	return result


static func _draw_patterns(image: Image, used: BitMap) -> void:
	# The large squares in three corners, with their white border.
	for corner: Vector2i in [Vector2i(3, 3), Vector2i(SIZE - 4, 3), Vector2i(3, SIZE - 4)]:
		_draw_rings(image, used, corner, 4, [0, 1, 3])
	# The small square in the last corner.
	_draw_rings(image, used, Vector2i(SIZE - 7, SIZE - 7), 2, [0, 2])
	for i in range(8, SIZE - 8):
		_set_square(image, used, Vector2i(i, 6), i % 2 == 0)
		_set_square(image, used, Vector2i(6, i), i % 2 == 0)
	# The format, twice.
	for i in 15:
		var is_dark := bool(_FORMAT >> i & 1)
		var row := i if i < 6 else i + 1 if i < 8 else SIZE - 15 + i
		var column := SIZE - 1 - i if i < 8 else 7 if i == 8 else 14 - i
		_set_square(image, used, Vector2i(8, row), is_dark)
		_set_square(image, used, Vector2i(column, 8), is_dark)
	_set_square(image, used, Vector2i(8, SIZE - 8), true)


static func _draw_rings(image: Image, used: BitMap, middle: Vector2i, radius: int, dark_rings: Array[int]) -> void:
	for y in range(-radius, radius + 1):
		for x in range(-radius, radius + 1):
			var at := middle + Vector2i(x, y)
			if Rect2i(0, 0, SIZE, SIZE).has_point(at):
				_set_square(image, used, at, maxi(absi(x), absi(y)) in dark_rings)


static func _set_square(image: Image, used: BitMap, at: Vector2i, is_dark: bool) -> void:
	image.set_pixelv(at, Color.BLACK if is_dark else Color.WHITE)
	used.set_bitv(at, true)


# Adds the kind of data and its length, and fills up the rest.
static func _pack(bytes: PackedByteArray) -> PackedByteArray:
	var data := PackedByteArray()
	# Everything moves up half a byte, because the kind takes only four bits.
	var before := 0b0100
	for byte: int in [bytes.size()] + Array(bytes) + [0]:
		data.append(before << 4 | byte >> 4)
		before = byte & 0b1111
	var filler := 0xEC
	while data.size() < _DATA_BYTES:
		data.append(filler)
		filler ^= 0xEC ^ 0x11
	return data


# Reed-Solomon codes, so a reader can repair what it cannot see well.
static func _get_check_bytes(data: PackedByteArray) -> PackedByteArray:
	var divisor := PackedByteArray([1])
	var root := 1
	for i in _CHECK_BYTES:
		divisor.append(0)
		for j in range(divisor.size() - 1, 0, -1):
			divisor[j] ^= _multiply(divisor[j - 1], root)
		root = _multiply(root, 2)
	var rest := data.duplicate()
	rest.resize(data.size() + _CHECK_BYTES)
	for i in data.size():
		var factor := rest[i]
		for j in divisor.size():
			rest[i + j] ^= _multiply(divisor[j], factor)
	return rest.slice(data.size())


static func _multiply(a: int, b: int) -> int:
	var result := 0
	while b:
		if b & 1:
			result ^= a
		a <<= 1
		if a & 0x100:
			a ^= 0x11D
		b >>= 1
	return result


# The bits go up and down through columns of two squares, from the right.
static func _draw_data(image: Image, used: BitMap, data: PackedByteArray) -> void:
	var bit := 0
	var goes_up := true
	for right: int in [28, 26, 24, 22, 20, 18, 16, 14, 12, 10, 8, 5, 3, 1]:
		for step in SIZE:
			var y := SIZE - 1 - step if goes_up else step
			for x: int in [right, right - 1]:
				if used.get_bit(x, y):
					continue
				var is_dark := bit < data.size() * 8 and bool(data[bit / 8] >> (7 - bit % 8) & 1)
				bit += 1
				# The mask breaks up large areas of one color.
				if (x + y) % 2 == 0:
					is_dark = not is_dark
				image.set_pixel(x, y, Color.BLACK if is_dark else Color.WHITE)
		goes_up = not goes_up
