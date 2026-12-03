shader_type spatial;

uniform vec4 color : source_color = vec4(1.0, 0.7, 0.85, 1.0);
uniform float wobble = 0.035;
uniform float speed = 5.0;

void vertex() {
	float w = sin(TIME * speed + VERTEX.y * 7.0) * cos(TIME * speed * 0.7 + VERTEX.x * 6.0);
	// calm the face area (front = -Z) so eyes/mouth stay glued on
	float front = max(0.0, -NORMAL.z);
	VERTEX += NORMAL * w * wobble * (1.0 - 0.85 * front);
}

void fragment() {
	ALBEDO = color.rgb;
	ROUGHNESS = 0.45;
	// soft rim glow = squishy candy look
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	EMISSION = vec3(1.0) * rim * 0.35;
}
