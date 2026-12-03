#version 450

layout(location = 0) in vec2 uv;
layout(location = 0) out vec4 color;
layout(set = 2, binding = 0) uniform sampler2D scene;
#ifdef BLOOM
layout(set = 2, binding = 1) uniform sampler2D emission;

vec3 glow() {
    vec2 step_uv = 3.0 / vec2(textureSize(emission, 0));
    vec3 sum = vec3(0.0);
    float total = 0.0;
    for (int y = -2; y <= 2; ++y) {
        for (int x = -2; x <= 2; ++x) {
            float weight = exp(-0.38 * float(x*x + y*y));
            sum += weight * texture(emission, uv + step_uv * vec2(x, y)).rgb;
            total += weight;
        }
    }
    return sum / total;
}
#endif

void main() {
    vec3 rgb = texture(scene, uv).rgb;
#ifdef BLOOM
    rgb += 1.35 * glow();
#endif
    color = vec4(clamp(rgb, 0.0, 1.0), 1.0);
}
