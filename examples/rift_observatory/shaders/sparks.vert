#version 450
#extension GL_GOOGLE_include_directive : require
#define FRAME_SET 1
#include "frame.glsl"

struct Spark { vec4 position_light; vec4 tint_size; };
layout(std140, set = 0, binding = 0) readonly buffer Sparks { Spark sparks[]; } scene;
layout(std140, set = 0, binding = 1) readonly buffer Workload { uvec4 counts; } workload;
layout(location = 0) out vec2 corner;
layout(location = 1) out vec4 tint_light;

const vec2 quad[6] = vec2[6](
    vec2(-1, -1), vec2(1, -1), vec2(1, 1),
    vec2(-1, -1), vec2(1, 1), vec2(-1, 1));

void main() {
    uint index = uint(gl_InstanceIndex);
    corner = quad[gl_VertexIndex];
    if (index >= workload.counts.x) {
        // The GPU chooses the update count. No draw reads an inactive slot.
        gl_Position = vec4(2.0, 2.0, 0.0, 1.0);
        tint_light = vec4(0.0);
        return;
    }
    Spark spark = scene.sparks[index];
    vec3 billboard = (frame.right_tan.xyz * corner.x + frame.up_aspect.xyz * corner.y)
                   * spark.tint_size.w;
    gl_Position = project_point(spark.position_light.xyz + billboard);
    tint_light = vec4(spark.tint_size.rgb, spark.position_light.w);
}
