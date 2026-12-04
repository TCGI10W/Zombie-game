shader_type spatial;
render_mode unshaded, cull_back, shadows_disabled, fog_disabled;

// GLOOM WISP -- a mote of living dark that drinks lamp light.
// Deliberately NOT emissive in the middle: it reads as a hole in the scene
// with a cold violet edge, so it is easy to pick out in a lit room and
// almost invisible in an unlit one (which is exactly the threat).

uniform vec4 rim_color : source_color = vec4(0.66, 0.44, 1.0, 1.0);
uniform vec4 core_color : source_color = vec4(0.015, 0.012, 0.03, 1.0);
uniform float feed : hint_range(0.0, 1.0) = 0.0;
uniform float seed = 0.0;

varying vec3 v_nrm;
varying vec3 v_view;

void vertex() {
	float wob = sin(TIME * 3.1 + VERTEX.y * 7.0 + seed * 6.283);
	float wob2 = sin(TIME * 5.3 + VERTEX.x * 9.0 - seed * 3.1);
	VERTEX += NORMAL * (wob * 0.028 + wob2 * 0.014) * (1.0 + feed * 1.4);
	v_nrm = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_view = normalize((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
}

void fragment() {
	float f = pow(1.0 - clamp(abs(dot(normalize(v_nrm), -normalize(v_view))), 0.0, 1.0), 2.4);
	float pulse = 0.72 + 0.28 * sin(TIME * (4.0 + feed * 9.0) + seed * 12.0);
	vec3 col = mix(core_color.rgb, rim_color.rgb * (0.7 + feed * 1.6), clamp(f * pulse, 0.0, 1.0));
	ALBEDO = col;
	ALPHA = 1.0;
}
