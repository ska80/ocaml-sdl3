#version 450
#extension GL_GOOGLE_include_directive : require
#define FRAME_SET 3
#include "frame.glsl"
#include "outputs.glsl"

layout(location = 0) in vec3 world;
layout(location = 1) in vec3 world_normal;
layout(location = 2) in vec4 material;

void main() {
    vec3 n = normalize(world_normal);
    vec3 v = normalize(frame.eye_time.xyz - world);
    if (dot(n, v) < 0.0) n = -n;
    vec3 key = normalize(vec3(-2.0, 3.0, 4.0) - world * 0.24);
    vec3 rim = normalize(vec3(2.1, -1.0, -1.4) - world * 0.16);
    float highlight = pow(max(dot(n, normalize(key + v)), 0.0), 42.0);
    float edge = pow(1.0 - max(dot(n, v), 0.0), 3.0);
    float diffuse = 0.21 + 0.68 * max(0.0, dot(n, key));
    vec3 reflected = vec3(0.08, 0.21, 0.38) * max(0.0, dot(n, rim));
    vec3 lit = material.rgb * diffuse + highlight * vec3(0.57, 0.50, 0.40)
             + reflected * (0.65 + edge) + edge * vec3(0.04, 0.06, 0.11);
    float beat = 0.72 + 0.13 * sin(frame.eye_time.w * 3.0 + length(world.xy) * 2.0);
    vec3 glow = material.rgb * material.a * (beat + 0.36 * frame.pulse.y);
    write_colors(lit + glow, glow, 1.0);
}
