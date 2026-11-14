// Blueprint placeholder for map previews with no texture (e.g. RANDOM).
shader_type canvas_item;

uniform vec4 paper : source_color = vec4(0.02, 0.09, 0.16, 1.0);
uniform vec4 ink : source_color = vec4(0.0, 0.898, 1.0, 1.0);
uniform float seed = 0.0;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7)) + seed) * 43758.5453); }

float line(vec2 uv, float n, float w) {
	vec2 g = abs(fract(uv * n) - 0.5);
	vec2 fw = fwidth(uv * n) * w;
	vec2 l = 1.0 - smoothstep(vec2(0.0), fw, 0.5 - g);
	return max(l.x, l.y);
}

void fragment() {
	vec2 uv = UV * vec2(16.0 / 9.0, 1.0);
	float g = line(uv, 6.0, 1.2) * 0.35 + line(uv, 24.0, 1.0) * 0.12;
	// Blocky "buildings" so it reads as a map, not a plain grid.
	vec2 cell = floor(uv * 6.0);
	float b = step(0.62, hash(cell));
	vec2 f = fract(uv * 6.0);
	float edge = b * (1.0 - smoothstep(0.0, 0.04, min(min(f.x, 1.0 - f.x), min(f.y, 1.0 - f.y)) - 0.12));
	float scan = smoothstep(0.02, 0.0, abs(fract(UV.y - TIME * 0.12) - 0.5));
	vec3 col = paper.rgb + ink.rgb * (g + edge * 0.55 + scan * 0.25);
	// "?" style centre mark for the classified rotation.
	float r = length((UV - 0.5) * vec2(16.0 / 9.0, 1.0));
	col += ink.rgb * smoothstep(0.012, 0.0, abs(r - 0.16)) * 0.9;
	COLOR = vec4(col, 1.0);
}
