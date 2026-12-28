#[compute]
#version 450
// Depth- and normal-aware upsample of the ray-traced buffer, then composite into the frame.
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0) uniform sampler2D gi_tex;
layout(set = 0, binding = 1) uniform sampler2D depth_tex;
layout(set = 0, binding = 2) uniform sampler2D normal_tex;
layout(set = 0, binding = 3, rgba16f) uniform restrict image2D color;
layout(push_constant, std430) uniform P {
	vec4 proj;
	ivec2 size;
	float strength;
	float night;
} p;

float lin(float d) {
	return p.proj.w / (p.proj.z + (1.0 - 2.0 * d));
}

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(px, p.size))) {
		return;
	}
	vec2 uv = (vec2(px) + 0.5) / vec2(p.size);
	float d = textureLod(depth_tex, uv, 0.0).r;
	if (d <= 0.0) {
		return;
	}
	float z = lin(d);
	vec4 nr = textureLod(normal_tex, uv, 0.0);
	vec3 n = normalize(nr.xyz * 2.0 - 1.0);
	vec2 texel = 1.0 / vec2(textureSize(gi_tex, 0));
	vec4 sum = vec4(0.0);
	float w = 0.0;
	for (int y = -3; y <= 3; y++) {
		for (int x = -3; x <= 3; x++) {
			vec2 q = uv + vec2(x, y) * texel * 1.5;
			float zq = lin(textureLod(depth_tex, q, 0.0).r);
			vec3 nq = normalize(textureLod(normal_tex, q, 0.0).xyz * 2.0 - 1.0);
			float k = exp(-float(x * x + y * y) * 0.12) * exp(-abs(z - zq) / max(abs(z) * 0.03, 0.05)) * pow(max(dot(n, nq), 0.0), 12.0);
			sum += textureLod(gi_tex, q, 0.0) * k;
			w += k;
		}
	}
	sum = w > 1e-4 ? sum / w : vec4(0.0, 0.0, 0.0, 1.0);
	vec4 c = imageLoad(color, px);
	// emissive and sunlit pixels are bright: occlusion should only bite into ambient light
	float lum = dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
	float ao = mix(1.0, mix(0.35, 1.0, sum.a), p.strength * (1.0 - smoothstep(0.25, 1.2, lum)));
	// no albedo buffer in Forward+, so tint the bounce by the pixel's own hue
	vec3 tint = mix(vec3(1.0), c.rgb / max(max(c.r, max(c.g, c.b)), 1e-4), 0.6) * 0.16;
	c.rgb = c.rgb * ao + sum.rgb * tint * p.strength;
	imageStore(color, px, c);
}
