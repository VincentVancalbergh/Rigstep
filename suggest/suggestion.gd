class_name Suggestion
## What a model that can see thinks of a character.

## Why there is no suggestion, or empty.
var problem := ""
var description := ""
var arms := 0
var legs := 0
var has_hair := false
var has_tail := false
var has_skirt := false
var has_cape := false
var has_wings := false


func is_humanoid() -> bool:
	return arms == 2 and legs == 2


func is_quadruped() -> bool:
	return arms == 0 and legs == 4
