shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;

// A floor grid with a line every 10 cm and a stronger one every metre.
varying vec3 world;

float line(vec2 p) {
	vec2 width = fwidth(p);
	vec2 g = abs(fract(p - 0.5) - 0.5) / width;
	float fade = 1.0 - smoothstep(0.2, 0.6, max(width.x, width.y));
	return (1.0 - min(min(g.x, g.y), 1.0)) * fade;
}

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float strength = max(line(world.xz * 10.0) * 0.15, line(world.xz) * 0.45);
	ALBEDO = vec3(0.8);
	ALPHA = strength * (1.0 - smoothstep(5.0, 20.0, length(world.xz)));
}
