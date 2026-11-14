// Holographic terrain projection for the command table (MapBriefingController).
// Additive fresnel hologram: cyan on flat ground, amber on steep walls/edges,
// world-space scanlines + topographic contours, flicker and a radial edge fade.
shader_type spatial;
render_mode blend_add, cull_disabled, unshaded;

uniform vec4 cyan_tint : source_color = vec4(0.0, 0.898, 1.0, 1.0); // #00E5FF
uniform vec4 amber_tint : source_color = vec4(1.0, 0.541, 0.0, 1.0); // #FF8A00
uniform vec3 table_center = vec3(0.0); // world position of the projector axis
uniform float table_radius = 0.65;
uniform float scan_density = 28.0;
uniform float scan_speed = 1.4;
uniform float contour_step = 0.025; // metres between elevation contours
uniform float flicker_amount = 0.08;
uniform float intensity = 1.0;

varying vec3 world_pos;
varying vec3 world_normal;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

float hash21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	// Fresnel rim: bright silhouette, dim facing surfaces.
	float fresnel = pow(1.0 - abs(dot(NORMAL, VIEW)), 3.0);
	// Steep walls and hard edges shift cyan -> amber.
	float steep = 1.0 - abs(world_normal.y);
	vec3 base = mix(cyan_tint.rgb, amber_tint.rgb, smoothstep(0.35, 0.80, steep));

	// Horizontal scanlines sweeping upward through the projection.
	float sf = fract(world_pos.y * scan_density - TIME * scan_speed);
	float scan = smoothstep(0.0, 0.04, sf) * smoothstep(0.10, 0.04, sf);

	// Topographic contour lines every contour_step metres of elevation.
	float elev = world_pos.y / contour_step;
	float cf = fract(elev);
	float cw = max(fwidth(elev) * 1.5, 0.02);
	float contour = 1.0 - smoothstep(0.0, cw, min(cf, 1.0 - cf));

	// Projector flicker: coarse temporal steps + fine per-pixel shimmer.
	float flick = 1.0 - flicker_amount + flicker_amount * hash21(vec2(floor(TIME * 24.0), 7.0));
	flick *= 0.97 + 0.03 * hash21(world_pos.xz * 40.0 + vec2(floor(TIME * 12.0)));

	// Vertical radial fade at the outer edge of the command table.
	float r = length(world_pos.xz - table_center.xz);
	float radial = 1.0 - smoothstep(table_radius * 0.80, table_radius, r);

	float body = 0.16 + fresnel * 0.85 + scan * 0.30 + contour * 0.45;
	ALBEDO = base * body * intensity * flick;
	ALPHA = radial * clamp(0.30 + fresnel * 0.70 + scan * 0.20 + contour * 0.25, 0.0, 1.0);
}