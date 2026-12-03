extends CharacterBody3D

signal event(text: String)  # things that happened, for Mochi's chat memory
## Big moment: main asks the AI for a line, or says `fallback` if it can't.
signal reacted(event_text: String, fallback: String)

const U = preload("res://util.gd")
const JELLY = preload("res://jelly.gdshader")
const INK := Color(0.08, 0.06, 0.12)

enum { WANDER, FOLLOW, HAPPY, SLEEP, TALK, GRABBED, DIZZY, COLLECT }
const STATE_NAMES := {
	WANDER: "wandering around the island", FOLLOW: "following the sky friend's pointing finger",
	HAPPY: "doing a happy spin", SLEEP: "napping", TALK: "chatting with the sky friend",
	GRABBED: "being held up in the air by the sky friend", DIZZY: "super dizzy",
	COLLECT: "collecting pebbles for your tower",
}

# eye: openness · curve: mouth smile(+)/frown(-) · brow: tilt (+ angry V, - sad) · wobble/speed: jelly · tint: body color
const FACES := {
	"neutral": {"eye": 1.0, "curve": 4.0, "width": 0.14, "brow": 0.0, "brows": false, "wobble": 0.035, "speed": 5.0, "tint": Color(1.0, 0.7, 0.85)},
	"happy": {"eye": 0.3, "curve": 8.0, "width": 0.18, "brow": 0.0, "brows": false, "wobble": 0.07, "speed": 7.0, "tint": Color(1.0, 0.72, 0.85)},
	"sad": {"eye": 0.85, "curve": -8.0, "width": 0.12, "brow": -0.45, "brows": true, "wobble": 0.015, "speed": 2.0, "tint": Color(0.82, 0.75, 0.98)},
	"angry": {"eye": 0.65, "curve": -6.0, "width": 0.12, "brow": 0.5, "brows": true, "wobble": 0.03, "speed": 14.0, "tint": Color(1.0, 0.5, 0.5)},
	"poker": {"eye": 0.45, "curve": 0.0, "width": 0.1, "brow": 0.0, "brows": true, "wobble": 0.0, "speed": 5.0, "tint": Color(0.95, 0.75, 0.85)},
	"dizzy": {"eye": 1.1, "curve": -3.0, "width": 0.16, "brow": 0.0, "brows": false, "wobble": 0.08, "speed": 3.0, "tint": Color(0.9, 0.85, 0.75)},
}

const LINES := {
	"notice": ["Oh! Hi hi!", "Sky friend!", "Hewwo!", "!!"],
	"pet": ["Hehe~", "That tickles!", "More pats pls", "Wheee!", "I like you!"],
	"go": ["Coming!", "Over there? Okay!", "Boing boing!"],
	"bored": ["Ooh, what's over there?", "Gonna go explore~"],
	"wake": ["Huh?! I was sleeping...", "*yawn* ...hmph."],
	"grab": ["Wheee!", "Hey! Put me down!", "I'm flying!"],
	"dizzy_end": ["Hmph! Never again!", "...I saw three of you.", "My jelly is all sloshy..."],
	"pebble": ["Ooh, shiny!", "Pebble time!", "That one's mine!"],
	"stacked": ["Ta-da!", "Perfect fit!", "Taller!", "Hehe, so pretty"],
	"topple": ["MY TOWER!!", "Nooo! My pebbles!", "Why would you DO that?!"],
}
const CLOSE_REACTIONS := [
	["happy", "Hi up close! Hehe~"], ["poker", "...why are you so close."],
	["angry", "Personal space!!"], ["happy", "Boop? Is that your eye?"],
]

var cam: Camera3D
var cursor_point := Vector3.ZERO  # where the mouse points on the ground (set by main)
var cursor_valid := false
var hovered := false
var affection := 0

var state := WANDER
var state_time := 0.0
var target := Vector3.ZERO
var face_yaw := 0.0
var hop_cd := 0.0
var seen_cd := 0.0
var lonely := 0.0
var talk_t := 99.0
var thinking := false
var hold_target := Vector3.ZERO
var dizzy := 0.0  # shake meter while held; > 1 = dizzy
var pat_times: Array[float] = []
var sulk_until := 0.0
var cam_close := false  # set by main when zoomed right into Mochi's face
var close_t := 0.0

# pebble tower (pebbles + stack_spot set by main)
var pebbles: Array[Node3D] = []
var stack: Array[Node3D] = []
var stack_spot := Vector3.ZERO
var carrying: Node3D
var want_pebble: Node3D
var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")

var visual: Node3D
var body_mat: ShaderMaterial
var eyes: Array[Node3D] = []
var eye_spins: Array[Node3D] = []  # highlight pivots; spinning them = swirly dizzy eyes
var brows: Array[Node3D] = []
var mouth_dots: Array[Node3D] = []
var stars: Node3D
var bubble: Label3D
var bubble_t := 0.0

# animated face values, eased toward FACES[face]
var face := "neutral"
var face_t := 0.0
var eye_open := 1.0
var mouth_curve := 4.0
var mouth_width := 0.14
var brow_tilt := 0.0
var tint := Color(1.0, 0.7, 0.85)
var wobble := 0.035
var puff := 1.0
var blink_t := 2.0
var blink_left := 0.0
var tear_t := 0.0
var squash := 1.0
var squash_vel := 0.0

func _ready() -> void:
	var col := CollisionShape3D.new()
	var sh := SphereShape3D.new()
	sh.radius = 0.5
	col.shape = sh
	col.position.y = 0.5
	add_child(col)

	visual = Node3D.new()  # pivot at the bottom so squash keeps it grounded
	add_child(visual)
	var body := U.mesh(visual, U.sphere(0.6, 1.0), Color.WHITE, Vector3(0, 0.5, 0))
	body_mat = ShaderMaterial.new()
	body_mat.shader = JELLY
	body.material_override = body_mat

	var brow_mesh := BoxMesh.new()
	brow_mesh.size = Vector3(0.13, 0.025, 0.03)
	# Face parts are flattened and laid on the body surface so they read as painted on, not stuck out.
	for x in [-0.2, 0.2]:
		var eye := U.mesh(visual, U.sphere(0.1), INK)
		_stick(eye, x, 0.6, 0.015, Vector3(1, 1, 0.3))
		var spin := Node3D.new()
		eye.add_child(spin)
		U.mesh(spin, U.sphere(0.032), Color.WHITE, Vector3(0.035, 0.045, -0.08))
		eyes.append(eye)
		eye_spins.append(spin)
		var brow := U.mesh(visual, brow_mesh, INK)
		_stick(brow, x, 0.77, 0.01, Vector3.ONE)
		brows.append(brow)
		var blush := U.mesh(visual, U.sphere(0.08), Color(1.0, 0.45, 0.6))
		_stick(blush, x * 1.8, 0.45, 0.01, Vector3(1, 0.5, 0.25))

	# Mouth = a row of dots bent along a parabola, so one number morphs smile <-> frown.
	var mouth := Node3D.new()
	visual.add_child(mouth)
	_stick(mouth, 0.0, 0.42, 0.006, Vector3.ONE)
	for i in 13:
		mouth_dots.append(U.mesh(mouth, U.sphere(0.016), INK))

	U.mesh(visual, U.cyl(0.025, 0.2), Color(0.4, 0.75, 0.4), Vector3(0, 1.05, 0))
	U.mesh(visual, U.sphere(0.08), Color(0.5, 0.9, 0.5), Vector3(0, 1.18, 0))

	stars = Node3D.new()  # orbit the head while dizzy
	stars.position.y = 1.35
	stars.visible = false
	add_child(stars)
	for i in 3:
		var a := i * TAU / 3.0
		U.mesh(stars, U.sphere(0.07), Color(1.0, 0.9, 0.3), Vector3(cos(a) * 0.45, 0, sin(a) * 0.45))

	bubble = Label3D.new()
	bubble.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	bubble.no_depth_test = true
	bubble.font_size = 40
	bubble.outline_size = 12
	bubble.modulate = Color(0.35, 0.2, 0.4)
	bubble.outline_modulate = Color.WHITE
	bubble.pixel_size = 0.004
	bubble.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bubble.width = 600
	bubble.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	bubble.position.y = 1.6
	bubble.visible = false
	add_child(bubble)

	_pick_wander_target()

func _physics_process(delta: float) -> void:
	state_time += delta
	hop_cd -= delta
	seen_cd -= delta
	lonely += delta
	talk_t += delta

	if state == GRABBED:
		global_position = global_position.lerp(hold_target, 1.0 - exp(-18.0 * delta))
		velocity = Vector3.ZERO
		dizzy = maxf(0.0, dizzy - 0.4 * delta)
		if dizzy > 1.0:
			set_face("dizzy", 0.5)
		visual.rotation.z = sin(state_time * 6.0) * 0.15  # dangle
		_look_at_flat(cam.global_position)
		rotation.y = lerp_angle(rotation.y, face_yaw, 10.0 * delta)
		_animate(delta)
		return

	if is_on_floor():  # friction between hops
		velocity.x = move_toward(velocity.x, 0, 20.0 * delta)
		velocity.z = move_toward(velocity.z, 0, 20.0 * delta)

	_update_close(delta)

	match state:
		WANDER:
			if hovered or cam_close:
				_look_at_flat(cam.global_position)  # stop and look up at you
			else:
				_hop_toward(target, 2.5)
			if _flat_dist(target) < 0.8 or state_time > 8.0:
				if randf() < 0.4 and _nearest_free_pebble():
					_set_state(COLLECT)
					say(LINES.pebble.pick_random())
				else:
					_pick_wander_target()
					hop_cd = randf_range(0.5, 2.0)  # little pause to look around
					state_time = 0.0
			if lonely > 30.0:
				_set_state(SLEEP)
		FOLLOW:
			if cursor_valid and _flat_dist(cursor_point) > 1.0:
				_hop_toward(cursor_point, 4.0)
			if state_time > 10.0 + affection:
				say(LINES.bored.pick_random())
				_set_state(WANDER)
		TALK:
			_look_at_flat(cam.global_position)
			if talk_t > 20.0 and not thinking:
				_set_state(WANDER)
		HAPPY:
			_look_at_flat(cam.global_position)
			visual.rotation.y = state_time / 1.6 * TAU  # happy spin
			if state_time > 1.6:
				_set_state(TALK if talk_t < 20.0 else WANDER)
		SLEEP:
			if fmod(state_time, 3.0) < delta:
				say("z z z", 2.0)
		COLLECT:
			_collect()
		DIZZY:
			visual.rotation.z = sin(state_time * 5.0) * 0.25  # wobbly sway
			stars.rotation.y += 4.0 * delta
			if state_time > 4.0:
				stars.visible = false
				_react("*you finally stopped being dizzy after the sky friend shook you*", "angry", LINES.dizzy_end.pick_random())
				_set_state(WANDER)

	var was_air := not is_on_floor()
	var fall_speed := -velocity.y
	if not is_on_floor():
		velocity.y -= gravity * delta
	move_and_slide()
	if was_air and is_on_floor():
		squash_vel = -5.0 - fall_speed * 0.3
		velocity.x = 0
		velocity.z = 0
		if fall_speed > 9.0 and state != DIZZY:  # thrown hard / dropped from high
			_get_dizzy()
	if global_position.y < -6.0:
		global_position = Vector3(0, 2, 0)
		velocity = Vector3.ZERO
		_set_state(WANDER)
		_react("*you fell in the water and almost melted*", "sad", "I almost MELTED!!")

	rotation.y = lerp_angle(rotation.y, face_yaw, 10.0 * delta)
	_animate(delta)

func _animate(delta: float) -> void:
	face_t -= delta
	if face_t <= 0.0:
		face = "neutral"
	var f: Dictionary = FACES[face]
	var k := 1.0 - exp(-10.0 * delta)
	var sleeping := state == SLEEP

	eye_open = lerpf(eye_open, 0.12 if sleeping else f.eye, k)
	blink_t -= delta
	blink_left -= delta
	if blink_t <= 0.0:
		blink_t = randf_range(2.0, 5.0)
		blink_left = 0.12
	for e in eyes:
		e.scale.y = eye_open * (0.1 if blink_left > 0.0 and not sleeping else 1.0)
	for s in eye_spins:
		s.rotation.z = s.rotation.z + 14.0 * delta if face == "dizzy" else lerp_angle(s.rotation.z, 0.0, k)

	mouth_curve = lerpf(mouth_curve, f.curve, k)
	mouth_width = lerpf(mouth_width, f.width, k)
	var wavy := 0.012 if face == "dizzy" else 0.0
	for i in mouth_dots.size():
		var x := (float(i) / (mouth_dots.size() - 1) - 0.5) * mouth_width
		mouth_dots[i].position = Vector3(x, mouth_curve * x * x + sin(x * 90.0) * wavy, 0)

	brow_tilt = lerpf(brow_tilt, f.brow, k)
	for i in brows.size():
		brows[i].visible = f.brows
		brows[i].rotation.z = brow_tilt * (-1.0 if i == 0 else 1.0)

	tint = tint.lerp(f.tint, k)
	body_mat.set_shader_parameter("color", tint)
	var want_wobble: float = f.wobble
	var speed: float = f.speed
	if sleeping:
		want_wobble = 0.015
		speed = 2.0
	elif face == "neutral" and state in [HAPPY, GRABBED]:
		want_wobble = 0.08
	wobble = lerpf(wobble, want_wobble, 4.0 * delta)
	body_mat.set_shader_parameter("wobble", wobble)
	body_mat.set_shader_parameter("speed", speed)

	if face == "sad":
		tear_t -= delta
		if tear_t <= 0.0:
			tear_t = 1.0
			_tear()

	puff = lerpf(puff, 1.1 if face == "angry" else 1.0, k)  # angy = puffed up
	var stretch := 1.0
	if sleeping:
		stretch = 0.9
	elif state == GRABBED:
		stretch = 1.2  # dangling
	var s := U.spring(squash, squash_vel, stretch, delta)
	squash = s.x
	squash_vel = s.y
	visual.scale = U.squash_scale(squash) * puff

	if bubble.visible and not thinking:
		bubble_t -= delta
		if bubble_t <= 0.0:
			bubble.visible = false

# --- mouse interactions (called from main) ---

func set_hover(h: bool) -> void:
	if h and not hovered and seen_cd <= 0.0 and state == WANDER:
		say(LINES.notice.pick_random())
		seen_cd = 15.0
	if h:
		lonely = 0.0
	hovered = h

func pat() -> void:
	if state in [GRABBED, DIZZY]:
		return
	lonely = 0.0
	if state == SLEEP:
		_wake()
		return
	var now := Time.get_ticks_msec() / 1000.0
	if now < sulk_until:  # still mad about the pat spam
		return
	pat_times.append(now)
	pat_times = pat_times.filter(func(t): return now - t < 2.0)
	if pat_times.size() >= 5:  # pat spam = annoyed
		pat_times.clear()
		sulk_until = now + 2.5
		_react("*the sky friend patted you WAY too many times in a row*", "angry", "Too many pats! Hmph!")
		target = global_position + Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)).normalized() * 4.0
		_set_state(WANDER)
		_jump(4.0)
		return
	affection += 1
	event.emit("*the sky friend gives you a gentle pat*")
	_set_state(HAPPY)
	set_face("happy", 3.0)
	say(LINES.pet.pick_random())
	_hearts(3 + mini(affection, 5))
	_jump(5.0)

func grab() -> void:
	if state == SLEEP:
		event.emit("*the sky friend woke you up by picking you up*")
	lonely = 0.0
	dizzy = 0.0
	stars.visible = false
	_set_state(GRABBED)
	squash_vel = 6.0
	_react("*the sky friend picked you up into the air*", "happy" if randf() < 0.6 else "poker", LINES.grab.pick_random())

func hold(point: Vector3, shake: float) -> void:
	hold_target = point - Vector3(0, 0.5, 0)  # body center under the cursor
	dizzy += shake

func release(throw_vel: Vector3) -> void:
	velocity = throw_vel.limit_length(12.0)
	visual.rotation.z = 0.0
	if dizzy > 1.0:
		_get_dizzy()
	else:
		_set_state(WANDER)
		if velocity.length() > 6.0:
			_react("*the sky friend threw you across the island*", "sad", "Waaah!")

func go_to(point: Vector3) -> void:
	if state in [GRABBED, DIZZY]:
		return
	if state == SLEEP:
		_wake()
	lonely = 0.0
	target = point
	_set_state(WANDER)
	hop_cd = 0.0
	say(LINES.go.pick_random())

func _update_close(delta: float) -> void:
	if not cam_close or state in [SLEEP, GRABBED, DIZZY]:
		close_t = 0.0
		return
	var before := close_t
	close_t += delta
	_look_at_flat(cam.global_position)
	if before < 0.3 and close_t >= 0.3:
		var r: Array = CLOSE_REACTIONS.pick_random()
		_jump(3.0)
		_react("*the sky friend zoomed in super close to your face, a giant eye in the sky*", r[0], r[1])
	elif before < 6.0 and close_t >= 6.0:
		_react("*the sky friend keeps staring at you from super close*", "angry", "Stop STARING!")

# --- pebble tower ---

func _collect() -> void:
	if state_time > 30.0:  # got distracted
		_set_state(WANDER)
		return
	if carrying == null:
		if want_pebble == null or want_pebble in stack:
			want_pebble = _nearest_free_pebble()
			if want_pebble == null:
				_set_state(WANDER)
				return
		_hop_toward(want_pebble.global_position, 3.0)
		if _flat_dist(want_pebble.global_position) < 0.6 and is_on_floor():
			carrying = want_pebble
			want_pebble = null
			carrying.reparent(self)
			carrying.position = Vector3(0, 1.3, 0)  # balanced on its head
			_jump(3.0)
	else:
		if _flat_dist(stack_spot) > 1.0:
			_hop_toward(stack_spot, 3.0)
		elif is_on_floor():
			_place_on_stack()

func _place_on_stack() -> void:
	var p := carrying
	carrying = null
	p.reparent(get_parent())
	var top := stack_spot + Vector3(0, _stack_height() + p.get_meta("r") * 0.6, 0)
	stack.append(p)
	p.rotation = Vector3(0, randf() * TAU, 0)
	p.global_position = top + Vector3(0, 0.8, 0)
	p.create_tween().tween_property(p, "global_position", top, 0.3) \
		.set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	_look_at_flat(stack_spot)
	set_face("happy", 2.0)
	if stack.size() == pebbles.size():
		_react("*you just finished your pebble tower with all %d pebbles!*" % stack.size(), "happy", "The tallest tower EVER!!")
		_set_state(HAPPY)
	else:
		say(LINES.stacked.pick_random())
		_set_state(WANDER)
	_jump(4.0)

func _stack_height() -> float:
	var h := 0.0
	for p in stack:
		h += p.get_meta("r") * 1.2 * 0.92  # flattened pebbles nest a little
	return h

func _nearest_free_pebble() -> Node3D:
	var best: Node3D = null
	for p in pebbles:
		if p in stack or p == carrying:
			continue
		if best == null or _flat_dist(p.global_position) < _flat_dist(best.global_position):
			best = p
	return best

func _drop_pebble() -> void:
	var p := carrying
	carrying = null
	p.reparent(get_parent())
	p.global_position = Vector3(global_position.x + 0.4, p.get_meta("r") * 0.6, global_position.z)

func tower_center() -> Vector3:
	return stack_spot + Vector3(0, _stack_height() * 0.5, 0)

## Sky friend knocked the tower over: pebbles bounce away, Mochi is devastated.
func topple() -> void:
	if stack.is_empty():
		return
	for p in stack:
		var a := randf() * TAU
		var land := stack_spot + Vector3(cos(a), 0, sin(a)) * randf_range(1.5, 4.0)
		land.y = p.get_meta("r") * 0.6
		var tw := p.create_tween()
		tw.tween_property(p, "global_position", land, randf_range(0.5, 0.9)) \
			.set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	var lost := stack.size()
	stack.clear()
	var what := "*the sky friend knocked over your pebble tower (%d pebbles)*" % lost
	if state in [GRABBED, DIZZY, SLEEP] or _flat_dist(stack_spot) > 14.0:
		event.emit(what)  # didn't see it happen, but remembers
		return
	_react(what, "sad" if lost < 4 else "angry", LINES.topple.pick_random())
	_look_at_flat(stack_spot)
	_jump(5.0)

func _get_dizzy() -> void:
	dizzy = 0.0
	_set_state(DIZZY)
	stars.visible = true
	_react("*the sky friend shook you around until you got super dizzy*", "dizzy", "@_@ the sky is spinning...")

# --- chat hooks (called from main) ---

func status() -> String:
	return "you are %s. Your face is %s. Friendship with the sky friend: %d pats so far. Your pebble tower has %d of %d pebbles." \
		% [STATE_NAMES[state], face, affection, stack.size(), pebbles.size()]

func start_talk() -> void:
	talk_t = 0.0
	if state == SLEEP:
		_wake()
	if state in [WANDER, FOLLOW, COLLECT]:
		_set_state(TALK)

func think(mark := "...") -> void:
	thinking = true
	say(mark, 1.0)

## from_chat = false for AI reactions to game events (don't park Mochi in TALK).
func on_reply(new_face: String, action: String, text: String, from_chat := true) -> void:
	thinking = false
	if from_chat:
		talk_t = 0.0
	if face != "dizzy":  # dizzy face wins until it wears off
		set_face(new_face, 6.0)
	say(text, 2.5 + text.length() * 0.06)
	if state in [GRABBED, DIZZY]:
		return  # busy being held/dizzy, just talk
	match action:
		"hop": _jump(5.5)
		"spin": _set_state(HAPPY)
		"follow": _set_state(FOLLOW)
		"wander":
			_pick_wander_target()
			_set_state(WANDER)
		"sleep": _set_state(SLEEP)
		"stack":
			if _nearest_free_pebble():
				_set_state(COLLECT)

func on_error(fallback := "") -> void:
	thinking = false
	if fallback:
		say(fallback)
	else:
		set_face("poker", 3.0)
		say("...my head feels fuzzy")

func set_face(f: String, hold_time: float) -> void:
	face = f
	face_t = hold_time

## Instant face now; the line comes from the AI (via main) or falls back to `line`.
func _react(what: String, f: String, line: String) -> void:
	set_face(f, 4.0)
	reacted.emit(what, line)

## Puts a face part on the body ellipsoid (radius 0.6 wide, 0.5 tall, centered y=0.5),
## facing outward along the surface normal, sunk in by `sink`.
func _stick(node: Node3D, x: float, y: float, sink: float, scl: Vector3) -> void:
	var dy := y - 0.5
	var z := -0.6 * sqrt(maxf(0.0, 1.0 - x * x / 0.36 - dy * dy / 0.25))
	var n := Vector3(x / 0.36, dy / 0.25, z / 0.36).normalized()
	node.position = Vector3(x, y, z) - n * sink
	node.basis = Basis.looking_at(n) * Basis.from_scale(scl)

# --- behaviour helpers ---

func _hop_toward(pos: Vector3, speed: float) -> void:
	var d := pos - global_position
	d.y = 0
	if d.length() < 0.3:
		return
	face_yaw = atan2(-d.x, -d.z)
	if is_on_floor() and hop_cd <= 0.0:
		var air_time := 2.0 * 4.0 / gravity
		velocity = d.normalized() * minf(speed, d.length() / air_time)  # short last hop lands on target
		velocity.y = 4.0
		squash_vel = 5.0
		hop_cd = 0.25

func _jump(v: float) -> void:
	if is_on_floor():
		velocity.y = v
	squash_vel = 6.0

func _look_at_flat(pos: Vector3) -> void:
	var d := pos - global_position
	if Vector2(d.x, d.z).length() > 0.1:
		face_yaw = atan2(-d.x, -d.z)

func _flat_dist(pos: Vector3) -> float:
	return Vector2(pos.x - global_position.x, pos.z - global_position.z).length()

func _pick_wander_target() -> void:
	var a := randf() * TAU
	var r := randf_range(2.0, 15.0)
	target = Vector3(cos(a) * r, 0, sin(a) * r)

func _set_state(s: int) -> void:
	if carrying and s != COLLECT:
		_drop_pebble()
	state = s
	state_time = 0.0
	visual.rotation.y = 0.0
	visual.rotation.z = 0.0

func _wake() -> void:
	lonely = 0.0
	event.emit("*the sky friend woke you up from your nap*")
	_set_state(WANDER)
	set_face("poker", 3.0)  # grumpy wake-up
	say(LINES.wake.pick_random())
	squash_vel = 7.0

func say(text: String, dur := 2.5) -> void:
	bubble.text = text
	bubble.visible = true
	bubble_t = dur
	bubble.scale = Vector3.ONE * 0.3
	bubble.create_tween().tween_property(bubble, "scale", Vector3.ONE, 0.25) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

func _tear() -> void:
	var t := U.mesh(get_parent(), U.sphere(0.035), Color(0.5, 0.75, 1.0))
	t.global_position = eyes.pick_random().global_position + Vector3(0, -0.08, 0)
	var tw := t.create_tween().set_parallel()
	tw.tween_property(t, "position:y", t.position.y - 0.6, 0.7).set_ease(Tween.EASE_IN)
	tw.tween_property(t, "scale", Vector3.ONE * 0.3, 0.7)
	tw.chain().tween_callback(t.queue_free)

func _hearts(n: int) -> void:
	for i in n:
		var h := Label3D.new()
		h.text = "♥"
		h.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		h.font_size = 64
		h.outline_size = 8
		h.modulate = Color(1.0, 0.4, 0.6)
		h.outline_modulate = Color.WHITE
		h.pixel_size = 0.006
		get_parent().add_child(h)
		h.global_position = global_position + Vector3(randf_range(-0.6, 0.6), 1.0 + randf() * 0.4, randf_range(-0.6, 0.6))
		var tw := h.create_tween().set_parallel()
		tw.tween_property(h, "position:y", h.position.y + 1.2, 1.0).set_delay(i * 0.06)
		tw.tween_property(h, "modulate:a", 0.0, 1.0).set_delay(i * 0.06)
		tw.chain().tween_callback(h.queue_free)
