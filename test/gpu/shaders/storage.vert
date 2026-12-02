#version 450

layout(std140, set = 0, binding = 0) readonly buffer Vertex_data {
    uvec4 color;
} vertex_data;
layout(location = 0) flat out vec4 vertex_color;

const vec2 positions[] = vec2[](
    vec2(-1.0, -1.0), vec2(3.0, -1.0), vec2(-1.0, 3.0)
);

void main() {
    gl_Position = vec4(positions[gl_VertexIndex], 0.0, 1.0);
    vertex_color = vec4(vertex_data.color) / 255.0;
}
