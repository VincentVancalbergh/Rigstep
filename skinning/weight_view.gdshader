shader_type spatial;
render_mode cull_disabled;
// Colours the model by the influence of one bone.

// The weight of every vertex, in rows.
uniform sampler2D weights : filter_nearest, repeat_disable;
uniform sampler2D gradient : source_color, repeat_disable;

// While painting: the hover area, and where the edge of the brush can show.
uniform sampler2D marks : filter_nearest, repeat_disable, hint_default_black;
uniform sampler2D rest_positions : filter_nearest, repeat_disable, hint_default_black;
uniform vec4 mark_color : source_color = vec4(1.0, 0.1, 0.9, 1.0);
uniform vec3 brush_center;
uniform vec3 other_center;
uniform float brush_radius = 0.0;

varying float weight;
varying vec2 mark;
varying vec3 rest_position;

void vertex() {
	int width = textureSize(weights, 0).x;
	ivec2 cell = ivec2(VERTEX_ID % width, VERTEX_ID / width);
	weight = texelFetch(weights, cell, 0).r;
	// Without these, the marks are whatever the graphics card has in memory.
	mark = vec2(0.0);
	rest_position = vec3(0.0);
	if (textureSize(marks, 0) == textureSize(weights, 0)) {
		mark = texelFetch(marks, cell, 0).rg;
		rest_position = texelFetch(rest_positions, cell, 0).rgb;
	}
}

void fragment() {
	vec3 color = texture(gradient, vec2(weight, 0.5)).rgb;
	color = mix(color, mark_color.rgb, clamp(mark.x, 0.0, 1.0) * 0.6);
	float from_center = min(distance(rest_position, brush_center), distance(rest_position, other_center));
	float from_edge = abs(from_center - brush_radius) / max(fwidth(from_center), 0.000001);
	float edge = step(0.000001, brush_radius) * step(0.01, mark.y) * (1.0 - smoothstep(0.7, 1.7, from_edge));
	ALBEDO = mix(color, vec3(1.0), edge);
	EMISSION = vec3(edge);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}
