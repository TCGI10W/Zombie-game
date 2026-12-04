// NIGHT SHIFT post pass (under the HUD), driven by scripts/world/horror_director.gd.
//
// Deliberately NOT in here any more:
//   * base_dark  -- the arena used to darken the scene AND this pass darkened
//                   it again. Light state has one owner now (HorrorLightGrid)
//                   and the Environment is written once at round start.
//   * the white-burn jumpscare flash and the single-frame colour inversion --
//                   they were the cheap part of the old mode.
//
// What it does now:
//   dread   0..1  cold desaturation + a vignette that closes in but never
//                  past 0.72, so the mode stays playable at maximum Dread
//   pulse   0..1  heartbeat throb of that vignette
//   glitch  0..1  torn scanlines / channel shift (capped)
//   static_amt 0..1  analogue snow when the Lamplighter is close
//   snuff   0..1  a violet-black tide from the edges when a Gloom Wisp takes
//                  your flashlight
//   dawn    0..1  the ending: warm amber light floods in from the windows
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float dread = 0.0;
uniform float pulse = 0.0;
uniform float glitch = 0.0;
uniform float static_amt = 0.0;
uniform float snuff = 0.0;
uniform float dawn = 0.0;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 c = uv - 0.5;
	float r2 = dot(c, c);

	// Slow breathing lens at high Dread
	float breathe = sin(TIME * (1.1 + dread * 1.9)) * 0.010 * dread;
	uv += c * r2 * breathe * 4.0;

	if (glitch > 0.001) {
		float g = min(glitch, 0.7);
		float band = floor(uv.y * 38.0 + floor(TIME * 24.0) * 7.0);
		float tear = step(1.0 - g * 0.5, hash(vec2(band, floor(TIME * 30.0))));
		uv.x += (hash(vec2(band * 1.7, TIME)) - 0.5) * 0.10 * tear * g;
	}

	// Channel split stays in the "lens" range: readable at every Dread level,
	// and the HUD (drawn above this pass) keeps clean text.
	float split = 0.0006 + dread * 0.0010 + min(glitch, 0.7) * 0.004 + snuff * 0.006;
	vec2 off = normalize(c + 0.0001) * split * (0.4 + r2 * 3.0);
	vec3 col;
	col.r = texture(screen_tex, uv + off).r;
	col.g = texture(screen_tex, uv).g;
	col.b = texture(screen_tex, uv - off).b;

	// Dread drains colour toward a cold blue-grey (never to black)
	float l = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(col, vec3(l) * vec3(0.86, 0.94, 1.06), clamp(dread * 0.7, 0.0, 0.72));

	// Vignette: closes in with Dread, throbs with the heartbeat, hard-capped
	float tunnel = clamp(dread * 0.78 + pulse * 0.2 * dread, 0.0, 0.72);
	float edge = smoothstep(0.04, 0.44 - tunnel * 0.2, r2 * (1.0 + tunnel * 1.5));
	col *= 1.0 - edge * tunnel;
	col = mix(col, col * vec3(1.10, 0.62, 0.66), edge * pulse * dread * 0.5);

	// Gloom Wisp snuff: a violet-black tide from the frame edge
	if (snuff > 0.001) {
		float tide = smoothstep(0.10, 0.52, r2 * (1.0 + snuff * 1.8));
		col = mix(col, vec3(0.07, 0.03, 0.13), tide * snuff * 0.85);
	}

	if (static_amt > 0.001) {
		float s = hash(uv * vec2(640.0, 360.0) + fract(TIME * 13.7) * 77.0);
		float bar = smoothstep(0.0, 0.08, abs(fract(uv.y * 0.6 - TIME * 0.35) - 0.5));
		col = mix(col, vec3(s), static_amt * (0.28 + 0.30 * (1.0 - bar)));
	}

	// DAWN: warm light rolls in from the top of the frame
	if (dawn > 0.001) {
		float grad = smoothstep(1.05, -0.15, uv.y);
		col = mix(col, col * vec3(1.55, 1.22, 0.86) + vec3(0.10, 0.06, 0.02) * grad, dawn);
		col = mix(col, vec3(1.0, 0.86, 0.62), dawn * dawn * 0.32 * grad);
	}

	COLOR = vec4(max(col, vec3(0.0)), 1.0);
}
