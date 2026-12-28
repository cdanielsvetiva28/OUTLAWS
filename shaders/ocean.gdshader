shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
// Open water out to the horizon. Waves are normals only; they widen and soften with distance, so nothing shimmers.

uniform sampler2D noise : filter_linear_mipmap_anisotropic, repeat_enable, hint_default_black;
uniform vec3 deep : source_color = vec3(0.012, 0.055, 0.075);
uniform vec3 shallow : source_color = vec3(0.05, 0.22, 0.22);

varying vec3 wp;

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

vec2 slope(vec2 uv, float e) {
	float h = texture(noise, uv).r;
	return vec2(texture(noise, uv + vec2(e, 0.0)).r - h, texture(noise, uv + vec2(0.0, e)).r - h);
}

void fragment() {
	float dist = length(VERTEX);
	float close = 1.0 - smoothstep(60.0, 700.0, dist);
	vec2 s = slope(wp.xz / 23.0 + TIME * vec2(0.021, 0.013), 0.012) * close * 0.5;
	s += slope(wp.zx / 71.0 - TIME * vec2(0.008, 0.011), 0.012) * mix(0.25, 0.45, close);
	vec3 n = normalize(vec3(-s.x, 0.55, -s.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	ALBEDO = mix(deep, shallow, clamp(0.25 + s.x * 1.5, 0.0, 1.0) * close);
	ROUGHNESS = mix(0.28, 0.07, close);
	SPECULAR = 0.45;
	METALLIC = 0.0;
}
