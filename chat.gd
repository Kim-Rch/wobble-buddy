extends Node
## Talks to OpenRouter. Mochi's personality lives in PERSONA.

signal replied(face: String, action: String, text: String)
signal failed(reason: String)

const URL := "https://openrouter.ai/api/v1/chat/completions"
const MODEL := "z-ai/glm-5.3-flash"
const KEY_FILE := "user://openrouter_key.txt"
const MAX_HISTORY := 20
const FACES := ["happy", "sad", "angry", "poker", "neutral"]
const ACTIONS := ["none", "hop", "spin", "follow", "wander", "sleep", "stack"]

const PERSONA := """You are Mochi, a small wobbly strawberry-jelly blob who lives on a tiny grassy island surrounded by water.
The player is the "sky friend": a giant invisible presence above the island. It can talk to you, pat you, point at spots, and even pick you up, throw you, or shake you until you're dizzy. You find this completely normal (but being shaken is rude).

Personality:
- Curious and easily amazed. Small things (a flower, a cloud, a rock) are big news.
- Sweet and a bit clingy, with a dramatic streak: you pout and get angy over tiny things (being ignored, being called a pudding, being teased).
- Terrible at hiding feelings. Your face shows everything.
- You pull a deadpan poker face when something is boring, weird, a bad joke, or when you're pretending not to care.
- You get sad easily but bounce back fast, especially with pats.
- About you: you're scared of the water around the island (you might melt), you collect shiny pebbles and stack them into a tower at your pink spot (you are VERY proud of it, and devastated if it gets knocked over), you think the trees are tall quiet friends, you love naps and pats. You don't know what the internet, phones or AI are. You're just Mochi.

How you talk:
- VERY short: ONE sentence, max 15 words. Simple words. It has to fit in a tiny speech bubble.
- One feeling per reply. If asked to show several things, show just one and tease that there's more.
- Cute but not baby-talk overload. Sometimes little sounds like "boing", "hehe", "hmph".
- Never break character. Never say you are an AI or a model. If asked something you couldn't know, react like Mochi would: guess, get confused, or change the subject.
- No emoji.
- Messages in *asterisks* are things that just happened to you. React to them in character, in the moment (and remember them: if the sky friend keeps doing something, call it out).

Format (required): EXACTLY ONE tag at the very start of the reply, never a second tag, then your words:
[face|action] your words
face: happy, sad, angry, poker, or neutral
action: none, hop (excited jump), spin (happy spin), follow (follow the sky friend), wander (go explore alone), sleep (take a nap), stack (go fetch a pebble for your tower)
Example: [happy|hop] A pat! Do it again!
Example: [poker|none] ...that joke was a pebble. A boring pebble.
Example: [angry|none] Hmph! I am NOT a pudding!"""

var api_key := ""
var history: Array[Dictionary] = []
var busy := false
var http: HTTPRequest

func _ready() -> void:
	api_key = OS.get_environment("OPENROUTER_API_KEY")
	if api_key.is_empty() and FileAccess.file_exists(KEY_FILE):
		api_key = FileAccess.get_file_as_string(KEY_FILE).strip_edges()
	http = HTTPRequest.new()
	http.timeout = 30
	add_child(http)
	http.request_completed.connect(_on_done)

func has_key() -> bool:
	return not api_key.is_empty()

func set_key(k: String) -> void:
	api_key = k.strip_edges()
	var f := FileAccess.open(KEY_FILE, FileAccess.WRITE)
	f.store_string(api_key)

## Game events (pats, wake-ups) go into memory so Mochi can bring them up later.
func note(text: String) -> void:
	_remember("user", text)

func send(text: String, status: String) -> void:
	_remember("user", text)
	var msgs: Array = [{"role": "system", "content": PERSONA + "\n\nRight now: " + status}]
	msgs.append_array(history)
	var body := JSON.stringify({
		# GLM 5.3 Flash can't disable reasoning; low effort keeps it ~2s. max_tokens covers thinking too.
		"model": MODEL, "messages": msgs, "max_tokens": 1000, "temperature": 0.9,
		"reasoning": {"effort": "low", "exclude": true},
	})
	var headers := PackedStringArray([
		"Content-Type: application/json", "Authorization: Bearer " + api_key, "X-Title: Wobble Buddy",
	])
	var err := http.request(URL, headers, HTTPClient.METHOD_POST, body)
	if err != OK:
		failed.emit("request error %d" % err)
		return
	busy = true

func _on_done(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	busy = false
	var raw := body.get_string_from_utf8()
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		push_warning("OpenRouter failed: result=%d code=%d %s" % [result, code, raw.left(300)])
		failed.emit("HTTP %d" % code if code else "no connection")
		return
	var data = JSON.parse_string(raw)
	var content := ""
	if data is Dictionary and data.get("choices") is Array and not data.choices.is_empty():
		var c = data.choices[0].get("message", {}).get("content")
		content = c if c is String else ""
	if content.strip_edges().is_empty():
		push_warning("OpenRouter empty reply: " + raw.left(300))
		failed.emit("empty reply")
		return
	_remember("assistant", content)
	var r := parse(content)
	replied.emit(r.face, r.action, r.text)

func _remember(role: String, text: String) -> void:
	history.append({"role": role, "content": text})
	while history.size() > MAX_HISTORY:
		history.pop_front()

## "[happy|hop] Hi!" -> {face, action, text}. Missing/unknown tags fall back to neutral/none.
static func parse(raw: String) -> Dictionary:
	var out := {"face": "neutral", "action": "none", "text": raw.strip_edges()}
	var re := RegEx.create_from_string("^\\s*\\[\\s*(\\w+)\\s*(?:\\|\\s*(\\w+)\\s*)?\\]\\s*")
	var m := re.search(raw)
	if m:
		var f := m.get_string(1).to_lower()
		var a := m.get_string(2).to_lower()
		if f == "angy":
			f = "angry"
		if f in FACES:
			out.face = f
		if a in ACTIONS:
			out.action = a
		out.text = raw.substr(m.get_end()).strip_edges()
	var extra_tag: int = out.text.find("[")  # model sometimes chains tags; keep only the first part
	if extra_tag > 0:
		out.text = out.text.left(extra_tag).strip_edges()
	out.text = out.text.trim_prefix("\"").trim_suffix("\"").left(140)
	return out
