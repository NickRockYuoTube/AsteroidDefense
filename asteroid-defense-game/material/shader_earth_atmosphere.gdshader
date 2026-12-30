shader_type spatial;

render_mode unshaded, blend_add, depth_draw_never, cull_back;

uniform vec4 atmosphere_color : source_color = vec4(0.4, 0.5843, 0.7216, 1.0);

uniform float intensity : hint_range(0.0, 3.0) = 0.65;
uniform float fresnel_power : hint_range(0.5, 8.0) = 4.0;

uniform vec3 sun_position = vec3(-350.0, 0.0, 0.0);

void fragment() {
    vec3 normal = normalize(NORMAL);

    // Свечение по краям планеты
    float angle = clamp(dot(normal, VIEW), 0.0, 1.0);

    float fresnel = pow(1.0 - angle, fresnel_power);
    float edge_fade = smoothstep(0.0, 0.18, angle);

    // Направление на Солнце
    vec3 sun_view = (VIEW_MATRIX * vec4(sun_position, 1.0)).xyz;
    vec3 light_direction = normalize(sun_view - VERTEX);

    // Плавный переход между днём и ночью
    float sunlight = smoothstep(
        -0.15,
        0.35,
        dot(normal, light_direction)
    );

    sunlight = mix(0.02, 1.0, sunlight);

    ALBEDO = atmosphere_color.rgb;

    ALPHA = clamp(
        fresnel * edge_fade * intensity * sunlight,
        0.0,
        1.0
    );
}