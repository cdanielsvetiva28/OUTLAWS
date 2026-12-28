#[compute]
#version 450
// Per-pixel motion blur along the engine's motion vectors (camera and object motion).
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0) uniform sampler2D color_tex;
layout(set = 0, binding = 1) uniform sampler2D velocity_tex;
layout(set = 0, binding = 2) uniform sampler2D depth_tex;
layout(set = 0, binding = 3, rgba16f) uniform restrict writeonly image2D dst;
layout(push_constant, std430) uniform P {
	ivec2 size;
	float shutter;
	float limit; // longest blur, fraction of the screen
} p;

vec2 vel(vec2 uv) {
	vec2 v = textureLod(velocity_tex, uv, 0.0).xy * p.shutter;
	float l = length(v);
	return l > p.limit ? v * (p.limit / l) : v;
}

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(px, p.size))) {
		return;
	}
	vec2 uv = (vec2(px) + 0.5) / vec2(p.size);
	vec4 mid = textureLod(color_tex, uv, 0.0);
	vec2 v = vel(uv);
	if (length(v * vec2(p.size)) < 1.0) {
		imageStore(dst, px, mid);
		return;
	}
	float d0 = textureLod(depth_tex, uv, 0.0).r;
	float j = fract(52.9829189 * fract(dot(vec2(px), vec2(0.06711056, 0.00583715)))) - 0.5;
	vec3 sum = mid.rgb;
	float w = 1.0;
	for (int i = 0; i < 12; i++) {
		float t = (float(i) + 0.5 + j) / 12.0 - 0.5;
		vec2 q = uv + v * t;
		if (any(lessThan(q, vec2(0.0))) || any(greaterThan(q, vec2(1.0)))) {
			continue;
		}
		// something nearer that is not moving (the player's car) must not smear into the background
		float nearer = step(d0 * 1.15, textureLod(depth_tex, q, 0.0).r); // reversed Z: bigger is closer
		float still = 1.0 - clamp(length(vel(q)) / max(length(v), 1e-5), 0.0, 1.0);
		float k = 1.0 - nearer * still;
		sum += min(textureLod(color_tex, q, 0.0).rgb, vec3(24.0)) * k;
		w += k;
	}
	imageStore(dst, px, vec4(sum / w, mid.a));
}
