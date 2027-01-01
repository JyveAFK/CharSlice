shader_type spatial;
// Rotting skin: pallid and blotched, dark veins, wet open sores, black dead limbs.
#include "skin_common.gdshaderinc"

uniform float tint_amount : hint_range(0.0, 1.0) = 0.35; // how much of the skin colour is left
uniform vec3 pallor : source_color = vec3(0.43, 0.48, 0.40);
uniform vec3 bruise : source_color = vec3(0.27, 0.17, 0.27);
uniform vec3 dead : source_color = vec3(0.07, 0.055, 0.06);
uniform vec3 flesh : source_color = vec3(0.42, 0.035, 0.03);
uniform vec3 pus : source_color = vec3(0.66, 0.60, 0.22);
uniform float rot : hint_range(0.0, 1.0) = 0.5; // how much of the skin has gone
uniform float wetness : hint_range(0.0, 1.0) = 0.7;

void vertex() {
	place = CUSTOM0.xyz + variation * vec3(0.31, 0.57, 0.83);
	paint = CUSTOM0.w;
}

// How open a sore is at p: below 0 whole skin, 0 the edge, 1 deep.
float sore_at(vec3 p) {
	float big = texture(noise, p * 2.3 + 0.37).r;
	float ragged = texture(noise, p * 11.0).g - 0.5;
	return (big + ragged * 0.16 - mix(0.86, 0.60, rot)) * 9.0;
}

float height_at(vec3 p) {
	float s = sore_at(p);
	float h = -0.0045 * smoothstep(0.0, 0.7, s) + 0.0022 * smoothstep(-0.9, -0.1, s) * (1.0 - smoothstep(-0.1, 0.3, s));
	h += 0.0012 * vein(texture(noise, p * 3.1).g, 0.03);
	h += 0.0022 * texture(noise, p * 9.0).r; // lumps
	h += 0.0011 * texture(noise, p * 26.0).a;
	return h;
}

void fragment() {
	vec3 dx = dFdx(place);
	vec3 dy = dFdy(place);
	float h = height_at(place);
	NORMAL = bumped(normalize(NORMAL), dFdx(VERTEX), dFdy(VERTEX), h, height_at(place + dx), height_at(place + dy));

	float clouds = texture(noise, place * 1.7 + 0.11).g;
	float mottle = texture(noise, place * 7.0).r;
	float grain = texture(noise, place * 22.0).a;
	float s = sore_at(place);
	float gone = smoothstep(0.75, 0.3, paint + (mottle - 0.5) * 0.5); // painted dark: dead limbs

	vec3 c = mix(pallor, tint * vec3(0.8, 0.85, 0.72), tint_amount);
	c *= 0.72 + 0.56 * mottle;
	c = mix(c, bruise, 0.85 * smoothstep(0.52, 0.72, clouds + (mottle - 0.5) * 0.3));
	c = mix(c, vec3(0.42, 0.39, 0.18), 0.45 * smoothstep(0.50, 0.32, clouds));
	c = mix(c, dead, gone * 0.9);
	float lines = vein(texture(noise, place * 3.1).g, 0.022) * smoothstep(0.38, 0.55, texture(noise, place * 2.0 + 0.7).r);
	lines = max(lines, 0.6 * vein(texture(noise, place * 6.3 + 0.2).r, 0.02) * smoothstep(0.45, 0.6, clouds));
	c = mix(c, vec3(0.10, 0.07, 0.13), 0.75 * lines * (1.0 - 0.6 * gone));
	c *= 0.8 + 0.4 * grain;

	// Sores: an angry ring, a crust of pus, then wet flesh that darkens inwards.
	c = mix(c, vec3(0.30, 0.06, 0.08), 0.75 * smoothstep(-1.3, -0.2, s));
	float crust = smoothstep(-0.35, -0.05, s) * (1.0 - smoothstep(0.05, 0.35, s));
	c = mix(c, pus, 0.7 * crust * smoothstep(0.4, 0.6, mottle));
	float open = smoothstep(0.0, 0.35, s);
	c = mix(c, mix(flesh, vec3(0.07, 0.0, 0.01), smoothstep(0.5, 2.2, s + grain)), open);

	ALBEDO = c;
	float wet = max(open, max(crust, 0.45 * smoothstep(0.55, 0.7, mottle))) * wetness;
	ROUGHNESS = mix(0.72 - 0.15 * grain, 0.16, wet);
	SPECULAR = mix(0.4, 0.75, wet);
}
