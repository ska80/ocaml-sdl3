#version 450
#extension GL_GOOGLE_include_directive : require
#include "outputs.glsl"

layout(set = 2, binding = 0) uniform sampler2D nebula;
layout(location = 0) in vec2 uv;

void main() {
    vec3 cloud = texture(nebula, uv).rgb;
    float r = length(2.0 * uv - 1.0);
    float edge = exp(-23.0 * abs(r - 0.963));
    vec3 light = edge * vec3(0.08, 0.44, 0.58);
    vec3 bright = max(cloud - 0.25, 0.0) * 0.64 + light;
    write_colors(cloud + light, bright, 1.0);
}
