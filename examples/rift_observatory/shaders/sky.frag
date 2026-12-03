#version 450
#extension GL_GOOGLE_include_directive : require
#define FRAME_SET 3
#include "frame.glsl"
#include "outputs.glsl"

layout(location = 0) in vec2 uv;

float stars(vec2 p, vec2 grid, float threshold) {
    vec2 cell = floor(p * grid);
    vec2 shift = vec2(hash21(cell + 2.4), hash21(cell + 4.9));
    vec2 point = fract(p * grid) - (0.2 + 0.6 * shift);
    float light = smoothstep(threshold, 1.0, hash21(cell));
    return light * exp(-90.0 * dot(point, point));
}

void main() {
    vec2 p = uv - 0.5;
    p.x *= frame.up_aspect.w;
    vec2 drift = frame.eye_time.xy * 0.011;
    float haze = exp(-2.5 * length(p * vec2(0.7, 1.8)));
    float band = exp(-9.0 * abs(p.y + 0.18 * p.x + 0.09));
    float star = stars(uv + drift, vec2(94.0, 56.0), 0.88)
               + 0.45 * stars(uv + drift * 0.6, vec2(176.0, 115.0), 0.91);
    vec3 light = star * vec3(0.56, 0.69, 0.89);
    vec3 sky = vec3(0.009, 0.015, 0.036)
             + haze * vec3(0.024, 0.033, 0.075)
             + band * vec3(0.014, 0.019, 0.046);
    write_colors(sky + light, light * 0.20, 1.0);
}
