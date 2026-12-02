#version 450

layout(std140, set = 1, binding = 0) uniform Draw {
    vec4 depth_and_color;
} draw;
layout(location = 0) out vec4 vertex_color;

const vec2 positions[] = vec2[](
    vec2(-1.0, -1.0), vec2(3.0, -1.0), vec2(-1.0, 3.0)
);

void main() {
    gl_Position = vec4(positions[gl_VertexIndex], draw.depth_and_color.x, 1.0);
    vertex_color = vec4(draw.depth_and_color.yzw, 1.0);
}
