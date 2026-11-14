// Gentle bodycam lens: mild barrel distortion, edge-only chromatic
// aberration and a soft corner vignette. Drawn on a full-rect ColorRect in a
// CanvasLayer under the HUD (and under the PostFX grade).
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float barrel_power = 0.038;
uniform float chromatic_aberration = 0.0014;
uniform float vignette = 0.22;
uniform float vignette_softness = 0.55;
uniform float strength = 1.0;

vec2 barrel(vec2 uv, float k) {
	vec2 c = uv - 0.5;
	float r2 = dot(c, c);
	// Rescale so the corners stay on screen (no black wedges)
	float edge = 1.0 + k * 0.5;
	return 0.5 + c * (1.0 + k * r2) / edge;
}

void fragment() {
	float k = barrel_power * strength;
	vec2 uv = barrel(SCREEN_UV, k);
	vec2 c = uv - 0.5;
	float r2 = dot(c, c);
	// Aberration grows with r^2 so the centre stays perfectly sharp
	vec2 ca = c * r2 * chromatic_aberration * strength * 8.0;
	vec3 col;
	col.r = textureLod(screen_tex, uv + ca, 0.0).r;
	col.g = textureLod(screen_tex, uv, 0.0).g;
	col.b = textureLod(screen_tex, uv - ca, 0.0).b;
	// Corner vignette: elliptical, only darkens the outer region
	vec2 vc = (SCREEN_UV - 0.5) * vec2(1.0, 0.82);
	float v = smoothstep(0.5 - vignette_softness * 0.5, 0.78, length(vc) * 1.18);
	col *= 1.0 - v * vignette * strength;
	COLOR = vec4(col, 1.0);
}
