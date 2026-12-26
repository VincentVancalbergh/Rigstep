class_name LoosePart
## A part of a character that swings by itself, and how to give it bones.

var title := ""
var chain_name := ""
## The bone it hangs on. The first one that the skeleton has is used.
var parents: Array[String] = []
var bone_count := 3
## False to stay just below the surface, for thin cloth.
var in_middle := true
## Where the camera looks from, as an angle around Y in degrees.
var view_angle := 0.0
var advice := ""
## True when Rigstep can look for the part in the shape of the model.
var can_be_found := false


static func create_hair() -> LoosePart:
	var part := LoosePart.new()
	part.title = "Hair or mane"
	part.chain_name = "Hair"
	part.parents = ["Head"]
	part.view_angle = 90.0
	part.advice = "Draw a line from the root of the hair to its tip. A mane needs several: at the back, and at the sides."
	return part


static func create_tail() -> LoosePart:
	var part := LoosePart.new()
	part.title = "Tail"
	part.chain_name = "Tail"
	part.parents = ["Hips"]
	part.bone_count = 5
	part.can_be_found = true
	part.view_angle = 90.0
	part.advice = "Draw a line from where the tail leaves the body to its tip."
	return part


static func create_skirt() -> LoosePart:
	var part := LoosePart.new()
	part.title = "Skirt or loincloth"
	part.chain_name = "Skirt"
	part.parents = ["Hips"]
	part.in_middle = false
	part.advice = "Draw a line from the belt to the hem. A strip of cloth needs one. A skirt needs some at the front, the sides and the back."
	return part


static func create_cape() -> LoosePart:
	var part := LoosePart.new()
	part.title = "Cape or veil"
	part.chain_name = "Cape"
	part.parents = ["UpperChest", "Chest"]
	part.bone_count = 4
	part.in_middle = false
	part.view_angle = 180.0
	part.advice = "Draw a line from the shoulders to the hem. A wide cape needs one in the middle and one near each side."
	return part
