#[compute]
#version 460
#extension GL_EXT_ray_query : require
// Half resolution, one bounce: cosine-weighted rays against the city's acceleration structure.
// rgb = light arriving from what the rays hit, a = openness (ambient occlusion).
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 0, binding = 0) uniform accelerationStructureEXT scene;
layout(set = 0, binding = 1) uniform sampler2D depth_tex;
layout(set = 0, binding = 2) uniform sampler2D normal_tex;
layout(set = 0, binding = 3, rgba16f) uniform restrict writeonly image2D dst;
layout(push_constant, std430) uniform P {
	mat4 cam; // view to world; the unused w row carries near-plane terms
	vec4 proj; // P00, P11, P22, P32
	vec4 sun; // xyz to the sun, w energy
	vec4 look; // rgb sun colour, w night
} p;

const float PI = 3.14159265;
const int RAYS = 4;

float ign(vec2 c) {
	return fract(52.9829189 * fract(dot(c, vec2(0.06711056, 0.00583715))));
}

float hash(vec3 q) {
	q = fract(q * 0.1031);
	q += dot(q, q.zyx + 31.32);
	return fract((q.x + q.y) * q.z);
}

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = imageSize(dst);
	if (any(greaterThanEqual(px, size))) {
		return;
	}
	vec2 uv = (vec2(px) + 0.5) / vec2(size);
	float d = textureLod(depth_tex, uv, 0.0).r;
	if (d <= 0.0) {
		imageStore(dst, px, vec4(0.0, 0.0, 0.0, 1.0));
		return;
	}
	// reversed Z in 0..1 back to GL clip space
	float z = -p.proj.w / (p.proj.z + (1.0 - 2.0 * d));
	vec3 view = vec3((uv.x * 2.0 - 1.0) / p.proj.x, (1.0 - uv.y * 2.0) / p.proj.y, -1.0) * -z;
	mat3 basis = mat3(p.cam[0].xyz, p.cam[1].xyz, p.cam[2].xyz);
	vec3 pos = basis * view + p.cam[3].xyz;
	if (-z > 260.0) {
		imageStore(dst, px, vec4(0.0, 0.0, 0.0, 1.0));
		return;
	}
	vec3 n = normalize(basis * (textureLod(normal_tex, uv, 0.0).xyz * 2.0 - 1.0));
	vec3 t = normalize(abs(n.y) < 0.9 ? cross(n, vec3(0, 1, 0)) : cross(n, vec3(1, 0, 0)));
	vec3 b = cross(n, t);
	pos += n * (0.03 - z * 0.0012);
	float r1 = ign(vec2(px)), r2 = ign(vec2(px.yx) + 47.0);
	vec3 light = vec3(0.0);
	float open = 0.0;
	for (int i = 0; i < RAYS; i++) {
		float u = (float(i) + r1) / float(RAYS), a = 2.0 * PI * fract(r2 + float(i) * 0.618034);
		vec3 dir = t * cos(a) * sqrt(u) + b * sin(a) * sqrt(u) + n * sqrt(1.0 - u);
		rayQueryEXT q;
		rayQueryInitializeEXT(q, scene, gl_RayFlagsOpaqueEXT, 0xFF, pos, 0.02, dir, 60.0);
		while (rayQueryProceedEXT(q)) {}
		if (rayQueryGetIntersectionTypeEXT(q, true) == gl_RayQueryCommittedIntersectionNoneEXT) {
			open += 1.0;
			continue;
		}
		float len = rayQueryGetIntersectionTEXT(q, true);
		open += smoothstep(0.0, 9.0, len);
		vec3 h = pos + dir * len;
		// second ray: is the point we hit in sunlight?
		if (p.sun.w > 0.02) {
			rayQueryEXT s;
			rayQueryInitializeEXT(s, scene, gl_RayFlagsOpaqueEXT | gl_RayFlagsTerminateOnFirstHitEXT, 0xFF, h - dir * 0.05, 0.05, p.sun.xyz, 400.0);
			while (rayQueryProceedEXT(s)) {}
			if (rayQueryGetIntersectionTypeEXT(s, true) == gl_RayQueryCommittedIntersectionNoneEXT) {
				light += p.look.rgb * p.sun.w * 0.30 * vec3(1.0, 0.92, 0.82);
			}
		}
		// lit shops and windows, same storey heights as facade.gdshader
		float shop = step(h.y, 4.4) * step(0.6, h.y);
		float lit = shop > 0.5 ? 0.9 : step(0.55, hash(floor(h / 3.3))) * 0.5;
		light += mix(vec3(1.0, 0.70, 0.42), vec3(0.75, 0.85, 1.0), hash(floor(h / 6.0) + 9.0)) * lit * p.look.w * 0.55;
	}
	imageStore(dst, px, vec4(light, open) / float(RAYS));
}
