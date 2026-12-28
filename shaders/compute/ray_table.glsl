#[raygen]
#version 460
#extension GL_EXT_ray_tracing : require
// Never traced. The engine wants every acceleration-structure instance to own a hit-group range, and a range can only
// come from a ray tracing pipeline; ray_trace.glsl itself uses inline ray queries.
layout(location = 0) rayPayloadEXT vec4 p;
void main() {
	p = vec4(0.0);
}

#[miss]
#version 460
#extension GL_EXT_ray_tracing : require
layout(location = 0) rayPayloadInEXT vec4 p;
void main() {
	p = vec4(0.0);
}

#[closest_hit]
#version 460
#extension GL_EXT_ray_tracing : require
layout(location = 0) rayPayloadInEXT vec4 p;
void main() {
	p = vec4(1.0);
}
