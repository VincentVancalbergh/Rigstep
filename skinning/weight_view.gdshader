shader_type spatial;
render_mode cull_disabled;
// Colours the model by the influence of one bone.

// The weight of every vertex, in rows.
uniform sampler2D weights : filter_nearest, repeat_disable;
uniform sampler2D gradient : source_color, repeat_disable;

varying float weight;

void vertex() {
	int width = textureSize(weights, 0).x;
	weight = texelFetch(weights, ivec2(VERTEX_ID % width, VERTEX_ID / width), 0).r;
}

void fragment() {
	ALBEDO = texture(gradient, vec2(weight, 0.5)).rgb;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}
