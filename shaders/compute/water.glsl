#[compute]
#version 450
// Height-field water around the player: 2D wave equation plus displaced water that flows back.
// r = height, g = previous height, b = water pushed aside by tyres (0..1)
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0, rgba16f) uniform restrict readonly image2D src;
layout(set = 0, binding = 1, rgba16f) uniform restrict writeonly image2D dst;
layout(push_constant, std430) uniform P {
	ivec2 shift; // how many texels the window moved
	float damping;
	float count;
	vec4 wheel[6]; // xy texel, z strength, w radius
} p;

vec3 at(ivec2 c) {
	ivec2 s = imageSize(src);
	if (any(lessThan(c, ivec2(0))) || any(greaterThanEqual(c, s))) {
		return vec3(0.0);
	}
	return imageLoad(src, c).rgb;
}

void main() {
	ivec2 o = ivec2(gl_GlobalInvocationID.xy);
	ivec2 c = o + p.shift;
	vec3 m = at(c);
	vec3 l = at(c + ivec2(-1, 0)), r = at(c + ivec2(1, 0)), u = at(c + ivec2(0, -1)), d = at(c + ivec2(0, 1));
	float around = (l.r + r.r + u.r + d.r) * 0.5;
	float h = (around - m.g) * p.damping;
	float gone = mix(m.b, (l.b + r.b + u.b + d.b) * 0.25, 0.12) * 0.988;
	for (int i = 0; i < int(p.count); i++) {
		vec4 w = p.wheel[i];
		float q = length(vec2(o) - w.xy) / max(w.w, 0.5);
		float k = exp(-q * q);
		h += (exp(-(q - 1.6) * (q - 1.6) * 2.0) - k) * w.z; // trough under the tyre, bow wave around it
		gone = max(gone, k * min(abs(w.z) * 4.0, 1.0));
	}
	// open boundary
	vec2 e = min(vec2(o), vec2(imageSize(dst)) - 1.0 - vec2(o));
	h *= smoothstep(0.0, 10.0, min(e.x, e.y));
	imageStore(dst, o, vec4(clamp(h, -1.0, 1.0), m.r, gone, 1.0));
}
