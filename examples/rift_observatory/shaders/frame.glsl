layout(std140, set = FRAME_SET, binding = 0) uniform Frame {
    vec4 eye_time;
    vec4 right_tan;
    vec4 up_aspect;
    vec4 forward;
    vec4 pulse;
    uvec4 counts;
} frame;

vec4 project_point(vec3 world) {
    vec3 view = world - frame.eye_time.xyz;
    float z = dot(view, frame.forward.xyz);
    float x = dot(view, frame.right_tan.xyz) / (frame.right_tan.w * frame.up_aspect.w);
    float y = dot(view, frame.up_aspect.xyz) / frame.right_tan.w;
    // SDL GPU uses clip-space depth from 0 to w.
    return vec4(x, y, (z - 0.2) * (40.0 / 39.8), z);
}

mat2 rotate_2d(float angle) {
    float c = cos(angle), s = sin(angle);
    return mat2(c, s, -s, c);
}

float hash21(vec2 p) {
    vec3 q = fract(vec3(p.xyx) * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}
