shader_type canvas_item;

void fragment() {
	vec2 point = UV - vec2(0.5);
	COLOR = texture(TEXTURE, UV);
	COLOR.a *= 1.0 - smoothstep(0.46, 0.5, length(point));
}
