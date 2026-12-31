shader_type spatial;

render_mode unshaded, blend_add, depth_draw_never, cull_back;

uniform vec4 inner_color : source_color = vec4(1.0, 0.8, 0.3, 1.0);
uniform vec4 outer_color : source_color = vec4(1.0, 0.3, 0.02, 1.0);

uniform float intensity = 1.2;
uniform float inner_radius = 0.87;
uniform float turbulence = 0.4;
uniform float flow_speed = 0.25;

void fragment() {
    float angle = clamp(
        dot(normalize(NORMAL), normalize(VIEW)),
        0.0,
        1.0
    );

    float radius = sqrt(max(0.0, 1.0 - angle * angle));

    // Расстояние от поверхности Солнца
    float distance = clamp(
        (radius - inner_radius) / (1.0 - inner_radius),
        0.0,
        1.0
    );

    // Направление относительно центра звезды
    vec3 ray = -normalize(VIEW);

    vec3 radial = ray * dot(NODE_POSITION_VIEW, ray)
        - NODE_POSITION_VIEW;

    vec3 p = normalize(
        (INV_VIEW_MATRIX * vec4(radial, 0.0)).xyz
        + vec3(0.00001)
    );

    // Неоднородность и движение короны
    float t = TIME * flow_speed;

    float waves = sin(
        p.x * 24.0 + p.y * 19.0
        + sin(p.z * 17.0 + t) * 3.0
    );

    float variation = 1.0 + waves * turbulence;

    // Плавное затухание от поверхности наружу
    float inner_fade = smoothstep(
        inner_radius - 0.06,
        inner_radius,
        radius
    );

    float outer_fade = 1.0 - smoothstep(
        0.45, 1.0, distance
    );

    float glow = exp(-distance * 4.0 / variation);

    ALBEDO = mix(
        inner_color.rgb,
        outer_color.rgb,
        distance
    );

    ALPHA = clamp(
        inner_fade * outer_fade * glow * intensity,
        0.0,
        1.0
    );
}