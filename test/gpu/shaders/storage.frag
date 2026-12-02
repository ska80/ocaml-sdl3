#version 450

layout(set = 2, binding = 0) uniform sampler2D tint;
layout(std140, set = 2, binding = 1) readonly buffer Fragment_data {
    uvec4 color;
} fragment_data;
layout(location = 0) flat in vec4 vertex_color;
layout(location = 0) out vec4 color;

void main() {
    color = vec4(vertex_color.r, float(fragment_data.color.g) / 255.0,
                 vertex_color.b * texture(tint, vec2(0.5)).b, 1.0);
}
