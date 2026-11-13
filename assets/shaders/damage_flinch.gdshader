shader_type canvas_item;
// Full-screen damage / suppression overlay for CombatHUDFeedback.
// health_ratio 1 + suppression 0 + flinch 0 leaves the image untouched.

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float health_ratio : hint_range(0.0, 1.0) = 1.0;
uniform float suppression_intensity : hint_range(0.0, 1.0) = 0.0;
// Short spike set on each incoming hit (decays in script).
uniform float flinch : hint_range(0.0, 1.0) = 0.0;
uniform vec4 vignette_color : source_color = vec4(0.30, 0.01, 0.03, 1.0);
uniform float aberration_px = 9.0;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 c = uv - vec2(0.5);
	float hp = clamp(health_ratio, 0.0, 1.0);
	float hurt = 1.0 - hp;
	float low = 1.0 - smoothstep(0.05, 0.45, hp);

	// Heartbeat-like pulse, faster as health drops.
	float rate = mix(1.0, 2.2, low);
	float beat = pow(max(0.0, sin(TIME * rate * 6.2831853)), 6.0);
	float pulse = clamp(low * (0.3 + 0.7 * beat) + suppression_intensity * 0.65 + flinch, 0.0, 1.5);

	// Red chromatic-aberration pulse: red channel pushed outward from centre.
	vec2 off = c * pulse * aberration_px * SCREEN_PIXEL_SIZE.x * 2.0;
	vec3 col;
	col.r = texture(screen_tex, uv + off).r;
	col.g = texture(screen_tex, uv).g;
	col.b = texture(screen_tex, uv - off * 0.5).b;
	col.r += pulse * 0.06 * length(c);

	// Desaturation below 30% health.
	float desat = (1.0 - smoothstep(0.0, 0.3, hp)) * 0.85;
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(col, vec3(lum), desat);

	// Radial vignette.
	float r = length(c * vec2(1.0, 1.15)) * 1.414;
	float edge = smoothstep(0.3, 1.0, r);
	float vig = hurt * 0.75 + suppression_intensity * 0.5 + flinch * 0.35 + low * beat * 0.25;
	col = mix(col, vignette_color.rgb, clamp(edge * vig, 0.0, 0.92));
	col *= 1.0 - edge * suppression_intensity * 0.35;

	COLOR = vec4(col, 1.0);
}
