#version 450
#extension GL_GOOGLE_include_directive : require
#define FRAME_SET 1
#include "frame.glsl"

layout(location = 0) in vec3 pos;
layout(location = 1) in vec3 normal;
layout(location = 2) in vec4 paint;
layout(location = 3) in float part;
layout(location = 0) out vec3 world;
layout(location = 1) out vec3 world_normal;
layout(location = 2) out vec4 material;

void main() {
    vec3 p = pos;
    vec3 n = normal;
    float t = frame.eye_time.w;
    if (part > 1.5) {
        float a = (0.43 + 0.09 * part) * t + 2.1 * part;
        p.xz = rotate_2d(t + part) * p.xz;
        n.xz = rotate_2d(t + part) * n.xz;
        vec2 radius = (part > 2.5 && part < 3.5) ? vec2(1.20, 0.82) : vec2(2.61, 1.97);
        p += vec3(radius * vec2(cos(a), sin(a)), 1.23 * sin(a + part));
    } else if (part > 0.5) {
        p.xy = rotate_2d(-0.38 * t) * p.xy;
        n.xy = rotate_2d(-0.38 * t) * n.xy;
    }
    world = p;
    world_normal = n;
    material = paint;
    gl_Position = project_point(p);
}
