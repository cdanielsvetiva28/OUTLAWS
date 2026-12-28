shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
// Every building in every city is an instance of a few unit meshes; windows are generated in metres.
// INSTANCE_CUSTOM = (width, height, depth, seed), COLOR = wall colour, alpha = style / 4
// styles: 0 glass curtain wall, 1 concrete grid, 2 brick with punched windows

uniform sampler2D wall_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D wall_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D wall_orm : filter_linear_mipmap_anisotropic, repeat_enable;
/** 4x4 path-traced rooms: 7 homes, 5 offices, 4 shops (tools/blender/build_rooms.py). */
uniform sampler2D rooms : source_color, filter_linear_mipmap, repeat_disable;
uniform float night : hint_range(0.0, 1.0) = 0.0;
uniform float wetness : hint_range(0.0, 1.0) = 0.0;
uniform float sign_strength = 0.5;

varying flat vec4 info;
varying flat vec4 tint;
varying vec3 lp;
varying vec3 ln;
varying vec3 view_l;

float h1(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

vec3 hue(float h) {
	return clamp(abs(mod(h * 6.0 + vec3(0.0, 4.0, 2.0), 6.0) - 3.0) - 1.0, 0.0, 1.0);
}

// anti-aliased box: 1 inside [lo, hi]
float band(float x, float lo, float hi, float w) {
	return clamp((x - lo) / w + 0.5, 0.0, 1.0) * clamp((hi - x) / w + 0.5, 0.0, 1.0);
}

// Interior mapping: intersect the room box behind the opening, then look the hit up in the render, which was taken
// square-on from `eye` metres in front of a `win` sized window onto a room `deep` metres deep.
vec3 interior(int tile, vec2 uv, vec3 dir, vec2 size, vec2 win, float deep, float eye, float px) {
	vec3 d = normalize(vec3(dir.xy * win / size, max(dir.z, 0.02)));
	vec2 p = uv * win;
	vec2 wall = max((step(vec2(0.0), d.xy) * win - p) / (d.xy + sign(d.xy + 1e-6) * 1e-5), vec2(0.0));
	float t = min(deep / d.z, min(wall.x, wall.y));
	vec3 h = vec3(p, 0.0) + d * t;
	vec2 q = clamp(0.5 + (h.xy - 0.5 * win) * eye / (eye + h.z) / win, 0.012, 0.988);
	vec2 at = (vec2(float(tile % 4), float(tile / 4)) + vec2(q.x, 1.0 - q.y)) * 0.25;
	return textureLod(rooms, at, clamp(log2(px * 256.0 / size.y), 0.0, 4.5)).rgb;
}

void vertex() {
	info = INSTANCE_CUSTOM;
	tint = COLOR;
	lp = VERTEX * info.xyz;
	ln = NORMAL;
	vec3 cam = (inverse(MODEL_MATRIX) * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz * info.xyz;
	view_l = lp - cam;
}

void fragment() {
	float seed = info.w;
	int style = int(tint.a * 4.0 + 0.5);
	vec3 an = abs(ln);
	bool roof = an.y > 0.55;
	bool xface = an.x > an.z;
	vec2 p = xface ? vec2(lp.z * sign(ln.x), lp.y) : vec2(-lp.x * sign(ln.z), lp.y);
	vec3 vd = normalize(view_l);
	vec3 vt = xface ? vec3(vd.z * sign(ln.x), vd.y, abs(vd.x)) : vec3(-vd.x * sign(ln.z), vd.y, abs(vd.z));

	vec2 tuv = roof ? lp.xz * 0.12 : p * 0.12;
	vec3 wall = texture(wall_albedo, tuv).rgb * 2.6;
	vec3 orm = texture(wall_orm, tuv).rgb;
	vec3 nm = texture(wall_normal, tuv).rgb;
	vec3 albedo = tint.rgb * wall;
	float rough = clamp(orm.g + 0.05, 0.3, 1.0);
	float metal = 0.0;
	float spec = 0.4;
	vec3 emit = vec3(0.0);
	float depth = 0.7;

	if (roof) {
		albedo = wall * vec3(0.20, 0.20, 0.21);
	} else {
		float floor_h = style == 0 ? 3.9 : style == 1 ? 3.5 : 3.3;
		float bay = style == 0 ? 1.55 : style == 1 ? 3.1 + h1(vec2(seed, 2.0)) * 1.2 : 2.4 + h1(vec2(seed, 3.0));
		float ground = 4.6;
		float up = p.y - ground;
		vec2 fw = fwidth(p) + 1e-4;
		if (up > 0.0 && p.y < info.y - 1.1) {
			vec2 cell = vec2(floor(p.x / bay), floor(up / floor_h));
			vec2 f = vec2(fract(p.x / bay) * bay, fract(up / floor_h) * floor_h);
			vec2 lo, hi;
			if (style == 0) {
				lo = vec2(0.05, 0.75);
				hi = vec2(bay - 0.05, floor_h - 0.06);
			} else if (style == 1) {
				lo = vec2(0.32, 0.85);
				hi = vec2(bay - 0.32, floor_h - 0.42);
			} else {
				lo = vec2(0.62, 0.90);
				hi = vec2(bay - 0.62, floor_h - 0.62);
			}
			float win = band(f.x, lo.x, hi.x, fw.x) * band(f.y, lo.y, hi.y, fw.y);
			// at a distance the grid resolves to its average instead of aliasing
			float far = clamp(max(fw.x / bay, fw.y / floor_h) * 2.2 - 0.35, 0.0, 1.0);
			float cover = (hi.x - lo.x) * (hi.y - lo.y) / (bay * floor_h);
			win = mix(win, cover, far);
			float reveal = style == 0 ? 0.0 : band(f.x, lo.x - 0.14, hi.x + 0.14, fw.x) * band(f.y, lo.y - 0.2, hi.y + 0.14, fw.y) - win;
			albedo *= 1.0 - clamp(reveal, 0.0, 1.0) * 0.25;
			if (style == 2) { // brick courses
				float course = band(fract(p.y / 0.075) * 0.075, 0.0, 0.010, fw.y) * (1.0 - clamp(fw.y * 30.0, 0.0, 1.0));
				albedo *= 1.0 - course * 0.35;
			}
			if (style == 0) { // spandrel panel
				albedo = mix(albedo * 0.35, albedo, 0.25);
				rough = mix(0.35, rough, 0.3);
			}
			// office: whole floors light together. housing: flat by flat
			float who = style == 0 ? h1(vec2(cell.y, seed * 7.0)) * 0.55 + h1(vec2(floor(cell.x / 4.0), cell.y) + seed) * 0.45 : h1(cell + seed * 31.0);
			float lit = step(1.0 - mix(0.05, 0.48, night), who);
			float roomh = hi.y - lo.y;
			float inside = 1.0;
			// curtain walls run two panes per office
			vec2 rs = style == 0 ? vec2(bay * 2.0, roomh) : hi - lo;
			vec2 ruv = style == 0 ? vec2((mod(cell.x, 2.0) * bay + f.x) / rs.x, (f.y - lo.y) / roomh) : (f - lo) / rs;
			vec2 rc = style == 0 ? vec2(floor(cell.x * 0.5), cell.y) : cell;
			int tile = style == 0 ? 7 + int(h1(rc + 15.0 + seed) * 4.99) : int(h1(rc + 15.0 + seed) * (style == 1 ? 8.99 : 6.99));
			vec3 room = interior(tile, clamp(ruv, 0.0, 1.0), vt, rs, vec2(2.9, 2.45), tile < 7 ? 4.1 : 5.8, 3.6, max(fw.x, fw.y)) * (tile < 7 ? 2.6 : 0.75);
			float drop = lo.y + roomh * (1.0 - 0.75 * h1(cell + 41.0 + seed));
			float blind = step(drop, f.y) * step(0.62, h1(cell + 61.0 + seed));
			inside *= 0.45 + 0.75 * h1(cell + 71.0 + seed);
			vec3 warm = mix(vec3(1.0, 0.62, 0.30), vec3(0.85, 0.93, 1.0), step(0.6, h1(cell + 5.0 + seed)) * 0.9);
			if (style == 0) {
				warm = mix(warm, vec3(0.80, 0.92, 1.0), 0.6);
			}
			vec3 glass = mix(vec3(0.020, 0.028, 0.034), tint.rgb * 0.10, 0.5);
			albedo = mix(albedo, glass, win);
			rough = mix(rough, style == 0 ? 0.06 : 0.12, win);
			spec = mix(spec, 0.85, win);
			metal = style == 0 ? 0.35 * win : 0.0;
			emit = mix(mix(room * mix(vec3(1.0), warm, 0.35), warm * 0.5, blind) * inside, warm * 0.42, far) * mix(lit, mix(0.05, 0.48, night), far * 0.6) * win * mix(0.10, 1.35, night);
			nm = mix(nm, vec3(0.5, 0.5, 1.0), win);
			// slight per-pane tilt breaks up reflections in curtain walls
			nm.xy += (vec2(h1(cell + 11.0), h1(cell + 23.0)) - 0.5) * 0.012 * win * (1.0 - far);
		} else if (up <= 0.0) { // shops
			float w = 5.5 + floor(h1(vec2(seed, 9.0)) * 3.0);
			float id = floor(p.x / w);
			vec2 f = vec2(fract(p.x / w) * w, p.y);
			float open = step(0.25, h1(vec2(id, seed)));
			float win = band(f.x, 0.4, w - 0.4, fw.x) * band(f.y, 0.55, 3.15, fw.y);
			win *= 1.0 - band(fract(f.x / 1.8) * 1.8, 0.0, 0.09, fw.x) * 0.9;
			float fascia = band(f.x, 0.2, w - 0.2, fw.x) * band(f.y, 3.35, 4.15, fw.y);
			vec3 brand = mix(vec3(1.0), hue(h1(vec2(id, seed + 4.0))), 0.8);
			vec2 ws = vec2(w - 0.8, 2.6);
			vec3 shelf = interior(12 + int(h1(vec2(id, seed + 8.0)) * 3.99), clamp((f - vec2(0.4, 0.55)) / ws, 0.0, 1.0), vt, ws, vec2(6.0, 2.9), 4.8, 7.0, max(fw.x, fw.y)) * 1.3;
			albedo = mix(albedo, vec3(0.03), win);
			albedo = mix(albedo, brand * 0.35, fascia);
			rough = mix(rough, 0.08, win);
			rough = mix(rough, 0.35, fascia);
			spec = mix(spec, 0.8, win);
			float power = mix(0.25, 1.35, night);
			emit = win * open * shelf * 1.1 * mix(vec3(1.0, 0.78, 0.52), vec3(0.9, 0.95, 1.0), h1(vec2(id, 2.0 + seed))) * power;
			// lettering: blocky strokes that read as a shop name at speed
			vec2 g = vec2((f.x - 0.8) / 0.42, (f.y - 3.52) / 0.46);
			float glyph = step(0.0, g.y) * step(g.y, 1.0) * step(0.0, g.x) * step(g.x, (w - 2.0) / 0.42);
			glyph *= step(0.42, h1(floor(vec2(g.x * 3.0, g.y * 4.0)) + id * 17.0 + seed)) * step(fract(g.x), 0.80);
			glyph *= 1.0 - clamp(fw.x * 3.0, 0.0, 0.7);
			emit += fascia * open * mix(brand * 0.35, vec3(1.0), glyph * 0.9) * power * sign_strength * 1.6;
			nm = mix(nm, vec3(0.5, 0.5, 1.0), max(win, fascia));
		} else { // parapet
			albedo *= 0.8;
		}
		float grime = smoothstep(0.0, 9.0, p.y);
		albedo *= mix(0.72, 1.0, grime);
	}
	float wet = wetness * (roof ? 0.9 : 0.45);
	ALBEDO = albedo * mix(1.0, 0.68, wet);
	ROUGHNESS = mix(rough, rough * 0.55, wet);
	METALLIC = metal;
	SPECULAR = spec;
	AO = orm.r;
	NORMAL_MAP = nm;
	NORMAL_MAP_DEPTH = depth;
	EMISSION = emit;
}
