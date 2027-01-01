shader_type spatial;
// Shows the second UV map as a chequerboard: colour tells where on the map a piece
// sits, and square squares mean it isn't stretched. Grey means there is no map.

void fragment() {
	vec2 cell = floor(UV2 * 64.0);
	float dark = mod(cell.x + cell.y, 2.0);
	vec3 c = vec3(UV2.x, UV2.y, 1.0 - UV2.x) * 0.75 + 0.15;
	ALBEDO = UV2 == vec2(0.0) ? vec3(0.35) : c * mix(0.45, 1.0, dark);
	ROUGHNESS = 0.9;
}
