extends Node3D

const U = preload("res://util.gd")
const Buddy = preload("res://buddy.gd")
const Chat = preload("res://chat.gd")
const HOLD_HEIGHT := 1.5
const ZOOM_MIN := 0.3
const ZOOM_MAX := 1.6
const CLOSE_ZOOM := 0.45  # closer than this = Mochi notices the giant eye
const STACK_SPOT := Vector3(4, 0, -3)

var buddy: Buddy
var cam: Camera3D
var focus := Vector3.ZERO
var zoom := 1.0
var hovered := false
var tower_hovered := false
var pebbles: Array[Node3D] = []
const REACT_COOLDOWN := 4.0
var last_react := -99.0
var reacting := false  # in-flight request is a game-event reaction, not chat
var react_fallback := ""
var queued_text := ""  # chat typed while a reaction was in flight
var pressing := false  # left button down on Mochi, not yet a drag
var press_pos := Vector2.ZERO
var grabbing := false
var last_hold := Vector3.ZERO
var throw_vel := Vector3.ZERO
var chat: Chat
var hud: Label
var chat_box: LineEdit
var log_label: Label
var log_lines: Array[String] = []
var log_fade: Tween

func _ready() -> void:
	assert(_spring_settles(), "squash spring doesn't settle")
	assert(Chat.parse("[happy|spin] Hi!").action == "spin")
	assert(Chat.parse("[angy] hmph").face == "angry")
	assert(Chat.parse("[weird|dance] yo").face == "neutral")
	assert(Chat.parse("no tag here").text == "no tag here")
	assert(Chat.parse("[happy|hop] Yay!\n\n[sad|none] boo").text == "Yay!")
	_build_world()

	cam = Camera3D.new()
	cam.fov = 50
	add_child(cam)
	cam.current = true

	buddy = Buddy.new()
	buddy.position = Vector3(0, 1, 0)
	buddy.cam = cam
	buddy.pebbles = pebbles
	buddy.stack_spot = STACK_SPOT
	add_child(buddy)

	var ui := CanvasLayer.new()
	add_child(ui)
	hud = Label.new()
	hud.position = Vector2(16, 12)
	hud.add_theme_font_size_override("font_size", 20)
	hud.add_theme_constant_override("outline_size", 6)
	hud.add_theme_color_override("font_outline_color", Color(0.3, 0.2, 0.4))
	ui.add_child(hud)

	chat = Chat.new()
	add_child(chat)
	chat.replied.connect(_on_reply)
	chat.failed.connect(_on_fail)
	buddy.event.connect(chat.note)
	buddy.reacted.connect(_on_buddy_reacted)

	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(box)
	box.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	box.anchor_right = 0.4  # small corner log, keeps the view clear
	box.offset_left = 12
	box.offset_right = 0
	box.offset_top = -130
	box.offset_bottom = -12
	log_label = Label.new()
	log_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	log_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	log_label.add_theme_font_size_override("font_size", 13)
	log_label.add_theme_constant_override("outline_size", 4)
	log_label.clip_text = true
	log_label.add_theme_color_override("font_outline_color", Color(0.3, 0.2, 0.4))
	box.add_child(log_label)
	chat_box = LineEdit.new()
	chat_box.placeholder_text = "Say something to Mochi...  (Enter send · Esc close)"
	chat_box.visible = false
	chat_box.text_submitted.connect(_on_submit)
	chat_box.gui_input.connect(_on_chat_key)
	box.add_child(chat_box)
	if not chat.has_key():
		_log("(No OpenRouter key yet. Press Enter and paste it; it starts with sk-or-)")

func _process(delta: float) -> void:
	# Camera floats above and lazily follows Mochi; frozen while dragging so the cursor stays put.
	if not grabbing:
		var b := buddy.global_position
		focus = focus.lerp(Vector3(b.x, 0, b.z), 1.0 - exp(-1.5 * delta))
	# Zoomed out = higher overview; zoomed in = lower, face-level so you see Mochi's expressions.
	var t := inverse_lerp(ZOOM_MIN, ZOOM_MAX, zoom)
	var pitch := deg_to_rad(lerpf(12.0, 38.0, t))
	var dist := 11.0 * zoom
	cam.global_position = focus + Vector3(0, sin(pitch) * dist + 0.6, cos(pitch) * dist)
	cam.look_at(focus + Vector3(0, 0.6, 0))
	buddy.cam_close = zoom < CLOSE_ZOOM and buddy.global_position.distance_to(focus) < 2.5

	var mp := get_viewport().get_mouse_position()
	var from := cam.project_ray_origin(mp)
	var dir := cam.project_ray_normal(mp)
	var ground = Plane(Vector3.UP, 0).intersects_ray(from, dir)
	buddy.cursor_valid = ground != null
	if ground != null:
		buddy.cursor_point = ground

	# Hover = cursor ray passes within Mochi's radius of its body center.
	var center := buddy.global_position + Vector3(0, 0.5, 0)
	hovered = not grabbing and (center - from).cross(dir).length() < 0.65
	buddy.set_hover(hovered or grabbing)
	var tc := buddy.tower_center()
	tower_hovered = not hovered and not grabbing and not buddy.stack.is_empty() \
		and (tc - from).cross(dir).length() < 0.4 + tc.y - STACK_SPOT.y

	if pressing and not grabbing and mp.distance_to(press_pos) > 8.0:
		grabbing = true
		pressing = false
		last_hold = center
		throw_vel = Vector3.ZERO
		buddy.grab()
	if grabbing and delta > 0.0:
		var hp = Plane(Vector3.UP, HOLD_HEIGHT).intersects_ray(from, dir)
		if hp != null:
			var v: Vector3 = (hp - last_hold) / delta
			throw_vel = throw_vel.lerp(v, 0.5)
			last_hold = hp
			buddy.hold(hp, v.length() * delta * 0.05)  # fast shaking fills the dizzy meter

	if grabbing:
		Input.set_default_cursor_shape(Input.CURSOR_DRAG)
	elif hovered or tower_hovered:
		Input.set_default_cursor_shape(Input.CURSOR_POINTING_HAND)
	else:
		Input.set_default_cursor_shape(Input.CURSOR_ARROW)

	hud.text = "Click pat · Drag grab & throw · Shake = dizzy · Right-click send Mochi · Scroll zoom · Enter talk\n♥ Friendship: %d   ◆ Tower: %d/%d" \
		% [buddy.affection, buddy.stack.size(), pebbles.size()]

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo \
			and event.keycode in [KEY_ENTER, KEY_KP_ENTER] and not chat_box.visible:
		chat_box.visible = true
		chat_box.grab_focus()
		buddy.start_talk()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				if event.pressed and hovered:
					pressing = true
					press_pos = event.position
				elif event.pressed and tower_hovered:
					buddy.topple()
				elif not event.pressed:
					if grabbing:
						grabbing = false
						buddy.release(throw_vel)
					elif pressing:
						buddy.pat()
					pressing = false
			MOUSE_BUTTON_RIGHT:
				if event.pressed and buddy.cursor_valid:
					buddy.go_to(buddy.cursor_point)
			MOUSE_BUTTON_WHEEL_UP:
				zoom = maxf(ZOOM_MIN, zoom - 0.1)
			MOUSE_BUTTON_WHEEL_DOWN:
				zoom = minf(ZOOM_MAX, zoom + 0.1)

func _on_chat_key(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		chat_box.accept_event()
		chat_box.release_focus()
		chat_box.visible = false

func _on_submit(text: String) -> void:
	text = text.strip_edges()
	chat_box.clear()
	if text.is_empty():
		return
	if not chat.has_key():
		if text.begins_with("sk-or-"):
			chat.set_key(text)
			_log("(Key saved. Say hi to Mochi!)")
		else:
			_log("(Paste your OpenRouter key first; it starts with sk-or-)")
		return
	_log("You: " + text)
	buddy.start_talk()
	if chat.busy:  # mid-reaction: send right after it lands
		queued_text = text
		return
	_send_chat(text)

func _send_chat(text: String) -> void:
	reacting = false
	buddy.think()
	chat.send(text, buddy.status())

## Big game moments: let the AI write Mochi's line. Falls back to the canned line
## without a key, while a request is in flight, or within the cooldown.
func _on_buddy_reacted(what: String, fallback: String) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if not chat.has_key() or chat.busy or now - last_react < REACT_COOLDOWN:
		buddy.say(fallback)
		chat.note(what)
		return
	last_react = now
	reacting = true
	react_fallback = fallback
	buddy.think("!")
	chat.send(what + " (react in one short line)", buddy.status())

func _on_reply(face: String, action: String, text: String) -> void:
	_log("Mochi: " + text)
	buddy.on_reply(face, action, text, not reacting)
	_flush_queue()

func _on_fail(reason: String) -> void:
	if reacting:
		push_warning("AI reaction failed: " + reason)
		buddy.on_error(react_fallback)
	else:
		_log("(Mochi couldn't hear you: %s)" % reason)
		buddy.on_error()
	_flush_queue()

func _flush_queue() -> void:
	reacting = false
	if queued_text:
		var t := queued_text
		queued_text = ""
		_send_chat(t)

func _log(line: String) -> void:
	log_lines.append(line)
	if log_lines.size() > 4:
		log_lines.pop_front()
	log_label.text = "\n".join(log_lines)
	# show, then fade out; Mochi's bubble is the main way to read replies
	if log_fade:
		log_fade.kill()
	log_label.modulate.a = 1.0
	log_fade = create_tween()
	log_fade.tween_property(log_label, "modulate:a", 0.0, 1.0).set_delay(6.0)

func _build_world() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.55, 0.75, 1.0)
	sky_mat.sky_horizon_color = Color(1.0, 0.85, 0.9)
	sky_mat.ground_horizon_color = Color(1.0, 0.85, 0.9)
	sky_mat.ground_bottom_color = Color(0.6, 0.8, 1.0)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 30, 0)
	sun.light_color = Color(1.0, 0.95, 0.9)
	sun.shadow_enabled = true
	add_child(sun)

	# Island: top surface at y = 0
	var island := CylinderMesh.new()
	island.top_radius = 22
	island.bottom_radius = 20
	island.height = 2
	var ground_shape := CylinderShape3D.new()
	ground_shape.radius = 22
	ground_shape.height = 2
	var ground := _static(ground_shape, Vector3(0, -1, 0), Vector3.ZERO)
	U.mesh(ground, island, Color(0.6, 0.88, 0.55))

	var water := PlaneMesh.new()
	water.size = Vector2(300, 300)
	U.mesh(self, water, Color(0.55, 0.8, 1.0), Vector3(0, -0.8, 0))

	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var leaf_colors := [Color(0.55, 0.85, 0.6), Color(1.0, 0.75, 0.85), Color(0.75, 0.9, 0.5)]
	for i in 12:
		var p := _ring_point(rng, 6.0, 19.0)
		var trunk := CylinderShape3D.new()
		trunk.radius = 0.3
		trunk.height = 2.0
		var tree := _static(trunk, p, Vector3(0, 1, 0))
		U.mesh(tree, U.cyl(0.25, 1.4), Color(0.7, 0.5, 0.35), Vector3(0, 0.7, 0))
		U.mesh(tree, U.sphere(1.0), leaf_colors[i % 3], Vector3(0, 2.0, 0))

	var flower_colors := [Color(1, 0.6, 0.7), Color(1, 0.95, 0.5), Color(0.8, 0.7, 1), Color.WHITE]
	for i in 50:
		U.mesh(self, U.sphere(0.12), flower_colors[i % 4], _ring_point(rng, 2.0, 20.0) + Vector3(0, 0.1, 0))
	for i in 8:  # decor rocks, no collision
		var rock := U.mesh(self, U.sphere(0.5), Color(0.75, 0.75, 0.8), _ring_point(rng, 4.0, 20.0))
		rock.scale = Vector3(1.0, 0.6, 0.8)

	# Mochi's tower spot + shiny pebbles to collect
	U.mesh(self, U.cyl(0.8, 0.04), Color(1.0, 0.8, 0.88), STACK_SPOT + Vector3(0, 0.02, 0))
	var pebble_colors := [Color(0.7, 0.85, 1.0), Color(1.0, 0.75, 0.8), Color(0.85, 0.75, 1.0), Color(1.0, 0.92, 0.6), Color(0.7, 0.95, 0.85)]
	for i in 8:
		var r := rng.randf_range(0.13, 0.2)
		var p := U.mesh(self, U.sphere(r), pebble_colors[i % pebble_colors.size()], _ring_point(rng, 3.0, 16.0) + Vector3(0, r * 0.6, 0))
		p.scale = Vector3(1.0, 0.6, 1.0)
		p.material_override.roughness = 0.15  # shiny!
		p.material_override.metallic = 0.3
		p.set_meta("r", r)
		pebbles.append(p)

func _static(shape: Shape3D, pos: Vector3, shape_offset: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	col.shape = shape
	col.position = shape_offset
	body.add_child(col)
	body.position = pos
	add_child(body)
	return body

func _ring_point(rng: RandomNumberGenerator, rmin: float, rmax: float) -> Vector3:
	var a := rng.randf() * TAU
	var r := rng.randf_range(rmin, rmax)
	return Vector3(cos(a) * r, 0, sin(a) * r)

func _spring_settles() -> bool:
	var s := Vector2(0.5, 0.0)
	for i in 300:
		s = U.spring(s.x, s.y, 1.0, 1.0 / 60.0)
	return absf(s.x - 1.0) < 0.01
