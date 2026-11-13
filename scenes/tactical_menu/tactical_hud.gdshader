// Tactical HUD glass: post-process for the main menu overlay.
// Drawn by a full-rect ColorRect placed LAST inside HUD_Overlay, so it reads
// the already-drawn 3D world + HUD widgets from the screen texture and
// re-renders them through curved, scanlined, hex-etched glass.
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;

uniform float curvature = 0.03;
uniform float aberration = 0.0012;           // UV offset at the edges
uniform float scanline_strength = 0.055;
uniform float hex_alpha = 0.06;
uniform float hex_scale = 46.0;              // hex cells across the screen height
uniform vec4 glass_tint : source_color = vec4(0.0, 0.898, 1.0, 1.0);
uniform vec4 amber_tint : source_color = vec4(1.0, 0.541, 0.0, 1.0);
uniform float vignette = 0.42;
uniform float flicker = 0.012;

vec2 barrel(vec2 uv) {
	vec2 c = uv - 0.5;
	float r2 = dot(c, c);
	return 0.5 + c * (1.0 + curvature * r2 * 4.0) / (1.0 + curvature);
}

// Distance to the nearest hex-cell edge (0 at edge, ~0.5 at centre).
float hex_edge(vec2 p) {
	const vec2 s = vec2(1.0, 1.7320508);
	vec4 hc = floor(vec4(p, p - vec2(0.5, 1.0)) / s.xyxy) + 0.5;
	vec4 h = vec4(p - hc.xy * s, p - (hc.zw + 0.5) * s);
	vec2 q = dot(h.xy, h.xy) < dot(h.zw, h.zw) ? h.xy : h.zw;
	q = abs(q);
	return 0.5 - max(dot(q, s * 0.5), q.x);
}

void fragment() {
	vec2 suv = barrel(SCREEN_UV);
	vec2 from_c = suv - 0.5;
	// Aberration grows toward the edges (0 in the centre, full at the rim).
	float edge = smoothstep(0.18, 0.72, length(from_c) * 1.41421);
	vec2 ca = normalize(from_c + 1e-5) * aberration * edge;

	float r = textureLod(screen_tex, suv + ca, 0.0).r;
	float g = textureLod(screen_tex, suv, 0.0).g;
	float b = textureLod(screen_tex, suv - ca, 0.0).b;
	vec3 col = vec3(r, g, b);

	// Scanlines.
	float sl = sin(UV.y * 420.0 + TIME * 3.0) * 0.5 + 0.5;
	col *= 1.0 - scanline_strength * sl;

	// Hex / grid micro-pattern etched into the glass.
	float aspect = SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x;
	vec2 hp = vec2(suv.x * aspect, suv.y) * hex_scale;
	float hx = 1.0 - smoothstep(0.0, 0.045, hex_edge(hp));
	vec3 etch = mix(glass_tint.rgb, amber_tint.rgb, smoothstep(0.35, 1.0, suv.x));
	col = mix(col, etch, hx * hex_alpha);

	// Slow sweep band + flicker.
	float sweep = smoothstep(0.0, 0.02, 0.02 - abs(fract(TIME * 0.07) * 1.3 - 0.15 - suv.y));
	col += glass_tint.rgb * sweep * 0.035;
	col *= 1.0 - flicker * (sin(TIME * 61.0) * 0.5 + 0.5);

	// Vignette + black outside the curved glass.
	float v = smoothstep(0.85, 0.25, length(from_c * vec2(1.0, 1.15)));
	col *= mix(1.0 - vignette, 1.0, v);
	vec2 inside = step(vec2(0.0), suv) * step(suv, vec2(1.0));
	col *= inside.x * inside.y;

	COLOR = vec4(col, 1.0);
}
