// Fear pass over the 3D view (under the HUD), driven by the horror director.
//   fear    0..1  tunnel vision, drained colour, breathing warp, shaky split
//   pulse   0..1  heartbeat throb of the tunnel
//   glitch  0..1  torn scanlines, channel shift, blocky smear
//   scare   0..1  jumpscare flash (white burn -> red)
//   static_amt 0..1 analog TV snow (something is near)
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float fear = 0.0;
uniform float pulse = 0.0;
uniform float glitch = 0.0;
uniform float scare = 0.0;
uniform float static_amt = 0.0;
uniform float base_dark = 0.0;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 c = uv - 0.5;
	float r2 = dot(c, c);

	// Breathing lens: the edges swell in and out
	float breathe = sin(TIME * (1.4 + fear * 2.2)) * 0.012 * fear;
	uv += c * r2 * breathe * 4.0;

	// Glitch: horizontal tears in random bands
	if (glitch > 0.0) {
		float band = floor(uv.y * 38.0 + floor(TIME * 24.0) * 7.0);
		float tear = step(1.0 - glitch * 0.55, hash(vec2(band, floor(TIME * 30.0))));
		uv.x += (hash(vec2(band * 1.7, TIME)) - 0.5) * 0.12 * tear * glitch;
		vec2 block = floor(uv * vec2(24.0, 14.0)) / vec2(24.0, 14.0);
		float bsel = step(1.0 - glitch * 0.25, hash(block + floor(TIME * 12.0)));
		uv = mix(uv, block + vec2(0.02, 0.0), bsel * 0.6);
	}

	float split = 0.0015 + fear * 0.004 + glitch * 0.02 + scare * 0.015;
	vec2 off = normalize(c + 0.0001) * split * (0.4 + r2 * 3.0);
	off += vec2(sin(TIME * 41.0), cos(TIME * 37.0)) * 0.0012 * fear * fear;
	vec3 col;
	col.r = texture(screen_tex, uv + off).r;
	col.g = texture(screen_tex, uv).g;
	col.b = texture(screen_tex, uv - off).b;

	// Fear drains colour, pushing everything toward a sick green-grey
	float l = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(col, vec3(l) * vec3(0.92, 1.0, 0.94), clamp(fear * 0.75, 0.0, 0.8));
	col *= 1.0 - base_dark * 0.25;

	// Tunnel vision that throbs with the heartbeat
	float tunnel = fear * 0.85 + pulse * 0.25 * fear;
	float edge = smoothstep(0.05, 0.42 - tunnel * 0.2, r2 * (1.0 + tunnel * 1.6));
	col *= 1.0 - edge * clamp(tunnel, 0.0, 0.97);
	col = mix(col, col * vec3(1.15, 0.45, 0.45), edge * pulse * fear * 0.6);

	// TV snow and rolling bar
	if (static_amt > 0.0) {
		float s = hash(uv * vec2(640.0, 360.0) + fract(TIME * 13.7) * 77.0);
		float bar = smoothstep(0.0, 0.08, abs(fract(uv.y * 0.6 - TIME * 0.35) - 0.5));
		col = mix(col, vec3(s), static_amt * (0.35 + 0.35 * (1.0 - bar)));
	}

	// Jumpscare flash: overexposed white that bleeds to red
	col = mix(col, vec3(1.0, 0.92, 0.88) * (1.0 - l * 0.4), clamp(scare * 1.6 - 0.6, 0.0, 1.0));
	col = mix(col, col.rrr * vec3(1.4, 0.1, 0.08), clamp(scare * 1.3, 0.0, 0.7));
	// invert a frame at the peak
	col = mix(col, 1.0 - col, step(0.92, scare));

	COLOR = vec4(max(col, vec3(0.0)), 1.0);
}
