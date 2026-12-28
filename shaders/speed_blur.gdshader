shader_type canvas_item;
// Radial blur that leaves the centre of the frame sharp.
uniform sampler2D screen : hint_screen_texture, filter_linear, repeat_disable;
uniform float amount = 0.0;

void fragment() {
	vec2 d = SCREEN_UV - vec2(0.5, 0.52);
	float k = smoothstep(0.16, 0.75, length(d * vec2(1.25, 1.0))) * amount * 0.075;
	vec3 c = vec3(0.0);
	float j = fract(52.98 * fract(dot(FRAGCOORD.xy, vec2(0.0671, 0.00584))));
	for (int i = 0; i < 9; i++) {
		c += textureLod(screen, SCREEN_UV - d * k * (float(i) + j) / 9.0, 0.0).rgb;
	}
	COLOR = vec4(c / 9.0, 1.0);
}
