layout(location = 0) out vec4 scene_color;
#ifdef BLOOM
layout(location = 1) out vec4 emission;
#endif

void write_colors(vec3 color, vec3 glow, float alpha) {
    scene_color = vec4(color, alpha);
#ifdef BLOOM
    emission = vec4(glow, alpha);
#endif
}
