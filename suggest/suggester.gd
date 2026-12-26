class_name Suggester
extends Node
## Asks a model that can see which skeleton suits a character.
##
## The model runs on this computer, in Ollama. Small models are good at telling
## what they see and bad at exact places, so this only asks what is there.

const MODEL := "qwen3-vl:8b"
const URL := "http://127.0.0.1:11434/api/chat"
## The sides to take pictures from.
const VIEWS: Array[String] = ["front", "left", "back"]
const PICTURE_SIZE := 768

# Counting limbs works better than asking for a template: a small model calls a
# centaur a humanoid, but does see its four legs.
const QUESTION := """These are three pictures of the same 3D game character: from the front, from its left side and from the back.
Describe it in one short sentence. Count its arms, and the legs that it stands on. Look at the side picture for legs behind each other. An animal on four legs has 0 arms.
Then check five things one by one. For each, say what you see and whether it is present:
- hair: hair, a mane or a beard that is longer than the head. Short hair is not.
- tail: the tail of an animal, attached to the body. Cloth is not a tail.
- skirt: something that hangs down loosely from the waist over the legs: a skirt, a loincloth, the lower part of a robe or long coat, or strips of cloth or leather below a belt or armor. Trousers, shorts, underwear and bikinis are not.
- cape: a cape, cloak or veil that hangs down from the head or the shoulders over the back.
- wings: wings of a bird, bat, angel or insect."""
const PARTS: Array[String] = ["hair", "tail", "skirt", "cape", "wings"]

const NO_OLLAMA := "Suggest needs Ollama, a free program that runs AI models on your own computer. Install it from ollama.com and start it. You can also choose everything yourself."
const NO_MODEL := "Ollama does not have the model for this yet. Run this in a terminal, which downloads 6 GB: ollama pull %s" % MODEL
const NO_ANSWER := "The model gave no useful answer. Try again, or choose everything yourself."

@onready var picture: Picture = $Picture
@onready var request: HTTPRequest = $HTTPRequest

var _is_busy := false


func is_busy() -> bool:
	return _is_busy


## Stops waiting. Then [method ask] returns nothing.
func cancel() -> void:
	if _is_busy:
		request.cancel_request()
		request.request_completed.emit(-1, 0, PackedStringArray(), PackedByteArray())


## Returns null when it was canceled.
func ask(pictures: Array[PackedByteArray]) -> Suggestion:
	var images := PackedStringArray()
	for file in pictures:
		images.append(Marshalls.raw_to_base64(file))
	var body := {
		model = MODEL, stream = false, think = false, format = _create_format(),
		options = {temperature = 0.2, seed = 1, num_ctx = 8192, num_predict = 3000},
		messages = [{role = "user", content = QUESTION, images = images}],
	}
	_is_busy = true
	var error := request.request(URL, ["Content-Type: application/json"], HTTPClient.METHOD_POST, JSON.stringify(body))
	var response: Array = [HTTPRequest.RESULT_CANT_CONNECT, 0, [], PackedByteArray()]
	if error == OK:
		response = await request.request_completed
	_is_busy = false
	if response[0] == -1:
		return null
	return read_answer(response[0], response[1], response[3])


## Turns the answer of Ollama into a suggestion.
static func read_answer(result: int, status: int, body: PackedByteArray) -> Suggestion:
	var suggestion := Suggestion.new()
	if result != HTTPRequest.RESULT_SUCCESS:
		suggestion.problem = NO_ANSWER if result == HTTPRequest.RESULT_TIMEOUT else NO_OLLAMA
		return suggestion
	if status == 404:
		suggestion.problem = NO_MODEL
		return suggestion
	suggestion.problem = NO_ANSWER
	var answer: Variant = _parse(body.get_string_from_utf8())
	if status != 200 or answer is not Dictionary or answer.get("message") is not Dictionary:
		return suggestion
	var seen: Variant = _parse(str(answer.message.get("content", "")))
	if seen is not Dictionary or not seen.has_all(["description", "arms", "legs"] + PARTS):
		return suggestion
	suggestion.problem = ""
	suggestion.description = str(seen.description).strip_edges()
	suggestion.arms = int(seen.arms)
	suggestion.legs = int(seen.legs)
	suggestion.has_hair = _is_present(seen.hair)
	suggestion.has_tail = _is_present(seen.tail)
	suggestion.has_skirt = _is_present(seen.skirt)
	suggestion.has_cape = _is_present(seen.cape)
	suggestion.has_wings = _is_present(seen.wings)
	return suggestion


static func _parse(text: String) -> Variant:
	var json := JSON.new()
	return json.data if json.parse(text) == OK else null


static func _is_present(part: Variant) -> bool:
	return part is Dictionary and part.get("present") is bool and part.present


# Ollama keeps the model to this form. Telling what it sees first makes the yes
# or no after it better.
func _create_format() -> Dictionary:
	var part := {type = "object", properties = {what_you_see = {type = "string"}, present = {type = "boolean"}}, required = ["what_you_see", "present"]}
	var properties := {description = {type = "string"}, arms = {type = "integer"}, legs = {type = "integer"}}
	for part_name in PARTS:
		properties[part_name] = part
	return {type = "object", properties = properties, required = properties.keys()}
