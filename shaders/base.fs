#version 460
precision highp float;
precision highp sampler2D;

in vec2 fragTexCoord;
in vec4 fragColor;
out vec4 finalColor;

uniform vec2 resolution;

// rect = (a, b, w, h)
uniform vec4 rect;
// round = (r, n)
uniform vec4 round;
uniform vec4 albedo;
uniform vec4 emission;
uniform sampler2D backBuffer;

vec4 safeSample (sampler2D tex, vec2 position) {
	vec2 clamped = clamp(position, vec2(0.0), vec2(1.0));
	vec2 overshoot = position - clamped;
	return texture(tex, clamped - overshoot);
}

void main() {
	vec2 uv = gl_FragCoord.xy / resolution.xy;
	uv = clamp(uv, 0.0, 1.0);
	float a = rect.x;
	float w = rect.z;
	float h = rect.w;
	float b = rect.y;

	float r = round.x;
	float n = round.y;
	float sheenRot = round.z;

	// Compute squircle mask
	vec2 pos = gl_FragCoord.xy;
	float cx = min(r, w*0.5)/(w*0.5);
	float cy = min(r, h*0.5)/(h*0.5);
	float nx = abs((2.0 * pos.x - (2.0 * a + w)) / w);
	float ny = abs((2.0 * pos.y - (2.0 * b + h)) / h);
	float dx = max(nx - (1.0 - cx), 0.0) / cx;
	float dy = max(ny - (1.0 - cy), 0.0) / cy;
	float inside = pow(dx, n) + pow(dy, n);
	float px = (1.0 / length(resolution.xy));
	float mask = smoothstep(0.0, 1.0, max(0.0, 1.0 - pow(inside, 16.0)));

	// refract
	vec2 rectCenter = (pos - vec2(a + w * 0.5, b + h * 0.5)) / vec2(w, h);
	vec4 refracted = vec4(0.0);
	float blur = 2.0; // WHOLE NUMBERS ONLY

	for (float bx = -blur; bx <= blur; bx++) {
		for (float by = -blur; by <= blur; by++) {
			vec2 offset = ((rectCenter * pow(inside, 2.0)) / length(rect.zw)) * vec2(max(nx, dx), max(ny, dy)) * 8.0 * max(0.1, 1.0 - pow(inside, 4.0));
			vec2 blurOffset = vec2(bx, by) * px * (32.0 * inside) * pow(inside, (4.0 + 4.0 * inside)) + vec2(bx, by) * px;
			//vec2 offset = (rectCenter * pow(inside, 2.0) + vec2(bx, by)) * px;

			refracted.r += max(
				safeSample(backBuffer, uv + blurOffset - offset * 0.9).r,
				safeSample(backBuffer, uv + blurOffset + offset * 1.1).r
			);

			refracted.g += max(
				safeSample(backBuffer, uv + blurOffset - offset).g,
				safeSample(backBuffer, uv + blurOffset + offset).g
			);

			refracted.b += max(
				safeSample(backBuffer, uv + blurOffset - offset * 1.1).b,
				safeSample(backBuffer, uv + blurOffset + offset * 0.9).b
			);
		}
	}
	
	refracted /= pow(blur * 2.0 + 1.0, 2.0);
	refracted.a = 1.0;

	finalColor =
		mix(safeSample(backBuffer, uv), refracted * albedo, mask)
		+ emission * mask
		//+ vec4(pow(inside, 8.0)) * mask
		+ abs(dot(rectCenter, vec2(sin(sheenRot), cos(sheenRot)))) * pow(inside, 4.0) * mask;
		;
}
