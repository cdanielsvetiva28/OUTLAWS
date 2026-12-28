shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
// Automotive paint in four layers, bottom to top:
//   1  base coat    colour, pearl shift and metallic flakes
//   2  clear coat   a second specular lobe with its own roughness (CLEARCOAT)
//   3  road film    dirt that builds up low down and behind the wheels; rain beads and runs on top
//   4  damage       up to eight impacts: dents the mesh, then scuffs coat -> base -> primer -> bare metal
// Everything is mapped from the car's own space, so no body needs UVs. One texture, two samples.

group_uniforms base_coat;
uniform vec4 base_color : source_color = vec4(0.6, 0.02, 0.03, 1.0);
uniform float metalness : hint_range(0.0, 1.0) = 0.55;
uniform float base_roughness : hint_range(0.05, 1.0) = 0.38;
uniform float flake_amount : hint_range(0.0, 1.0) = 0.35;
uniform float flake_scale = 420.0;
uniform float pearl : hint_range(0.0, 1.0) = 0.25;

group_uniforms clear_coat;
uniform float clearcoat : hint_range(0.0, 1.0) = 1.0;
uniform float clearcoat_gloss : hint_range(0.0, 1.0) = 0.95;

group_uniforms road_film;
uniform sampler2D grunge : filter_linear_mipmap, repeat_enable, hint_default_black;
uniform float dirt : hint_range(0.0, 1.0) = 0.0;
uniform vec3 dirt_color : source_color = vec3(0.23, 0.19, 0.15);
uniform float rain : hint_range(0.0, 1.0) = 0.0;
/** Metres per second: drops are pushed back along the body. */
uniform float airflow = 0.0;
/** z of the front and rear axle. */
uniform vec2 axles = vec2(-1.4, 1.4);

group_uniforms damage;
/** xyz impact point in car space, w severity 0..1. */
uniform vec4 hits[8];

varying vec3 lp;
varying vec3 ln;

vec3 hash3(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.xxy + p.yxx) * p.zyx);
}

void vertex() {
	lp = VERTEX;
	ln = NORMAL;
	// crumple: push the panel in around each impact, uneven enough to read as bent metal
	for (int i = 0; i < 8; i++) {
		if (hits[i].w > 0.0) {
			vec3 d = VERTEX - hits[i].xyz;
			float k = exp(-dot(d, d) / 0.11) * hits[i].w;
			float crease = sin(VERTEX.x * 19.0 + hits[i].z * 7.0) * sin(VERTEX.y * 23.0) * sin(VERTEX.z * 17.0);
			VERTEX -= NORMAL * k * (0.075 + 0.035 * crease);
			NORMAL = normalize(NORMAL + d * k * 1.6 + vec3(crease, -crease, crease) * k * 0.30);
		}
	}
}

// Slope of small lens-shaped drops on a grid; `slide` moves the cells along y.
vec3 beads(vec2 p, float slide, float amount) {
	p.y += slide;
	vec2 c = floor(p);
	vec3 h = hash3(vec3(c, 3.7));
	vec2 d = fract(p) - 0.5 - (h.xy - 0.5) * 0.5;
	d.y *= mix(1.0, 0.55, step(0.001, abs(slide)));
	float r = mix(0.12, 0.34, h.z);
	float on = step(h.x * h.y, amount * 0.55);
	float l = length(d) / r;
	return vec3(d / r, 1.0) * (1.0 - smoothstep(0.80, 1.0, l)) * on;
}

void fragment() {
	// ---- 1 base coat
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	vec3 fp = lp * flake_scale;
	// flakes are sub-pixel at a distance: fade them out before they shimmer
	float fade = 1.0 - smoothstep(0.35, 1.1, length(fwidth(fp)));
	vec3 h = hash3(floor(fp));
	vec3 n = NORMAL;
	if (fade > 0.0) {
		n = normalize(NORMAL + (h - 0.5) * flake_amount * 0.55 * fade);
	}
	vec3 shift = mix(base_color.rgb, base_color.brg, 0.35);
	vec3 albedo = mix(base_color.rgb, shift, pearl * pow(1.0 - facing, 2.5));
	float metal = metalness;
	float rough = clamp(base_roughness + (h.x - 0.5) * 0.2 * flake_amount * fade, 0.05, 1.0);

	// ---- 2 clear coat
	float coat = clearcoat;
	float coat_rough = mix(0.45, 0.01, clearcoat_gloss);

	// ---- shared noise, projected from the side or the top, whichever faces the surface
	vec3 an = abs(ln);
	vec2 uv = an.y > max(an.x, an.z) ? lp.xz : an.x > an.z ? lp.zy : lp.xy;
	vec3 g = texture(grunge, uv * 0.9).rgb;
	vec3 fine = texture(grunge, uv * 5.3 + 0.31).rgb;

	// ---- 3 road film: dirt
	float low = 1.0 - smoothstep(0.18, 0.95, lp.y + (g.r - 0.5) * 0.35);
	vec2 wake = vec2(lp.z - axles.x - 0.55, lp.z - axles.y - 0.55);
	float spray = exp(-dot(vec2(wake.x), vec2(wake.x)) * 2.2) + exp(-dot(vec2(wake.y), vec2(wake.y)) * 1.4);
	float film = clamp((low * (0.55 + spray) + smoothstep(1.9, 2.4, lp.z) * 0.6 + 0.10) * (0.55 + fine.g * 0.9), 0.0, 1.0);
	film = smoothstep(0.10, 0.85, film * dirt * 1.7);
	// rain washes the flat panels but not the sills
	film *= 1.0 - rain * 0.6 * smoothstep(0.5, 0.9, ln.y);
	albedo = mix(albedo, dirt_color * mix(0.7, 1.15, fine.r), film * 0.92);
	metal *= 1.0 - film;
	rough = mix(rough, 0.85, film);
	coat *= 1.0 - film * 0.95;

	// rain: beads that sit still, larger drops that run with gravity and the airflow
	float px = length(fwidth(uv));
	float close = 1.0 - smoothstep(0.004, 0.014, px);
	if (rain > 0.01 && close > 0.0) {
		vec3 b = beads(uv * 85.0, 0.0, rain);
		vec2 run = an.y > max(an.x, an.z) ? uv.xy : uv.yx;
		float way = an.y > max(an.x, an.z) ? -TIME * (0.4 + airflow * 0.12) : TIME * (0.5 + airflow * 0.03);
		vec3 r = beads(vec2(run.x, run.y) * 34.0 + vec2(0.0, 0.0), way * 3.0, rain * 0.55);
		vec3 q = (b * (1.0 - r.z) + r) * close;
		vec3 t1 = normalize(cross(NORMAL, vec3(0.0, 1.0, 0.13)));
		vec3 t2 = cross(NORMAL, t1);
		n = normalize(n + (t1 * q.x + t2 * q.y) * 0.55 * q.z);
		rough = mix(rough, 0.04, q.z);
		coat = mix(coat, 1.0, q.z);
		coat_rough = mix(coat_rough, 0.02, q.z);
		albedo *= 1.0 - 0.18 * q.z;
	}
	coat_rough += rain * 0.02;

	// ---- 4 damage mask
	float dmg = 0.0;
	for (int i = 0; i < 8; i++) {
		if (hits[i].w > 0.0) {
			vec3 d = lp - hits[i].xyz;
			// scuffs smear along the car, so the falloff is longer in z
			dmg = max(dmg, hits[i].w * exp(-dot(d * vec3(1.0, 1.3, 0.55), d * vec3(1.0, 1.3, 0.55)) / 0.16));
		}
	}
	if (dmg > 0.02) {
		// scratches run along the car; chips are patchy. The impact only decides how deep each of them may go.
		float lines = texture(grunge, vec2(lp.z * 0.35, lp.y * 11.0 + lp.x * 6.0)).g;
		float chips = texture(grunge, uv * 2.3 + 0.17).r * 0.6 + fine.b * 0.4;
		float depth = max(smoothstep(0.50, 0.85, lines), smoothstep(0.45, 0.85, chips) * 0.8);
		float bite = depth * smoothstep(0.05, 0.9, dmg);
		float scuff = smoothstep(0.03, 0.20, bite);
		float primer = smoothstep(0.24, 0.32, bite);
		float bare = smoothstep(0.38, 0.46, bite);
		coat *= 1.0 - scuff * 0.85;
		rough = mix(rough, 0.55, scuff * 0.8);
		albedo = mix(albedo, vec3(0.34, 0.34, 0.33), primer);
		metal = mix(metal, 0.0, primer);
		albedo = mix(albedo, vec3(0.55, 0.56, 0.58) * (0.7 + 0.5 * fine.r), bare);
		metal = mix(metal, 1.0, bare);
		rough = mix(rough, 0.38, bare);
	}

	ALBEDO = albedo;
	METALLIC = metal;
	SPECULAR = 0.5;
	NORMAL = n;
	CLEARCOAT = coat;
	CLEARCOAT_ROUGHNESS = coat_rough;
	// with a full coat the base should still look glossy through SSR and probes, which only see ROUGHNESS
	ROUGHNESS = mix(rough, min(rough, 0.16), coat * clearcoat_gloss);
}
