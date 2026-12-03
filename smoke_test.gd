extends SceneTree
## Headless smoke test: drives Mochi's interactions directly.
## Run: godot --headless --path . --script res://smoke_test.gd

func _initialize() -> void:
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	await _frames(30)
	var b = main.buddy

	b.pat()
	await _frames(10)
	assert(b.face == "happy", "pat -> happy")

	for i in 6:  # pat spam
		b.pat()
	await _frames(5)
	assert(b.face == "angry", "pat spam -> angry")

	b.grab()
	for i in 60:  # shake hard
		b.hold(Vector3(sin(i) * 3.0, 1.5, 0), 0.05)
		await _frames(1)
	b.release(Vector3(4, 0, 0))
	assert(b.state == b.DIZZY, "shake -> dizzy")
	await _frames(300)
	assert(b.state != b.DIZZY, "dizzy wears off")

	# pebble: put one next to Mochi near the tower spot, let it fetch + stack
	b.global_position = b.stack_spot + Vector3(2, 0.1, 0)
	b.pebbles[0].global_position = b.stack_spot + Vector3(2.5, 0.1, 0.5)
	b.want_pebble = b.pebbles[0]
	b._set_state(b.COLLECT)
	for i in 600:
		await _frames(1)
		if b.stack.size() > 0:
			break
	assert(b.stack.size() == 1, "mochi stacks a pebble")
	await _frames(30)
	b.topple()
	assert(b.stack.is_empty(), "topple clears tower")
	assert(b.face in ["sad", "angry"], "topple upsets mochi")
	if main.chat.has_key():  # live AI reaction check
		for i in 900:
			await _frames(1)
			if not b.thinking:
				break
		print("AI topple reaction: [%s] %s" % [b.face, b.bubble.text])

	b.cam_close = true
	await _frames(30)
	assert(b.face != "neutral", "zoom-in reaction")
	b.cam_close = false

	b.go_to(Vector3(3, 0, 3))
	b.on_reply("sad", "follow", "test")
	await _frames(90)  # let tears drip
	b.on_reply("poker", "spin", "test")
	await _frames(120)

	print("SMOKE OK")
	quit()

func _frames(n: int) -> void:
	for i in n:
		await physics_frame
