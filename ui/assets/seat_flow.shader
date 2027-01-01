shader_type canvas_item;
render_mode unshaded;

uniform vec2 size = vec2(180.0, 280.0);
uniform vec4 tint : hint_color = vec4(0.46, 0.82, 0.30, 1.0);

void fragment() {
	vec2 point = abs((UV - vec2(0.5)) * size) - size * 0.5 + vec2(12.0);
	float edge = length(max(point, vec2(0.0))) + min(max(point.x, point.y), 0.0) - 12.0;
	float ring = smoothstep(-7.0, -3.0, edge) * (1.0 - smoothstep(-2.0, 0.0, edge));
	float sweep = pow(max(0.0, cos((UV.x + UV.y - TIME * 0.22) * 6.283185)), 8.0);
	COLOR = vec4(mix(tint.rgb, vec3(1.0), 0.5 * sweep), ring * (0.15 + 0.75 * sweep));
}
