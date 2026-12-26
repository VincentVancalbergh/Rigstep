class_name ClothFit
extends RefCounted
## Finds skirts and capes, from the shape of the model.
##
## It follows the outside of the model down from the belt or the shoulders.
## Where that suddenly ends or jumps inward, cloth ends and a leg or nothing is
## left. All lengths are in heights of the model.

const SAMPLES := 40000
## How far the outside is followed in one step.
const STEP := 0.012
## How wide the strip is that it follows, to both sides.
const STRIP := 0.02
## How far cloth can go out in one step. What is further out is something else.
const FLARE := 0.03
## Cloth can start this far below the belt or the shoulders, clear of the body.
const START := 0.06
## Further out than this is something else, such as a hand.
const FURTHEST := 0.3
## The outside jumps in at least this far at a hem.
const HEM := 0.028
## Cloth hangs at least this far below the hips. The body itself goes on for a
## bit too.
const BELOW_HIPS := 0.16
## A short skirt can end higher when it stands out this far there. The body curves
## back to the crotch.
const SHORT := 0.05
const STANDS_OUT := 0.05
## An edge around a leg this far below the hem in the middle belongs to a boot.
const BOOT := 0.12
## How much higher the sides of a cape can end than its middle.
const UNEVEN := 0.25
const FLOOR := 0.06
## How far the bones are below the surface.
const DEPTH := 0.008


## A line down the outside of the model.
class Fall:
	var points: PackedVector3Array
	## False when it went on to the floor.
	var has_hem := false
	## How far out it ends.
	var width := 0.0

	func get_bottom() -> float:
		return points[-1].y if points else INF


var _samples := PackedVector3Array()
var _height := 0.0
var _floor := 0.0


## The points in [param skipped] do not count, such as those of the arms and
## the tail.
func _init(mesh: MeshPoints, skipped: Dictionary) -> void:
	mesh.connect_points()
	if mesh.triangles.is_empty():
		return
	var bounds := AABB(mesh.points[0], Vector3.ZERO)
	for point in mesh.points:
		bounds = bounds.expand(point)
	_height = bounds.size.y
	_floor = bounds.position.y
	var total := 0.0
	for i in range(0, mesh.triangles.size(), 3):
		var a := mesh.points[mesh.triangles[i]]
		total += (mesh.points[mesh.triangles[i + 1]] - a).cross(mesh.points[mesh.triangles[i + 2]] - a).length() / 2.0
	var spacing := maxf(sqrt(total / SAMPLES), 0.000001)
	for i in range(0, mesh.triangles.size(), 3):
		if skipped.has(mesh.triangles[i]) or skipped.has(mesh.triangles[i + 1]) or skipped.has(mesh.triangles[i + 2]):
			continue
		var a := mesh.points[mesh.triangles[i]]
		var ab := mesh.points[mesh.triangles[i + 1]] - a
		var ac := mesh.points[mesh.triangles[i + 2]] - a
		var steps := maxi(ceili(maxf(maxf(ab.length(), ac.length()), (ac - ab).length()) / spacing), 1)
		for u in steps:
			for v in steps - u:
				_samples.append(a + ab * ((u + 1.0 / 3.0) / steps) + ac * ((v + 1.0 / 3.0) / steps))


## Lines from the belt to the hem: the front and the back, and three around every
## leg. The places of each leg are its hip, knee and foot. Without
## [param has_back], something else hangs over the back. A loincloth has no lines
## around the legs. Empty when there is no skirt.
func find_skirt(hips: Vector3, legs: Array[PackedVector3Array], has_back := true) -> Array[PackedVector3Array]:
	var found: Array[PackedVector3Array] = []
	# Where the hem is at the front and the back.
	var hems := {Vector3.BACK: INF, Vector3.FORWARD: INF}
	for direction: Vector3 in hems:
		if direction == Vector3.FORWARD and not has_back:
			continue
		var fall := _follow([hips], direction, hips.y)
		var length := (hips.y - fall.get_bottom()) / _height
		if length > BELOW_HIPS or length > SHORT and fall.has_hem and fall.width > STANDS_OUT * _height:
			hems[direction] = fall.get_bottom()
			found.append(fall.points)
	# Between the legs it is easy to see whether there is a skirt. Around them,
	# the outside can be the leg itself.
	if found.is_empty():
		return found
	var lowest := minf(hems[Vector3.BACK], hems[Vector3.FORWARD])
	# A coat or a cape can reach the floor at the back only.
	hems[Vector3.RIGHT] = maxf(hems[Vector3.BACK], hems[Vector3.FORWARD]) if has_back else hems[Vector3.BACK]
	hems[Vector3.LEFT] = hems[Vector3.RIGHT]
	for leg in legs:
		var outward := Vector3.RIGHT if leg[0].x > hips.x else Vector3.LEFT
		for direction: Vector3 in [Vector3.BACK, outward, Vector3.FORWARD]:
			if direction == Vector3.FORWARD and not has_back:
				continue
			var fall := _follow(leg, direction, hips.y)
			# Lower than the rest, it is the edge of a boot.
			if _is_cloth(fall, hems[direction]) and fall.get_bottom() < hips.y - SHORT * _height and fall.get_bottom() > lowest - BOOT * _height:
				found.append(fall.points)
	return found


## Lines from the shoulders to the hem: the middle, and one to each side of it.
## Empty when there is no cape.
func find_cape(shoulder: Vector3, hips: Vector3) -> Array[PackedVector3Array]:
	var found: Array[PackedVector3Array] = []
	var top := Vector3(hips.x, shoulder.y, shoulder.z)
	var middle := _follow([top], Vector3.FORWARD, shoulder.y)
	var bottom := (middle.get_bottom() - hips.y) / _height
	# Without a cape, the back ends just below the hips.
	if is_inf(bottom) or bottom > -BELOW_HIPS and (bottom < 0.05 or middle.points.size() < 5):
		return found
	found.append(middle.points)
	for side: float in [1.0, -1.0]:
		# A narrow cape does not reach the shoulders.
		for part: float in [0.9, 0.6]:
			var width := absf(shoulder.x - hips.x) * part
			var fall := _follow([top + Vector3(width * side, 0, 0)], Vector3.FORWARD, shoulder.y)
			if _is_cloth(fall, middle.get_bottom()) and fall.get_bottom() < middle.get_bottom() + UNEVEN * _height:
				found.append(fall.points)
				break
	return found


# Next to the middle, cloth has a hem, or reaches the floor like the middle does.
func _is_cloth(fall: Fall, middle_bottom: float) -> bool:
	if fall.points.size() < 5:
		return false
	return fall.has_hem or middle_bottom < _floor + FLOOR * _height


# Follows the outside down from a height, seen from a line that goes down through
# [param centers].
func _follow(centers: PackedVector3Array, direction: Vector3, top: float) -> Fall:
	var across := direction.cross(Vector3.UP)
	var step := STEP * _height
	var middles := PackedVector3Array()
	var levels: Array[PackedFloat32Array] = []
	for i in ceili((top - _floor) / step):
		middles.append(_get_at_height(centers, top - (i + 0.5) * step))
		levels.append(PackedFloat32Array())
	for sample in _samples:
		var level := floori((top - sample.y) / step)
		if level < 0 or level >= levels.size():
			continue
		var offset := sample - middles[level]
		var out := offset.dot(direction)
		if out > 0.0 and absf(offset.dot(across)) < STRIP * _height:
			levels[level].append(out)
	var fall := Fall.new()
	var outside := FURTHEST * _height
	var missing := 0
	for i in levels.size():
		var next := -1.0
		var limit := outside + FLARE * _height * (missing + 1)
		if i * STEP < START:
			limit = FURTHEST * _height
		for out in levels[i]:
			if out < limit:
				next = maxf(next, out)
		if next < 0.0 or (fall.points and next < outside - HEM * _height):
			missing += 1
			if missing < 3 or fall.points.is_empty():
				continue
			fall.has_hem = true
			break
		missing = 0
		outside = next
		fall.points.append(middles[i] + direction * (outside - DEPTH * _height))
	fall.width = outside
	_smooth(fall.points)
	return fall


func _get_at_height(line: PackedVector3Array, y: float) -> Vector3:
	var at := line[-1]
	if y >= line[0].y:
		at = line[0]
	else:
		for i in range(1, line.size()):
			if line[i].y <= y:
				at = line[i - 1].lerp(line[i], inverse_lerp(line[i - 1].y, line[i].y, y))
				break
	at.y = y
	return at


func _smooth(points: PackedVector3Array) -> void:
	var old := points.duplicate()
	for i in points.size():
		var reach := mini(3, mini(i, points.size() - 1 - i))
		var sum := Vector3.ZERO
		for j in range(i - reach, i + reach + 1):
			sum += old[j]
		points[i] = sum / (reach * 2 + 1)
