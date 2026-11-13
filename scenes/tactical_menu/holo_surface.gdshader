// Holographic projection surfaces for the armory set.
// mode 0 = workbench grid, 1 = tactical map, 2 = rack status LEDs, 3 = ring.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

uniform int mode = 0;
uniform vec4 tint : source_color = vec4(0.0, 0.898, 1.0, 1.0);
uniform vec4 alt_tint : source_color = vec4(1.0, 0.541, 0.0, 1.0);
uniform float intensity = 1.0;
uniform vec2 cells = vec2(24.0, 10.0);

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}

float grid_line(vec2 uv, vec2 n, float w) {
	vec2 g = abs(fract(uv * n) - 0.5);
	vec2 fw = fwidth(uv * n) * w;
	vec2 l = 1.0 - smoothstep(vec2(0.0), fw, 0.5 - g);
	return max(l.x, l.y);
}

void fragment() {
	vec2 uv = UV;
	vec3 c = vec3(0.0);
	float a = 0.0;
	float border = smoothstep(0.0, 0.06, min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y)));
	if (mode == 0) {
		float g = grid_line(uv, cells, 1.4) * 0.55 + grid_line(uv, cells * 0.25, 1.8) * 0.45;
		float scan = smoothstep(0.03, 0.0, abs(fract(uv.x - TIME * 0.08) - 0.5));
		c = tint.rgb * (g * 0.5 + scan * 0.35);
		c += tint.rgb * (1.0 - border) * 0.25;
		a = 1.0;
	} else if (mode == 1) {
		float h = noise(uv * 5.0) * 0.65 + noise(uv * 13.0) * 0.35;
		float contour = 1.0 - smoothstep(0.0, 0.06, abs(fract(h * 9.0) - 0.5) * 2.0 - 0.0);
		contour = smoothstep(0.75, 1.0, contour);
		float g = grid_line(uv, cells, 1.2);
		vec2 obj = vec2(0.62, 0.38);
		float ping = smoothstep(0.012, 0.0, abs(length((uv - obj) * vec2(1.6, 1.0)) - fract(TIME * 0.45) * 0.25));
		float dot_o = smoothstep(0.018, 0.006, length((uv - obj) * vec2(1.6, 1.0)));
		c = tint.rgb * (contour * 0.45 + g * 0.18) + alt_tint.rgb * (ping * 0.8 + dot_o * 1.4);
		c *= border;
		a = 1.0;
	} else if (mode == 2) {
		vec2 cell = floor(uv * cells);
		vec2 f = fract(uv * cells);
		float led = smoothstep(0.42, 0.25, length(f - 0.5));
		float rnd = hash(cell);
		float blink = step(0.35, fract(TIME * (0.4 + rnd * 2.2) + rnd * 7.0));
		vec3 lc = rnd > 0.82 ? alt_tint.rgb : tint.rgb;
		c = lc * led * blink * (0.35 + rnd * 0.65);
		a = 1.0;
	} else {
		float r = length(uv - 0.5) * 2.0;
		float ring = smoothstep(0.03, 0.0, abs(r - 0.92)) + smoothstep(0.015, 0.0, abs(r - 0.7)) * 0.6;
		float ang = atan(uv.y - 0.5, uv.x - 0.5);
		float ticks = step(0.8, fract(ang * 12.0 / 6.2831 + TIME * 0.05)) * smoothstep(0.02, 0.0, abs(r - 0.82));
		c = tint.rgb * (ring + ticks * 0.8);
		c += tint.rgb * smoothstep(1.0, 0.0, r) * 0.08;
		a = 1.0;
	}
	ALBEDO = c * intensity;
	ALPHA = a;
}
