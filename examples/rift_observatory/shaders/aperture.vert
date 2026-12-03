#version 450
#extension GL_GOOGLE_include_directive : require
#define FRAME_SET 1
#include "frame.glsl"

layout(location = 0) in vec2 position;
layout(location = 0) out vec2 uv;

void main() {
    gl_Position = project_point(vec3(1.85 * position, -0.14));
    uv = position * vec2(0.5, -0.5) + 0.5;
}
