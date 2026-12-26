class_name Painter
extends Node
## Paints the weights of one bone on the model, with a brush or a lasso.

## Comes with the paint on every changed point, before and after, for
## [method show_painted].
signal painted(action: String, before: Dictionary, after: Dictionary)

## The part of the brush that paints with full strength.
const HARD_PART := 0.3
## How far apart the steps of a stroke are, in times the size of the brush.
const STEP := 0.33
const MAX_STEPS := 40
## How far a stroke can jump, in times the size of the brush.
const MAX_JUMP := 6.0
## How far a model may be from symmetrical, in times its height.
const MIRROR_TOLERANCE := 0.02
## The shortest distance between two points of the lasso, in pixels.
const LASSO_STEP := 4.0
## How far from the line the border of a selection can snap, in times the size of
## the selection.
const SNAP_REACH := 0.2
const SNAP_STEPS := 4
## Snapping also takes what lies just behind the visible side, such as the rim
## and the inside of a plate. This is in times the height of the model.
const SNAP_DEPTH := 0.03

@export var camera: FlyCamera
@export var model: Model
@export var rig: Rig
@export var skinner: Skinner
@export var weight_view: WeightView
@export var panel: PaintPanel
@export var mirror: BaseButton

## The bone to paint, or -1 when painting is off.
var bone := -1:
	set(value):
		bone = value
		_is_hover_outdated = true
		_show_selection()

var _surface: PaintSurface
var _edges: EdgeSnapper
var _is_painting := false
var _is_drawing_lasso := false
var _is_sliding := false
var _is_hover_outdated := false
var _is_weight_outdated := false
# The last place that the stroke painted, and the mouse at that moment.
var _last_spot: PaintSurface.Spot
var _last_mouse: Vector2
var _mouse: Vector2
# What was there before the current stroke.
var _before := {}
# For every bone: how much of the brush went over every point in this stroke.
var _strokes := {}
# The points in the lasso, and those on the other side of the body.
var _selected := {}
var _selected_twins := {}

@onready var lasso: Line2D = %Lasso


func _ready() -> void:
	rig.skeleton_updated.connect(_on_pose_changed)
	panel.changed.connect(_on_panel_changed)
	panel.weight_drag_started.connect(_on_weight_drag_started)
	panel.weight_changed.connect(_on_weight_changed)
	panel.weight_drag_ended.connect(_on_weight_drag_ended)
	panel.rigid_pressed.connect(_on_rigid_pressed)
	panel.release_pressed.connect(_on_release_pressed)


func _process(_delta: float) -> void:
	if bone < 0:
		return
	if _is_weight_outdated:
		_is_weight_outdated = false
		_set_selected_weight(panel.get_weight())
	if _is_hover_outdated and not _is_drawing_lasso:
		_is_hover_outdated = false
		_show_hover(_mouse)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and _is_painting:
		_continue_stroke(event.position)
	elif event is InputEventMouseMotion and _is_drawing_lasso:
		_extend_lasso(event.position)
	elif event.is_action_released("select") and is_busy():
		_finish()
	elif bone < 0:
		return
	elif event.is_action_pressed("brush_larger", true):
		panel.change_size(1)
	elif event.is_action_pressed("brush_smaller", true):
		panel.change_size(-1)
	elif event.is_action_pressed("select") and not Input.is_action_pressed("orbit") and not camera.is_flying():
		if panel.tool == PaintPanel.Tool.LASSO:
			_start_lasso(event.position)
		else:
			_start_stroke(event.position)
		# The joints in front of the model must not take this click.
		get_viewport().set_input_as_handled()
	if event is InputEventMouse:
		_mouse = event.position
		_is_hover_outdated = true


## True while the user makes a stroke, draws a lasso or drags the weight.
func is_busy() -> bool:
	return _is_painting or _is_drawing_lasso or _is_sliding


## Call this when the model gets other weights than those painted here.
func forget() -> void:
	bone = -1
	_surface = null
	_edges = null
	_selected.clear()
	_selected_twins.clear()
	panel.show_selection(0, 0, 0.0)


## Shows weights that were painted before, to undo or redo a stroke.
func show_painted(paint: Dictionary) -> void:
	skinner.weights.restore(paint)
	skinner.show_painted(model, rig)
	weight_view.update_points(paint.keys())
	_on_weights_changed()
	_show_selection()


func _on_pose_changed() -> void:
	# During a stroke, the model that was there at the start is good enough.
	if _surface and not _is_painting:
		_surface.outdated = true
	_is_hover_outdated = true


# At rest, the weights do not change the shape of the model.
func _on_weights_changed() -> void:
	if rig.is_posed():
		_on_pose_changed()
	_is_hover_outdated = true


func _on_panel_changed() -> void:
	if panel.tool != PaintPanel.Tool.LASSO:
		_selected.clear()
		_selected_twins.clear()
		_show_selection()
	_is_hover_outdated = true


func _get_surface() -> PaintSurface:
	if _surface == null:
		_surface = PaintSurface.new(skinner.weights, rig)
	return _surface


func _pick(mouse: Vector2) -> PaintSurface.Spot:
	return _get_surface().pick(camera.project_ray_origin(mouse), camera.project_ray_normal(mouse))


func _get_height() -> float:
	return model.get_bounds().size.y


func _get_radius() -> float:
	return panel.get_brush_size() * _get_height()


# The places to paint, each with its own bone: one, or two with mirroring.
func _get_targets(spot: PaintSurface.Spot) -> Array[Array]:
	var targets: Array[Array] = [[spot, bone]]
	if mirror.button_pressed:
		var other := _get_surface().mirror(spot, _get_height() * MIRROR_TOLERANCE)
		if other:
			targets.append([other, _get_twin_bone()])
	return targets


func _get_twin_bone() -> int:
	var twin := rig.get_twin(bone)
	return bone if twin < 0 else twin


# --- Hover area ---


func _show_hover(mouse: Vector2) -> void:
	if panel.tool == PaintPanel.Tool.LASSO:
		weight_view.set_brush([], 0.0)
		_show_selection()
		return
	var spot: PaintSurface.Spot = null
	if not camera.is_flying() and get_viewport().gui_get_hovered_control() == null:
		spot = _pick(mouse)
	if spot == null:
		weight_view.set_brush([], 0.0)
		weight_view.set_marks({})
		return
	var marks := {}
	var centers: Array[Vector3] = []
	for target in _get_targets(spot):
		var place: PaintSurface.Spot = target[0]
		centers.append(place.position)
		# The edge of the brush shows only where the brush paints.
		for point: int in _get_surface().spread(place, _get_radius() * 1.2):
			marks[point] = Vector2(0.0, 1.0)
		for point in place.points:
			marks[point] = Vector2(0.0, 1.0)
		# During a stroke, the weights themselves matter more.
		if _is_painting:
			continue
		var hops := _get_surface().get_hops(place.points[0], panel.get_hover_area())
		for point: int in hops:
			var mark: Vector2 = marks.get(point, Vector2.ZERO)
			mark.x = maxf(mark.x, 1.0 - float(hops[point]) / (panel.get_hover_area() + 1))
			marks[point] = mark
	weight_view.set_marks(marks)
	weight_view.set_brush(centers, _get_radius())


# --- Brush ---


func _start_stroke(mouse: Vector2) -> void:
	var spot := _pick(mouse)
	if spot == null:
		return
	_is_painting = true
	_before.clear()
	_strokes.clear()
	_last_spot = spot
	_last_mouse = mouse
	_paint_at(spot)


# Follows the mouse in small steps, so a fast stroke has no holes.
func _continue_stroke(mouse: Vector2) -> void:
	var depth := maxf(-camera.to_local(_get_surface().posed_points[_last_spot.points[0]]).z, 0.001)
	var pixels := camera.unproject_position(camera.global_position - camera.global_basis.z * depth + camera.global_basis.x * _get_radius()) \
			- camera.unproject_position(camera.global_position - camera.global_basis.z * depth)
	var steps := clampi(ceili(_last_mouse.distance_to(mouse) / maxf(pixels.x * STEP, 2.0)), 1, MAX_STEPS)
	var from := _last_mouse
	for i in steps:
		var spot := _pick(from.lerp(mouse, float(i + 1) / steps))
		if spot and _can_reach(spot):
			_paint_at(spot)
			_last_spot = spot
	_last_mouse = mouse


# A stroke stays on the part of the model where it is, also when the mouse
# passes over something else.
func _can_reach(spot: PaintSurface.Spot) -> bool:
	var jump := _last_spot.position.distance_to(spot.position)
	return jump < _get_radius() * MAX_JUMP and _get_surface().is_connected_to(_last_spot, spot)


func _paint_at(spot: PaintSurface.Spot) -> void:
	var changed := {}
	for target in _get_targets(spot):
		var amounts := _get_amounts(target[0])
		if panel.tool == PaintPanel.Tool.SMOOTH:
			_smooth(amounts, target[1], changed)
		else:
			_add(amounts, target[1], changed)
	_show_changed(changed.keys())


# How strong the brush is at every point, from 0 to 1.
func _get_amounts(spot: PaintSurface.Spot) -> Dictionary:
	var radius := _get_radius()
	var amounts := _get_surface().spread(spot, radius)
	for point: int in amounts:
		amounts[point] = 1.0 - smoothstep(HARD_PART, 1.0, amounts[point] / radius)
	# In a rough mesh, a small brush can fall between the points.
	if amounts.size() == 1:
		amounts[spot.points[0]] = 1.0
	return amounts


# One stroke never adds more than the strength, however often it passes.
func _add(amounts: Dictionary, target: int, changed: Dictionary) -> void:
	var stroke: Dictionary = _strokes.get_or_add(target, {})
	var strength := panel.get_strength()
	if panel.tool == PaintPanel.Tool.SUBTRACT:
		strength = -strength
	for point: int in amounts:
		if amounts[point] <= stroke.get(point, 0.0):
			continue
		stroke[point] = amounts[point]
		_remember(point)
		skinner.weights.restore({point: _before[point]})
		for other: int in _strokes:
			if _strokes[other].has(point):
				var weight := skinner.weights.get_weight(point, other)
				skinner.weights.set_weight(point, other, clampf(weight + strength * _strokes[other][point], 0.0, 1.0))
		changed[point] = true


func _smooth(amounts: Dictionary, target: int, changed: Dictionary) -> void:
	var weights := skinner.weights
	var smoothed := {}
	for point: int in amounts:
		var neighbours := weights.mesh.neighbours[point]
		if neighbours.is_empty():
			continue
		var sum := 0.0
		for other in neighbours:
			sum += weights.get_weight(other, target)
		smoothed[point] = lerpf(weights.get_weight(point, target), sum / neighbours.size(), amounts[point] * panel.get_strength())
	for point: int in smoothed:
		_remember(point)
		weights.set_weight(point, target, smoothed[point])
		changed[point] = true


func _remember(point: int) -> void:
	if not _before.has(point):
		_before.merge(skinner.weights.get_painted([point]))


func _show_changed(points: Array) -> void:
	weight_view.update_points(points)
	if rig.is_posed():
		skinner.show_live(rig, points)


func _finish() -> void:
	if _is_drawing_lasso:
		_close_lasso()
		return
	_is_painting = false
	_record("Smooth Weights" if panel.tool == PaintPanel.Tool.SMOOTH else "Paint Weights")


func _record(action: String) -> void:
	var after := skinner.weights.get_painted(_before.keys())
	if after != _before:
		skinner.show_painted(model, rig)
		painted.emit(action, _before.duplicate(), after)
	_before.clear()
	_on_weights_changed()


# --- Lasso ---


func _start_lasso(mouse: Vector2) -> void:
	_is_drawing_lasso = true
	lasso.points = [mouse]


func _extend_lasso(mouse: Vector2) -> void:
	if lasso.points[-1].distance_to(mouse) >= LASSO_STEP:
		lasso.add_point(mouse)


func _close_lasso() -> void:
	_is_drawing_lasso = false
	var outline := lasso.points
	lasso.clear_points()
	_selected.clear()
	_selected_twins.clear()
	if outline.size() > 2:
		_select(outline)
	_show_selection()


func _select(outline: PackedVector2Array) -> void:
	var surface := _get_surface()
	# Makes sure that the points are those of the current pose.
	surface.pick(camera.global_position, Vector3.UP)
	var bounds := Rect2(outline[0], Vector2.ZERO)
	for corner in outline:
		bounds = bounds.expand(corner)
	if panel.snaps_to_edges():
		_select_snapped(outline, bounds)
		if mirror.button_pressed and not _selected.is_empty():
			_select_twins()
		return
	var tolerance := _get_height() * 0.002
	for point in surface.posed_points.size():
		var position := surface.posed_points[point]
		if camera.is_position_behind(position):
			continue
		var on_screen := camera.unproject_position(position)
		if bounds.has_point(on_screen) and Geometry2D.is_point_in_polygon(on_screen, outline) \
				and (panel.selects_through() or surface.is_in_sight(point, camera.global_position, tolerance)):
			_selected[point] = true
	if mirror.button_pressed and not _selected.is_empty():
		_select_twins()


# Everything well within the line is selected. What is near the line depends on
# where the model has an edge.
func _select_snapped(outline: PackedVector2Array, bounds: Rect2) -> void:
	var surface := _get_surface()
	var reach := minf(bounds.size.x, bounds.size.y) * SNAP_REACH
	# From large to small, with the line itself in the middle.
	var rings: Array[Array] = []
	for i in range(SNAP_STEPS, -SNAP_STEPS - 1, -1):
		rings.append(Geometry2D.offset_polygon(outline, reach * i / SNAP_STEPS) if i else [outline])
	var unsure := {}
	for point in surface.posed_points.size():
		var position := surface.posed_points[point]
		if camera.is_position_behind(position):
			continue
		var on_screen := camera.unproject_position(position)
		if not bounds.grow(reach).has_point(on_screen):
			continue
		var depth := 0
		while depth < rings.size() and rings[depth].any(func(ring: PackedVector2Array) -> bool: return Geometry2D.is_point_in_polygon(on_screen, ring)):
			depth += 1
		if depth == 0 or not (panel.selects_through() or surface.is_in_sight(point, camera.global_position, _get_height() * SNAP_DEPTH)):
			continue
		if depth == rings.size():
			_selected[point] = true
		else:
			unsure[point] = 1.0 - absf(depth - SNAP_STEPS - 0.5) / SNAP_STEPS
	if _edges == null:
		_edges = EdgeSnapper.new(skinner.weights.mesh, model)
	for point in _edges.snap(_selected, unsure):
		_selected[point] = true


# Every point whose mirrored place is in the selection. The two sides of a model
# do not always have the same points.
func _select_twins() -> void:
	var points := skinner.weights.mesh.points
	var tolerance := _get_height() * MIRROR_TOLERANCE
	var area := AABB(rig.mirror_position(points[_selected.keys()[0]]), Vector3.ZERO)
	for point: int in _selected:
		area = area.expand(rig.mirror_position(points[point]))
	area = area.grow(tolerance)
	for point in points.size():
		if area.has_point(points[point]):
			var twin := _get_surface().find_nearest(rig.mirror_position(points[point]), tolerance)
			if _selected.has(twin):
				_selected_twins[point] = true


func _show_selection() -> void:
	if bone < 0 or skinner.weights == null or panel.tool != PaintPanel.Tool.LASSO:
		panel.show_selection(0, 0, 0.0)
		return
	var marks := {}
	var sum := 0.0
	var rigid_count := 0
	for point: int in _selected_twins:
		marks[point] = Vector2(1.0, 0.0)
	for point: int in _selected:
		marks[point] = Vector2(1.0, 0.0)
		sum += skinner.weights.get_weight(point, bone)
		rigid_count += int(skinner.weights.is_rigid(point))
	weight_view.set_marks({} if _is_sliding else marks)
	if not _is_sliding:
		panel.show_selection(_selected.size(), rigid_count, sum / maxi(_selected.size(), 1))


func _on_weight_drag_started() -> void:
	_is_sliding = true
	_before.clear()
	# The weights have to be visible now.
	_show_selection()


func _on_weight_changed() -> void:
	_is_weight_outdated = true


func _on_weight_drag_ended() -> void:
	if _is_weight_outdated:
		_is_weight_outdated = false
		_set_selected_weight(panel.get_weight())
	_is_sliding = false
	_record("Set Weights")
	_show_selection()


func _set_selected_weight(weight: float) -> void:
	var bones := _get_selected_bones()
	for point: int in bones:
		_remember(point)
		skinner.weights.restore({point: _before[point]})
		skinner.weights.set_weight(point, bones[point], weight)
	_show_changed(bones.keys())


func _on_rigid_pressed() -> void:
	_before.clear()
	var bones := _get_selected_bones()
	for point: int in bones:
		_remember(point)
		skinner.weights.make_rigid(point, bones[point])
	_show_changed(bones.keys())
	_record("Make Rigid")
	_show_selection()


func _on_release_pressed() -> void:
	_before.clear()
	var points := _get_selected_bones().keys()
	for point: int in points:
		_remember(point)
		skinner.weights.release(point)
	_show_changed(points)
	_record("Release")
	_show_selection()


# The bone that each selected point is for.
func _get_selected_bones() -> Dictionary:
	var bones := {}
	for point: int in _selected_twins:
		bones[point] = _get_twin_bone()
	for point: int in _selected:
		# A lasso over both sides of the body: every side has its own bone.
		if not bones.has(point) or _is_on_side_of(bone, point):
			bones[point] = bone
	return bones


func _is_on_side_of(side_bone: int, point: int) -> bool:
	var position := skinner.weights.mesh.points[point]
	var joint := rig.joint_positions[side_bone]
	return joint.distance_to(position) <= joint.distance_to(rig.mirror_position(position))
