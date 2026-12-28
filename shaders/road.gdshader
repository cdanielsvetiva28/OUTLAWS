shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// OUTLAWS road surface: asphalt, repairs, lane markings, damp film and standing water.
//
// Mesh contract
//   UV.x  signed metres from the centreline      UV.y  metres along the track
//   UV2.x road half width in metres              UV2.y 1 = no markings (crossings)
//   NORMAL up (TANGENT is rebuilt below)
//
// Asphalt and puddles are mapped from world XZ, so there is no seam where the track loops and
// no stretching in corners. Markings, ruts and repairs use the road UVs. 8 texture samples.
// The material stays opaque on purpose: SSR, probes, VoxelGI and SDFGI all apply to it.

group_uniforms textures;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable, hint_default_white;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D orm_tex : filter_linear_mipmap_anisotropic, repeat_enable, hint_default_white;
uniform sampler2D puddle_noise : filter_linear_mipmap_anisotropic, repeat_enable, hint_default_white;
/** Texture tiles per metre. */
uniform float uv_scale : hint_range(0.05, 2.0, 0.001) = 0.33;

group_uniforms water;
/** Damp film over the whole road: darker and glossier. */
uniform float wetness : hint_range(0.0, 1.0) = 0.0;
/** Coverage of standing water. 0 = none. */
uniform float puddle_amount : hint_range(0.0, 1.0) = 0.0;
/** Rain rings on the puddles. */
uniform float ripple_strength : hint_range(0.0, 1.0) = 0.0;
/** Multiplies the road colour seen through the water. */
uniform vec4 puddle_tint : source_color = vec4(0.70, 0.75, 0.80, 1.0);

group_uniforms markings;
uniform vec4 line_color : source_color = vec4(0.86, 0.86, 0.82, 1.0);
uniform vec4 centre_color : source_color = vec4(0.90, 0.62, 0.10, 1.0);
/** Total lanes. The double centre line is only drawn for even counts. */
uniform int lanes : hint_range(1, 12) = 4;

group_uniforms simulation;
/** Written by WaterSim: r height, b water pushed aside. */
uniform sampler2D water_sim : filter_linear, repeat_disable, hint_default_black;
/** xy = world XZ of the window corner, z = size in metres, 0 = no simulation. */
uniform vec3 water_window = vec3(0.0);

group_uniforms planar;
/** Linear HDR image from PlanarMirror. */
uniform sampler2D planar_tex : filter_linear, repeat_disable, hint_default_black;
uniform float planar_strength : hint_range(0.0, 1.0) = 0.0;

const float DASH_PERIOD = 12.0;
const float DASH_LENGTH = 4.0;
const float PATCH_CELL = 23.0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// Tangent frame of the world-XZ mapping: U = +X, V = +Z, so +Y in the normal map is -Z.
	vec3 n = normalize(NORMAL);
	vec3 world_x = normalize(vec3(1.0, 0.0, 0.0) * mat3(MODEL_MATRIX));
	TANGENT = normalize(world_x - n * dot(world_x, n));
	BINORMAL = cross(n, TANGENT);
}

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec3 hash32(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yxz + 33.33);
	return fract((p3.xxy + p3.yzz) * p3.zyx);
}

// Box-filtered coverage of a line of half width hw at distance d; w = pixel width in metres.
float line_cov(float d, float hw, float w) {
	return clamp((min(d + 0.5 * w, hw) - max(d - 0.5 * w, -hw)) / w, 0.0, 1.0);
}

// Integral of a 0/1 dash pattern, which gives an exact box filter however far away it is.
float dash_integral(float y) {
	return floor(y / DASH_PERIOD) * DASH_LENGTH + min(mod(y, DASH_PERIOD), DASH_LENGTH);
}

// Expanding rings, one drop per cell and cycle. Returns the surface slope.
vec2 ripple_layer(vec2 p, float time) {
	vec2 cell = floor(p);
	float phase = time + hash12(cell);
	vec3 rnd = hash32(cell + floor(phase) * vec2(17.0, 31.0));
	float t = fract(phase);
	// the ring dies out at radius 0.3, inside the cell, so neighbours need no lookup
	vec2 d = fract(p) - 0.5 - (rnd.xy - 0.5) * 0.36;
	float r = length(d);
	float x = (r - t * 0.30) / 0.040;
	float wave = -x * exp(-x * x) * 2.3;
	return d / max(r, 1e-3) * wave * (1.0 - t) * (1.0 - t) * step(0.25, rnd.z) * smoothstep(0.0, 0.08, t);
}

void fragment() {
	// ---- coordinates; all derivatives are taken here, on continuous values
	vec2 wp = world_pos.xz;
	float half_w = max(UV2.x, 0.5);
	float x = UV.x;
	float y = UV.y;
	float px_x = max(fwidth(x), 1e-4);
	float px_y = max(fwidth(y), 1e-4);
	float px = max(fwidth(wp.x), fwidth(wp.y));

	// ---- noise
	const mat2 ROT = mat2(vec2(0.788, 0.616), vec2(-0.616, 0.788)); // 38 degrees
	vec3 n_macro = texture(puddle_noise, wp / 34.0).rgb;
	vec3 n_mid = texture(puddle_noise, ROT * wp / 9.7 + 0.37).rgb;

	// ---- asphalt, two copies at different scale and angle, swapped along ragged borders
	vec2 uv_a = wp * uv_scale;
	vec2 uv_b = ROT * wp * uv_scale * 0.83 + 0.21;
	float mix_ab = smoothstep(0.42, 0.58, n_macro.g * 0.7 + n_mid.g * 0.3);
	vec3 albedo = mix(texture(albedo_tex, uv_a).rgb, texture(albedo_tex, uv_b).rgb, mix_ab);
	vec3 orm = mix(texture(orm_tex, uv_a).rgb, texture(orm_tex, uv_b).rgb, mix_ab);
	vec2 na = texture(normal_tex, uv_a).xy * 2.0 - 1.0;
	vec2 nb = texture(normal_tex, uv_b).xy * 2.0 - 1.0;
	// undo the rotation of copy B (the map's Y axis points along -V)
	nb = vec2(nb.x, -nb.y) * ROT;
	nb.y = -nb.y;
	vec2 slope = mix(na, nb, mix_ab);
	float ao = orm.r;
	float rough = orm.g;

	// large-scale tone
	albedo *= mix(0.82, 1.18, n_macro.r * 0.7 + n_mid.r * 0.3);

	// ---- wheel ruts and oil strip
	float lane_count = float(max(lanes, 1));
	float lane_w = 2.0 * half_w / lane_count;
	float in_lane = (fract((x + half_w) / lane_w) - 0.5) * lane_w;
	float rut_d = (abs(in_lane) - min(0.80, lane_w * 0.25)) / 0.30;
	float rut = exp(-rut_d * rut_d);
	float oil = exp(-in_lane * in_lane / 0.10) * smoothstep(0.35, 0.8, n_mid.r);
	albedo *= 1.0 - 0.13 * rut - 0.20 * oil;
	rough -= 0.07 * rut + 0.10 * oil;

	// ---- rectangular repairs: some lanes, some stretches, darker mix with a tar seam
	vec2 pc = vec2(floor((x + half_w) / lane_w), floor(y / PATCH_CELL));
	vec3 pr = hash32(pc + 7.0);
	float p_len = mix(1.2, 7.0, pr.x * pr.x);
	float p_mid = mix(p_len + 0.3, PATCH_CELL - p_len - 0.3, pr.y);
	vec2 pd = vec2(abs(in_lane) - lane_w * mix(0.28, 0.46, pr.x), abs(mod(y, PATCH_CELL) - p_mid) - p_len);
	float psd = max(pd.x, pd.y) + (n_mid.g - 0.5) * 0.05;
	float has_patch = step(0.62, pr.z);
	float p_px = max(px_x, px_y);
	float repair = clamp(0.5 - psd / p_px, 0.0, 1.0) * has_patch;
	float seam = line_cov(psd, 0.028, p_px) * has_patch * smoothstep(0.15, 0.4, n_mid.b);
	albedo = mix(albedo, albedo * 0.70 + 0.004, repair);
	albedo = mix(albedo, vec3(0.018), seam * 0.85);
	rough = mix(rough, 0.45, seam);

	// ---- markings
	float centre = 0.0;
	if (lanes % 2 == 0) {
		centre = line_cov(abs(x) - 0.15, 0.06, px_x);
	}
	float edge = line_cov(abs(x) - (half_w - 0.35), 0.075, px_x);
	float from_edge = (x + half_w) / lane_w;
	float boundary = round(from_edge);
	float divider = line_cov((from_edge - boundary) * lane_w, 0.06, px_x);
	divider *= step(0.5, boundary) * step(boundary, lane_count - 0.5); // not on the road edges
	divider *= step(0.25, abs(boundary - lane_count * 0.5));           // not on the centre line
	divider *= clamp((dash_integral(y + 0.5 * px_y) - dash_integral(y - 0.5 * px_y)) / px_y, 0.0, 1.0);

	// paint goes first in patches, on proud stones and where tyres cross it
	float worn = n_mid.r * 0.45 + n_mid.b * 0.30 + n_macro.b * 0.25;
	float wear = 1.0 - 0.80 * smoothstep(0.52, 0.76, worn + 0.10 * rut);
	wear *= mix(0.55, 1.0, smoothstep(0.45, 0.85, ao));
	wear *= 1.0 - repair * 0.75;
	float paint = clamp(edge + divider + centre, 0.0, 1.0) * wear * (1.0 - UV2.y);
	vec3 paint_col = mix(line_color.rgb, centre_color.rgb, step(abs(x), 0.6) * step(0.001, centre));
	paint_col *= mix(0.62, 0.92, n_mid.g);
	albedo = mix(albedo, paint_col, paint * 0.93);
	rough = mix(rough, 0.58, paint);
	slope *= 1.0 - 0.45 * paint;

	// ---- damp film: pores fill first, so it darkens unevenly
	float damp = wetness * mix(0.72, 1.0, n_mid.r);

	// ---- standing water: where the height field drops below the water level
	float kerb = smoothstep(0.62, 0.98, abs(x) / half_w);
	float height = n_macro.r * 0.62 + n_mid.r * 0.38;
	height += (n_mid.g - 0.5) * 0.07 + (n_mid.b - 0.5) * 0.02 + (ao - 0.8) * 0.05;
	height -= 0.20 * kerb + 0.09 * rut - 0.06;
	// simulated water around the player: tyres push puddles aside and leave waves
	vec2 wave = vec2(0.0);
	float pushed = 0.0;
	if (water_window.z > 0.0) {
		vec2 wuv = (wp - water_window.xy) / water_window.z;
		vec2 inside = step(vec2(0.0), wuv) * step(wuv, vec2(1.0));
		if (inside.x * inside.y > 0.0) {
			const float T = 1.0 / 256.0;
			pushed = textureLod(water_sim, wuv, 0.0).b;
			wave = vec2(textureLod(water_sim, wuv + vec2(T, 0.0), 0.0).r - textureLod(water_sim, wuv - vec2(T, 0.0), 0.0).r,
					textureLod(water_sim, wuv + vec2(0.0, T), 0.0).r - textureLod(water_sim, wuv - vec2(0.0, T), 0.0).r);
		}
	}
	float level = mix(0.02, 0.80, puddle_amount);
	float depth = (level - height - pushed * 0.16) * smoothstep(0.0, 0.08, puddle_amount);
	float soft = mix(0.012, 0.085, smoothstep(0.35, 0.85, n_macro.g)) + min(px * 0.05, 0.25);
	float puddle = smoothstep(0.0, soft, depth);
	// soaked rim around each puddle, also on an otherwise dry road
	damp = max(damp, smoothstep(-0.075, 0.0, depth) * smoothstep(0.0, 0.08, puddle_amount));

	albedo *= mix(1.0, 0.50, damp * mix(1.0, 0.55, paint));
	rough = mix(rough, mix(0.30, 0.20, rut) + (n_mid.g - 0.5) * 0.10 + (1.0 - ao) * 0.25, damp * 0.92);
	slope *= 1.0 - 0.45 * damp;

	vec3 under_water = albedo * puddle_tint.rgb * mix(1.0, 0.75, smoothstep(0.0, 0.35, depth));
	albedo = mix(albedo, under_water, puddle);
	rough = mix(rough, 0.03, puddle);
	ao = mix(ao, 1.0, puddle);
	slope *= 1.0 - puddle;
	slope += clamp(vec2(wave.x, -wave.y) * 1.6, vec2(-0.5), vec2(0.5)) * puddle;

	// ---- rain rings, dropped once they are smaller than a few pixels
	float ring = ripple_strength * max(puddle, damp * 0.12) * (1.0 - smoothstep(0.03, 0.12, px));
	if (ring > 0.002) {
		vec2 r = ripple_layer(wp * 2.1, TIME * 1.25);
		r += ripple_layer(ROT * wp * 3.3 + 5.3, TIME * 1.7 + 0.4) * ROT;
		slope += vec2(r.x, -r.y) * 0.34 * ring;
	}

	if (planar_strength > 0.0) {
		float f = 0.045 + 0.955 * pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 5.0);
		vec2 muv = vec2(1.0 - SCREEN_UV.x, SCREEN_UV.y) + vec2(-slope.x, slope.y) * 0.06;
		float gloss = puddle * planar_strength;
		// the film between puddles reflects too, smeared vertically like wet asphalt does
		vec3 sharp = textureLod(planar_tex, muv, 0.0).rgb;
		vec3 smear = vec3(0.0);
		for (int i = -3; i <= 3; i++) {
			smear += textureLod(planar_tex, muv + vec2(slope.x * 0.10, float(i) * 0.022), 0.0).rgb;
		}
		EMISSION = min(sharp, vec3(12.0)) * f * gloss + min(smear / 7.0, vec3(6.0)) * f * damp * 0.45 * (1.0 - puddle) * planar_strength;
	}

	ALBEDO = albedo;
	ROUGHNESS = clamp(rough, 0.03, 1.0);
	METALLIC = 0.0;
	SPECULAR = mix(0.5, 0.65 * (1.0 - planar_strength), puddle); // still dielectric (F0 4% to 7%), a little over real water
	AO = ao;
	AO_LIGHT_AFFECT = 0.25;
	NORMAL_MAP = vec3(slope * 0.5 + 0.5, 1.0);
	NORMAL_MAP_DEPTH = 1.0;
}
