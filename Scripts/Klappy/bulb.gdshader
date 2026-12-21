shader_type canvas_item;
render_mode unshaded;

uniform vec4 tint : source_color;
uniform bool multicolor;

void fragment() {
	vec2 p = (UV - 0.5) * 4.0;
	float r = length(p);
	vec3 light = tint.rgb;
	if (multicolor) {
		// Blend the four pad colors inside the glass.
		vec3 sides = mix(vec3(0.04, 1.0, 0.52), vec3(1.0, 0.09, 0.27), smoothstep(-0.4, 0.4, p.x));
		vec3 ends = mix(vec3(1.0, 0.85, 0.04), vec3(0.08, 0.48, 1.0), smoothstep(-0.4, 0.4, p.y));
		light = mix(sides, ends, smoothstep(-0.42, 0.42, abs(p.y) - abs(p.x)));
	}
	float glass = 1.0 - smoothstep(0.72, 1.0, r);
	float halo = 1.0 - smoothstep(0.45, 1.95, r);
	float shine = 1.0 - smoothstep(0.03, 0.19, length((p + vec2(0.36, 0.47)) * vec2(0.8, 1.35)));
	light = mix(light, vec3(1.0), 0.65 * shine + 0.58 * exp(-9.0 * r * r));
	float opacity = multicolor ? 0.88 : tint.a;
	COLOR = vec4(light, opacity * (0.54 * glass + 0.46 * halo));
}
