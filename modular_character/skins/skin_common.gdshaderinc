// Shared by the skin materials. Patterns are solid: they are looked up by where a point sits
// on the resting character (CUSTOM0, see MCCSkin.add_mapping), so they need no UV map, run
// across cuts without a seam and stay put when the character moves.

// r: soft clouds, g: other soft clouds, b: distance to the nearest of 12 x 12 x 12 dots,
// a: fine grain
uniform sampler3D noise : filter_linear_mipmap, repeat_enable;
uniform vec3 tint : source_color = vec3(0.78, 0.6, 0.42);
uniform float rounding : hint_range(0.0, 1.0) = 0.8; // how far to smooth the low-poly shading; read by ModularCharacter

uniform float variation = 0.0; // moves the whole pattern about

varying vec3 place;
varying float paint; // how bright the skin was painted here, beside its main colour

// Turns a normal by a height in metres, given here and one pixel right and up.
vec3 bumped(vec3 n, vec3 dx, vec3 dy, float h, float hx, float hy) {
	vec3 a = cross(dy, n);
	vec3 b = cross(n, dx);
	float det = dot(dx, a);
	return normalize(abs(det) * n - sign(det) * ((hx - h) * a + (hy - h) * b));
}

// A dark line where clouds cross their middle value, which branches like a vein.
float vein(float cloud, float width) {
	return 1.0 - smoothstep(0.0, width, abs(cloud - 0.5));
}
