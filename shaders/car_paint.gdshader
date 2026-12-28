shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
// Automotive paint: base coat with metallic flakes under a controllable clearcoat layer.

uniform vec4 base_color : source_color = vec4(0.6, 0.02, 0.03, 1.0);
uniform float metalness : hint_range(0.0, 1.0) = 0.55;
uniform float base_roughness : hint_range(0.05, 1.0) = 0.38;
uniform float flake_amount : hint_range(0.0, 1.0) = 0.35;
uniform float flake_scale = 420.0;
uniform float pearl : hint_range(0.0, 1.0) = 0.25;
// clearcoat controls, exposed in the garage
uniform float clearcoat : hint_range(0.0, 1.0) = 1.0;
uniform float clearcoat_gloss : hint_range(0.0, 1.0) = 0.95;
uniform float rain = 0.0;

varying vec3 lp;

vec3 hash3(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.xxy + p.yxx) * p.zyx);
}

void vertex() {
	lp = VERTEX;
}

void fragment() {
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	// flakes are sub-pixel at a distance: fade them out before they shimmer
	vec3 fp = lp * flake_scale;
	float fade = 1.0 - smoothstep(0.35, 1.1, length(fwidth(fp)));
	vec3 h = hash3(floor(fp));
	vec3 n = NORMAL;
	if (fade > 0.0) {
		n = normalize(NORMAL + (h - 0.5) * flake_amount * 0.55 * fade);
	}
	vec3 shift = mix(base_color.rgb, base_color.brg, 0.35);
	ALBEDO = mix(base_color.rgb, shift, pearl * pow(1.0 - facing, 2.5));
	METALLIC = metalness;
	ROUGHNESS = clamp(base_roughness + (h.x - 0.5) * 0.2 * flake_amount * fade, 0.05, 1.0);
	SPECULAR = 0.5;
	NORMAL = n;
	// beads of water roughen the coat a little in the rain
	CLEARCOAT = clearcoat;
	CLEARCOAT_ROUGHNESS = mix(0.45, 0.01, clearcoat_gloss) + rain * 0.03;
	// with a full coat the base should still look glossy through SSR and probes, which only see ROUGHNESS
	ROUGHNESS = mix(ROUGHNESS, min(ROUGHNESS, 0.16), clearcoat * clearcoat_gloss);
}
