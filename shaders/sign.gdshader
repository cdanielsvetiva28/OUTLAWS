shader_type spatial;
render_mode cull_disabled, diffuse_burley;
// Projecting signs and billboards. INSTANCE_CUSTOM = (width, height, hue, seed)

uniform float night = 1.0;
varying flat vec4 info;

float h1(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

vec3 hue(float h) {
	return clamp(abs(mod(h * 6.0 + vec3(0.0, 4.0, 2.0), 6.0) - 3.0) - 1.0, 0.0, 1.0);
}

void vertex() {
	info = INSTANCE_CUSTOM;
}

void fragment() {
	vec2 p = UV * info.xy;
	float seed = info.w;
	vec3 main = mix(vec3(1.0), hue(info.z), 0.88);
	vec3 second = mix(vec3(1.0), hue(fract(info.z + 0.12 + 0.4 * h1(vec2(seed, 1.0)))), 0.7);
	vec2 e = min(p, info.xy - p);
	float border = 1.0 - smoothstep(0.10, 0.14, min(e.x, e.y));
	bool tall = info.y > info.x;
	float cell = tall ? info.x * 0.78 : info.y * 0.62;
	vec2 q = tall ? vec2((p.x - info.x * 0.11) / cell, fract(p.y / (cell * 1.12)) * 1.12) : vec2(fract((p.x - 0.2) / (cell * 0.8)) * 0.8 / 0.72, (p.y - info.y * 0.19) / cell);
	vec2 id = tall ? vec2(floor(p.y / (cell * 1.12)), seed) : vec2(floor((p.x - 0.2) / (cell * 0.8)), seed);
	float ink = 0.0;
	if (q.x > 0.06 && q.x < 0.94 && q.y > 0.06 && q.y < 0.94) {
		// strokes on a 4x4 lattice, made to feel like characters without being any real brand
		vec2 g = q * 4.0;
		float hz = step(0.45, h1(floor(g) + id * 13.0)) * step(abs(fract(g.y) - 0.5), 0.20);
		float vt = step(0.52, h1(floor(g) + id * 29.0 + 7.0)) * step(abs(fract(g.x) - 0.5), 0.20);
		ink = max(hz, vt);
	}
	float blink = h1(vec2(seed, 3.0)) > 0.9 ? 0.55 + 0.45 * step(0.5, fract(TIME * 0.7 + seed)) : 1.0;
	bool lightbox = h1(vec2(seed, 5.0)) > 0.5;
	vec3 col = lightbox ? mix(main * 0.55, vec3(1.0), ink) : mix(main * 0.03, second, ink);
	col = mix(col, main, border);
	ALBEDO = col * 0.3;
	ROUGHNESS = 0.3;
	EMISSION = FRONT_FACING || true ? col * blink * mix(0.35, 3.2, night) : vec3(0.0);
}
