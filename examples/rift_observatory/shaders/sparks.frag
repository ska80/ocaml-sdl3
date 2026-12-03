#version 450
#extension GL_GOOGLE_include_directive : require
#include "outputs.glsl"

layout(location = 0) in vec2 corner;
layout(location = 1) in vec4 tint_light;

void main() {
    float r2 = dot(corner, corner);
    float halo = exp(-3.8 * r2) * (1.0 - smoothstep(0.54, 1.0, r2));
    vec3 tint = mix(tint_light.rgb, vec3(1.0), 0.46 * exp(-11.0 * r2));
    write_colors(tint, tint * 0.55, halo * tint_light.a);
}
