shader_type spatial;
// Living skin: uneven colour, pores, a soft sheen, and light that bleeds red into the shade.
#include "skin_common.gdshaderinc"

uniform float blood : hint_range(0.0, 1.0) = 0.4;      // flushed patches
uniform float freckles : hint_range(0.0, 1.0) = 0.35;
uniform float pores : hint_range(0.0, 2.0) = 0.8;
uniform float glow : hint_range(0.0, 1.0) = 0.35;       // how far light spreads under the skin
uniform float oil : hint_range(0.0, 1.0) = 0.45;

void vertex() {
	place = CUSTOM0.xyz + variation * vec3(0.31, 0.57, 0.83);
	paint = CUSTOM0.w;
}

float height_at(vec3 p) {
	float pit = smoothstep(0.55, 0.05, texture(noise, p * 24.0).b);
	float fold = texture(noise, p * 30.0).a;
	float soft = texture(noise, p * 6.0).r; // muscle and fat under the skin
	return pores * (0.00028 * fold - 0.00035 * pit) + 0.0035 * soft;
}

void fragment() {
	vec3 dx = dFdx(place);
	vec3 dy = dFdy(place);
	NORMAL = bumped(normalize(NORMAL), dFdx(VERTEX), dFdy(VERTEX), height_at(place),
			height_at(place + dx), height_at(place + dy));

	float clouds = texture(noise, place * 2.6 + 0.3).r;
	float mottle = texture(noise, place * 9.0).g;
	float grain = texture(noise, place * 30.0).a;
	vec3 c = tint * mix(1.0, clamp(paint, 0.35, 1.2), 0.8);
	float flush = smoothstep(0.35, 0.75, clouds * 0.65 + mottle * 0.35) * blood;
	c *= mix(vec3(1.03, 1.02, 0.98), vec3(1.05, 0.74, 0.70), flush);
	c *= 0.90 + 0.2 * mottle;
	c *= 0.93 + 0.14 * grain;
	// A faint blue-green vein here and there.
	float line = vein(texture(noise, place * 2.2 + 0.6).g, 0.022) * smoothstep(0.5, 0.65, texture(noise, place * 1.9).r);
	c = mix(c, c * vec3(0.78, 0.92, 1.0), 0.6 * line);
	float dot_size = texture(noise, place * 9.5 + 0.13).b;
	float spot = smoothstep(0.24, 0.12, dot_size) * smoothstep(0.48, 0.62, texture(noise, place * 3.4 + 0.8).g);
	c = mix(c, c * vec3(0.62, 0.45, 0.36), spot * freckles);
	ALBEDO = c;
	float pit = smoothstep(0.5, 0.1, texture(noise, place * 24.0).b);
	ROUGHNESS = mix(0.68, 0.40, oil) + 0.14 * (mottle - 0.5) + 0.12 * pit * pores;
	SPECULAR = 0.42;
}

void light() {
	float facing = dot(NORMAL, LIGHT);
	// Red travels furthest under skin, so the edge of a shadow goes red before it goes dark.
	vec3 spread = glow * vec3(0.45, 0.15, 0.08);
	vec3 soft = clamp((facing + spread) / ((1.0 + spread) * (1.0 + spread)), 0.0, 1.0);
	DIFFUSE_LIGHT += soft * ATTENUATION * LIGHT_COLOR / PI;
	vec3 half_way = normalize(LIGHT + VIEW);
	float nh = max(dot(NORMAL, half_way), 0.0);
	float nl = max(facing, 0.0);
	float a = ROUGHNESS * ROUGHNESS;
	float d = a / max(nh * nh * (a * a - 1.0) + 1.0, 0.0001);
	float fresnel = 0.028 + 0.972 * pow(1.0 - max(dot(LIGHT, half_way), 0.0), 5.0);
	float vis = 0.25 / mix(max(nl * max(dot(NORMAL, VIEW), 0.0), 0.05), 1.0, a);
	SPECULAR_LIGHT += d * d / PI * fresnel * vis * nl * ATTENUATION * LIGHT_COLOR * SPECULAR_AMOUNT;
}
