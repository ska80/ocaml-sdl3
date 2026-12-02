#version 450

layout(location = 0) in vec4 vertex_color;
layout(location = 0) out vec4 first;
layout(location = 1) out vec4 second;

void main() {
    first = vertex_color;
    second = vec4(vertex_color.bgr, vertex_color.a);
}
