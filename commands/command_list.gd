class_name CommandList
## What other programs can ask Rigstep to do, described as MCP tools.
##
## [Commands] has a method for each of these, with the same name.

const VIEWS: Array[String] = ["front", "back", "left", "right", "front_left", "front_right", "top", "bottom"]

const MIRROR := {
	type = "boolean",
	description = "Do the same on the other side of the body. Without this, the Mirror setting of the app decides.",
}
const BONE := {type = "string", description = "Name of the bone, as in get_bones."}
const PICTURE_POINT := {
	type = "array", items = {type = "number", minimum = 0, maximum = 1000}, minItems = 2, maxItems = 2,
	description = "A place [x, y] in the last picture of take_picture. [0, 0] is the top left corner and [1000, 1000] the bottom right one.",
}

const READS := {readOnlyHint = true, openWorldHint = false}
const CHANGES := {readOnlyHint = false, destructiveHint = false, openWorldHint = false}
const REPLACES := {readOnlyHint = false, destructiveHint = true, openWorldHint = false}

const TOOLS: Array[Dictionary] = [
	{
		name = "get_state",
		description = "Tells which model is open, how large it is, and how far the rigging is.",
		inputSchema = {type = "object", properties = {}, additionalProperties = false},
		annotations = READS,
	},
	{
		name = "get_bones",
		description = "Lists every bone with its parent and the place of its joint.",
		inputSchema = {type = "object", properties = {}, additionalProperties = false},
		annotations = READS,
	},
	{
		name = "take_picture",
		description = "Takes a picture of the model, without perspective and always 1000 by 1000 pixels. Left and right are those of the character. Use it to see what the character is, to check joints and weights, and to point at places for move_joint and add_chain.",
		inputSchema = {
			type = "object",
			properties = {
				view = {"type": "string", "enum": VIEWS, "description": "The side to look from. The default is front."},
				focus_bone = {type = "string", description = "Puts this joint in the middle of the picture, for a close-up."},
				zoom = {type = "number", minimum = 1, maximum = 50, description = "1 shows the whole model. The default is 1, or 5 with focus_bone."},
				show_skeleton = {type = "boolean", description = "Draws the joints and bones over the model, and lists where they are in the picture. The default is true."},
				weights_of = {type = "string", description = "Colors the model by how much it follows this bone: grey for not at all, then from blue for a little to red for completely."},
			},
			additionalProperties = false,
		},
		annotations = READS,
	},
	{
		name = "import_model",
		description = "Opens a glTF or GLB model. This replaces the model that is open now, with all work on it that was not exported, and cannot be undone.",
		inputSchema = {
			type = "object",
			properties = {
				path = {type = "string", description = "Full path of the file."},
				use_its_skeleton = {type = "boolean", description = "Keeps the skeleton and the weights that are in the file, if any. The default is false."},
			},
			required = ["path"],
			additionalProperties = false,
		},
		annotations = REPLACES,
	},
	{
		name = "add_skeleton",
		description = "Adds a skeleton and fits it to the model. It turns the model to face forward. This replaces the skeleton that is there now, and cannot be undone. The shape of the body decides: a lion that stands on two legs is a humanoid.",
		inputSchema = {
			type = "object",
			properties = {
				template = {"type": "string", "enum": ["humanoid", "quadruped", "file"], "description": "humanoid for two arms and two legs, quadruped for an animal on four legs, file for the skeleton of another file."},
				file = {type = "string", description = "Only with the template file: full path of a GLB, glTF or FBX file with a skeleton. Its joints are fitted when it is the skeleton of a person."},
				neck_bones = {type = "integer", minimum = 1, maximum = 8, description = "Only for a quadruped. Two suit a dog, three or four a horse. The default is 2."},
				tail_bones = {type = "integer", minimum = 0, maximum = 12, description = "Only for a quadruped, 0 without a tail. The default is 4."},
				head_at_other_end = {type = "boolean", description = "Only for a quadruped, when Rigstep took the tail for the head."},
			},
			required = ["template"],
			additionalProperties = false,
		},
		annotations = REPLACES,
	},
	{
		name = "move_joint",
		description = "Moves one joint, and everything below it. Give either position or picture_point.",
		inputSchema = {
			type = "object",
			properties = {
				bone = BONE,
				position = {
					type = "array", items = {type = "number"}, minItems = 3, maxItems = 3,
					description = "The exact place [x, y, z]. X points to the left of the character, Y up and Z forward.",
				},
				picture_point = PICTURE_POINT,
				alone = {type = "boolean", description = "Leaves the joints below it where they are. The default is false."},
				mirror = MIRROR,
			},
			required = ["bone"],
			additionalProperties = false,
		},
		annotations = CHANGES,
	},
	{
		name = "roll_bone",
		description = "Rolls a bone around its own length. No joint moves.",
		inputSchema = {
			type = "object",
			properties = {
				bone = BONE,
				degrees = {type = "number", minimum = -180, maximum = 180, description = "The new roll. 0 is that of the template."},
				mirror = MIRROR,
			},
			required = ["bone", "degrees"],
			additionalProperties = false,
		},
		annotations = CHANGES,
	},
	{
		name = "add_chain",
		description = "Adds a row of bones for something that swings by itself, such as hair, a mane, a tail, a skirt or a cape. Not for wings, which are animated by hand. A wide skirt or cape needs several chains next to each other.",
		inputSchema = {
			type = "object",
			properties = {
				parent = {type = "string", description = "The bone it hangs on, such as Head for hair, Hips for a tail or a skirt, and UpperChest for a cape."},
				name = {type = "string", description = "Name for the bones, such as Tail. The side and a number are added to it."},
				points = {
					type = "array", items = PICTURE_POINT, minItems = 2, maxItems = 50,
					description = "A line over the model in the last picture of take_picture, from the root to the tip.",
				},
				bone_count = {type = "integer", minimum = 1, maximum = 20, description = "The default is 3."},
				near_surface = {type = "boolean", description = "Stays just below the surface instead of in the middle of the model, for a beard or the front of a skirt. The default is false."},
				mirror = MIRROR,
			},
			required = ["parent", "name", "points"],
			additionalProperties = false,
		},
		annotations = CHANGES,
	},
	{
		name = "place_part",
		description = "Finds a tail, cape or skirt in the shape of a model with a humanoid skeleton, and gives it chains of bones without pointing at them. Try this before add_chain, but only for a part that you see on the model. Place a cape before a skirt. Look at the result, and undo it when it is wrong.",
		inputSchema = {
			type = "object",
			properties = {
				part = {"type": "string", "enum": ["tail", "cape", "skirt"], "description": "cape also stands for a veil or the back of a coat, and skirt for a loincloth or the lower part of a robe."},
				bone_count = {type = "integer", minimum = 1, maximum = 20, description = "For every chain. The default depends on the length."},
			},
			required = ["part"],
			additionalProperties = false,
		},
		annotations = CHANGES,
	},
	{
		name = "rename_bone",
		description = "Renames a bone of a chain. Other bones keep their names, because engines look for those.",
		inputSchema = {
			type = "object",
			properties = {bone = BONE, name = {type = "string", description = "The new name."}, mirror = MIRROR},
			required = ["bone", "name"],
			additionalProperties = false,
		},
		annotations = CHANGES,
	},
	{
		name = "remove_bone",
		description = "Removes a bone of a chain, with everything below it.",
		inputSchema = {type = "object", properties = {bone = BONE, mirror = MIRROR}, required = ["bone"], additionalProperties = false},
		annotations = CHANGES,
	},
	{
		name = "compute_weights",
		description = "Decides which bones move which parts of the model. Needed once after the skeleton is there: later changes compute them again. It removes weights that were painted by hand or came with the file, which can be undone.",
		inputSchema = {type = "object", properties = {}, additionalProperties = false},
		annotations = CHANGES,
	},
	{
		name = "set_reach",
		description = "Sets how far a bone reaches out over the model. Give a bone less reach when it also pulls at parts next to it.",
		inputSchema = {
			type = "object",
			properties = {
				bone = BONE,
				percent = {type = "number", minimum = 10, maximum = 200, description = "100 is normal."},
				mirror = MIRROR,
			},
			required = ["bone", "percent"],
			additionalProperties = false,
		},
		annotations = CHANGES,
	},
	{
		name = "test_pose",
		description = "Bends the model to see how it deforms, starting from the normal pose every time. It never changes the skeleton. An empty list goes back to the normal pose. Follow it with take_picture.",
		inputSchema = {
			type = "object",
			properties = {
				turns = {
					type = "array", maxItems = 100,
					description = "The joints to turn, in this order.",
					items = {
						type = "object",
						properties = {
							bone = BONE,
							axis = {"type": "string", "enum": ["x", "y", "z"], "description": "X points to the left of the character, Y up and Z forward."},
							degrees = {type = "number", minimum = -180, maximum = 180, description = "Counterclockwise when the axis points at you."},
						},
						required = ["bone", "axis", "degrees"],
						additionalProperties = false,
					},
				},
				mirror = MIRROR,
			},
			required = ["turns"],
			additionalProperties = false,
		},
		annotations = CHANGES,
	},
	{
		name = "show_example",
		description = "Bends the model like an example: a pose, or a moment of an animation. For a person, or an animal on four legs. The animations are real ones, so they turn all joints together, also the shoulders. Use this to judge the weights, and test_pose to look at a single joint. It never changes the skeleton. Without pose and animation, it lists the names that suit this skeleton. Follow it with take_picture.",
		inputSchema = {
			type = "object",
			properties = {
				pose = {"type": "string", "description": "The pose to show. Not together with animation."},
				animation = {"type": "string", "description": "The animation to use."},
				moment = {type = "number", minimum = 0, maximum = 1, description = "Only with animation: which part of it has passed. Without this, the animation plays in the app for the user."},
			},
			additionalProperties = false,
		},
		annotations = CHANGES,
	},
	{
		name = "load_animations",
		description = "Loads the animations of a GLB, glTF or FBX file, to see how the model bends in them. They have to be made for a person, or for a skeleton with the same bone names as here. The first one plays in the app for the user. Use show_example for the others. They are not exported. This replaces the animations of an earlier file.",
		inputSchema = {
			type = "object",
			properties = {path = {type = "string", description = "Full path of the file."}},
			required = ["path"],
			additionalProperties = false,
		},
		annotations = CHANGES,
	},
	{
		name = "undo",
		description = "Undoes the last change, also when the user made it. During a test pose it undoes poses.",
		inputSchema = {type = "object", properties = {}, additionalProperties = false},
		annotations = CHANGES,
	},
	{
		name = "redo",
		description = "Does the last undone change again.",
		inputSchema = {type = "object", properties = {}, additionalProperties = false},
		annotations = CHANGES,
	},
	{
		name = "export_model",
		description = "Writes the model with its skeleton and weights to a glTF or GLB file.",
		inputSchema = {
			type = "object",
			properties = {
				path = {type = "string", description = "Full path of the new file, ending in .glb or .gltf."},
				overwrite = {type = "boolean", description = "Replaces a file that is already there. The default is false. Ask the user first."},
			},
			required = ["path"],
			additionalProperties = false,
		},
		annotations = REPLACES,
	},
]


static func find(tool_name: String) -> Dictionary:
	for tool in TOOLS:
		if tool.name == tool_name:
			return tool
	return {}


## Checks a value that came from JSON. Returns what is wrong with it, or an
## empty text. This knows the parts of JSON Schema that are used above.
static func find_mistake(value: Variant, schema: Dictionary, what: String) -> String:
	match schema.type:
		"object":
			if value is not Dictionary:
				return "%s has to be an object." % what
			for key: String in schema.get("required", []):
				if not value.has(key):
					return "%s is missing." % key
			for key: Variant in value:
				if not schema.properties.has(key):
					return "%s is not known here. Use: %s." % [key, ", ".join(schema.properties.keys())]
				var mistake := find_mistake(value[key], schema.properties[key], key)
				if mistake:
					return mistake
		"array":
			if value is not Array:
				return "%s has to be a list." % what
			if value.size() < schema.get("minItems", 0) or value.size() > schema.get("maxItems", INF):
				return "%s has the wrong number of items." % what
			for item: Variant in value:
				var mistake := find_mistake(item, schema.items, what)
				if mistake:
					return mistake
		"string":
			if value is not String:
				return "%s has to be a text." % what
			if schema.has("enum") and value not in schema["enum"]:
				return "%s has to be one of: %s." % [what, ", ".join(schema["enum"])]
		"boolean":
			if value is not bool:
				return "%s has to be true or false." % what
		"number", "integer":
			if (value is not float and value is not int) or not is_finite(value):
				return "%s has to be a number." % what
			if schema.type == "integer" and value != floorf(value):
				return "%s has to be a whole number." % what
			if value < schema.get("minimum", -INF) or value > schema.get("maximum", INF):
				return "%s has to be between %s and %s." % [what, schema.get("minimum"), schema.get("maximum")]
	return ""
