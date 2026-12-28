shader_type sky;
render_mode use_half_res_pass;
// Clear-sky colour comes from a table fitted to a reference photo (tools/sky/match_sky.py).
// Volumetric clouds are ray-marched on top in the half resolution pass.

uniform sampler2D sky_table : filter_linear, repeat_disable;
uniform sampler3D cloud_noise : filter_linear_mipmap, repeat_enable;
uniform vec3 sun_dir = vec3(0.0, 0.5, -0.8);
uniform vec3 sun_color : source_color = vec3(1.0);
uniform float sun_energy = 1.0;
uniform float sky_energy = 1.0;
uniform float night : hint_range(0.0, 1.0) = 0.0;
uniform vec3 city_glow : source_color = vec3(0.0);
uniform vec3 ground_color : source_color = vec3(0.12);
uniform float cloud_coverage : hint_range(0.0, 1.0) = 0.4;
uniform float cloud_density = 0.028;
uniform float cloud_time = 0.0;
uniform int cloud_steps = 40;
/** Panorama with the sun on its centre column (tools/sky/export_hdri.py). */
uniform sampler2D hdri : filter_linear_mipmap, repeat_enable;
/** 0 procedural, 1 HDRI in reflections and ambient only, 2 HDRI everywhere. */
uniform int hdri_mode = 0;

const float BASE = 1100.0;
const float TOP = 2500.0;
const float EARTH = 640000.0; // shrunk so the layer meets the skyline

vec3 clear_sky(vec3 d) {
	vec2 a = normalize(d.xz + vec2(1e-5)), b = normalize(sun_dir.xz + vec2(1e-5));
	float u = acos(clamp(dot(a, b), -1.0, 1.0)) / PI;
	float v = sqrt(clamp(asin(clamp(d.y, -1.0, 1.0)) / (PI * 0.5), 0.0, 1.0));
	return texture(sky_table, vec2(u, v)).rgb * sky_energy;
}

float remap(float x, float a, float b) {
	return clamp((x - a) / (b - a), 0.0, 1.0);
}

float density(vec3 p, float h, bool fine) {
	vec3 w = p + vec3(cloud_time * 9.0, 0.0, cloud_time * 4.0);
	float shape = textureLod(cloud_noise, w * 0.000165, 0.0).r;
	float wide = textureLod(cloud_noise, w.xzy * vec3(0.000041, 0.000041, 0.0) + vec3(0.0, 0.0, 0.37), 0.0).r;
	float profile = smoothstep(0.0, 0.10, h) * smoothstep(1.0, 0.35, h);
	float d = remap(shape * 0.72 + wide * 0.28, 1.0 - cloud_coverage * mix(1.0, 0.86, h), 1.0) * profile;
	if (fine && d > 0.0) {
		float e = textureLod(cloud_noise, w * 0.00125, 0.0).g;
		d = remap(d, (1.0 - e) * 0.32, 1.0);
	}
	return d;
}

float hg(float c, float g) {
	return (1.0 - g * g) / (4.0 * PI * pow(1.0 + g * g - 2.0 * g * c, 1.5));
}

vec4 clouds(vec3 d, int steps, float jitter) {
	if (d.y < 0.015 || cloud_coverage <= 0.01) {
		return vec4(0.0);
	}
	float b = EARTH * d.y;
	float t0 = -b + sqrt(b * b + 2.0 * EARTH * BASE + BASE * BASE);
	float t1 = -b + sqrt(b * b + 2.0 * EARTH * TOP + TOP * TOP);
	t1 = min(t1, t0 + 9000.0);
	float dt = (t1 - t0) / float(steps);
	float c = dot(d, sun_dir);
	float phase = mix(hg(c, 0.62), hg(c, -0.18), 0.45) * 4.0 * PI;
	vec3 amb = mix(clear_sky(vec3(d.x, 0.65, d.z)), clear_sky(vec3(d.x, 0.12, d.z)), 0.35);
	vec3 sun = sun_color * sun_energy;
	vec3 col = vec3(0.0);
	float tr = 1.0;
	float t = t0 + dt * jitter;
	for (int i = 0; i < steps; i++) {
		vec3 p = d * t;
		float alt = length(p + vec3(0.0, EARTH, 0.0)) - EARTH;
		float h = clamp((alt - BASE) / (TOP - BASE), 0.0, 1.0);
		float s = density(p, h, true);
		if (s > 0.002) {
			float od = 0.0;
			for (int k = 1; k <= 4; k++) {
				float l = 70.0 * float(k * k) * 0.55;
				vec3 q = p + sun_dir * l;
				float hh = clamp((length(q + vec3(0.0, EARTH, 0.0)) - EARTH - BASE) / (TOP - BASE), 0.0, 1.0);
				od += density(q, hh, false) * 90.0;
			}
			// Beer plus a wide lobe standing in for multiple scattering, darkened on fresh edges
			float beer = max(exp(-od * cloud_density), 0.32 * exp(-od * cloud_density * 0.22));
			float powder = 1.0 - exp(-s * 6.0);
			vec3 lit = sun * beer * phase * mix(0.45, 1.0, powder) * 0.42 + amb * mix(0.85, 1.2, h) + city_glow * (1.0 - h) * 0.6;
			float a = 1.0 - exp(-s * cloud_density * dt);
			col += tr * a * lit;
			tr *= 1.0 - a;
			if (tr < 0.02) {
				break;
			}
		}
		t += dt;
	}
	float fade = smoothstep(0.015, 0.12, d.y);
	return vec4(col * fade, (1.0 - tr) * fade);
}

float hash(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

vec3 photo(vec3 d) {
	float a = atan(d.x, -d.z) - atan(sun_dir.x, -sun_dir.z);
	return textureLod(hdri, vec2(a / (2.0 * PI) + 0.5, 0.5 - asin(clamp(d.y, -1.0, 1.0)) / PI), 0.0).rgb * sky_energy;
}

void sky() {
	vec3 d = EYEDIR;
	if (hdri_mode == 2 || (hdri_mode == 1 && AT_CUBEMAP_PASS)) {
		COLOR = AT_HALF_RES_PASS ? vec3(0.0) : photo(d) + city_glow * exp(-max(d.y, 0.0) * 7.0);
	} else if (AT_HALF_RES_PASS) {
		vec4 c = clouds(d, cloud_steps, fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715)))));
		COLOR = c.rgb;
		ALPHA = c.a;
	} else {
		vec3 col = clear_sky(vec3(d.x, max(d.y, 0.0), d.z));
		col += city_glow * exp(-max(d.y, 0.0) * 7.0);
		if (!AT_CUBEMAP_PASS) {
			float c = dot(d, sun_dir);
			float disc = mix(smoothstep(0.99992, 0.99997, c) * 22.0, smoothstep(0.99985, 0.9999, c) * 0.8, night);
			col += sun_color * (disc + pow(max(c, 0.0), 900.0) * 0.8) * sun_energy * step(0.0, d.y);
			if (night > 0.3) {
				vec3 g = floor(d * 260.0);
				float s = hash(g);
				vec3 f = fract(d * 260.0) - 0.5;
				col += smoothstep(0.9965, 1.0, s) * smoothstep(0.30, 0.0, length(f)) * smoothstep(0.02, 0.3, d.y) * night * 0.25;
			}
		}
		vec4 cl = AT_CUBEMAP_PASS ? clouds(d, 14, 0.5) : HALF_RES_COLOR;
		col = col * (1.0 - cl.a) + cl.rgb;
		// below the horizon: haze, falling off to ground bounce for reflections that look down
		vec3 haze = clear_sky(vec3(d.x, 0.004, d.z)) + city_glow;
		col = mix(mix(ground_color * (sky_energy * 1.2 + sun_energy * 0.1), haze, smoothstep(-0.35, 0.0, d.y)), col, smoothstep(-0.012, 0.004, d.y));
		COLOR = col;
	}
}
