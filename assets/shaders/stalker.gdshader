// The thing that follows you: a near-black body with a sick pale rim, whose
// vertices shiver in place so it never quite holds still.
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;

uniform float jitter = 0.01;
uniform float fade = 1.0;
uniform vec3 rim_color : source_color = vec3(0.55, 0.6, 0.58);

float hash(vec3 p) {
	return fract(sin(dot(p, vec3(12.9898, 78.233, 37.719))) * 43758.5453);
}

void vertex() {
	float t = floor(TIME * 18.0);
	vec3 n = vec3(hash(VERTEX + t), hash(VERTEX.yzx + t), hash(VERTEX.zxy + t)) - 0.5;
	VERTEX += n * jitter;
}

void fragment() {
	ALBEDO = vec3(0.012, 0.011, 0.012);
	ROUGHNESS = 1.0;
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	EMISSION = rim_color * rim * 0.35 * fade;
	ALPHA = fade;
}
