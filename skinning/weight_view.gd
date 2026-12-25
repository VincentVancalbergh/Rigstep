class_name WeightView
extends Node
## Colours the skinned model by the influence of one bone.

const TEXTURE_WIDTH := 1024

@export var material: ShaderMaterial


## Shows how much every vertex follows [param bone], or the normal look of the
## model when it is -1.
func show_bone(rig: Rig, bone: int) -> void:
	for mesh_instance: MeshInstance3D in rig.meshes.get_children():
		for surface in mesh_instance.mesh.get_surface_count():
			var colored: ShaderMaterial = null
			if bone >= 0:
				colored = material.duplicate()
				colored.set_shader_parameter("weights", _create_texture(mesh_instance.mesh, surface, bone))
			mesh_instance.set_surface_override_material(surface, colored)


func _create_texture(mesh: Mesh, surface: int, bone: int) -> ImageTexture:
	var arrays := mesh.surface_get_arrays(surface)
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var count: int = arrays[Mesh.ARRAY_VERTEX].size()
	# Files can have eight bones per vertex instead of four.
	var influences := weights.size() / count
	var height := ceili(float(count) / TEXTURE_WIDTH)
	var values := PackedFloat32Array()
	values.resize(TEXTURE_WIDTH * height)
	for i in weights.size():
		if bones[i] == bone:
			values[i / influences] += weights[i]
	var image := Image.create_from_data(TEXTURE_WIDTH, height, false, Image.FORMAT_RF, values.to_byte_array())
	return ImageTexture.create_from_image(image)
