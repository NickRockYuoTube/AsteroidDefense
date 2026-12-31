shader_type spatial;

render_mode unshaded, cull_back;

uniform vec4 cold_color : source_color = vec4(0.85, 0.20, 0.015, 1.0);
uniform vec4 hot_color : source_color = vec4(1.0, 0.75, 0.12, 1.0);
uniform vec4 bright_color : source_color = vec4(1.0, 0.97, 0.65, 1.0);

uniform float granulation_scale = 35.0;
uniform float flow_speed = 0.15;
uniform float brightness = 1.0;

varying vec3 local_position;

float hash31(vec3 p) {
    p = fract(p * 0.1031);
    p += dot(p, p.yzx + 33.33);
    return fract((p.x + p.y) * p.z);
}

float value_noise(vec3 p) {
    vec3 i = floor(p);
    vec3 f = fract(p);

    f = f * f * (3.0 - 2.0 * f);

    return mix(
        mix(
            mix(hash31(i), hash31(i + vec3(1,0,0)), f.x),
            mix(hash31(i + vec3(0,1,0)), hash31(i + vec3(1,1,0)), f.x),
            f.y
        ),
        mix(
            mix(hash31(i + vec3(0,0,1)), hash31(i + vec3(1,0,1)), f.x),
            mix(hash31(i + vec3(0,1,1)), hash31(i + vec3(1,1,1)), f.x),
            f.y
        ),
        f.z
    );
}

float fbm(vec3 p) {
    float result = value_noise(p) * 0.57;
    result += value_noise(p * 2.03) * 0.28;
    result += value_noise(p * 4.07) * 0.15;
    return result;
}

void vertex() {
    local_position = VERTEX;
}

void fragment() {
    vec3 p = normalize(local_position) * granulation_scale;
    float t = TIME * flow_speed;

    // Крупные потоки плазмы
    float flow = value_noise(
        p * 0.18 + vec3(0.0, t * 0.5, 0.0)
    );

    // Мелкая грануляция поверхности
    float plasma = fbm(
        p + vec3(t, -t * 0.4, t * 0.3)
        + vec3(flow * 3.0)
    );

    float heat = plasma * 0.75 + flow * 0.25;

    vec3 color = mix(
        cold_color.rgb,
        hot_color.rgb,
        smoothstep(0.15, 0.65, heat)
    );

    color = mix(
        color,
        bright_color.rgb,
        smoothstep(0.55, 0.85, heat)
    );

    // Затемнение краёв звезды
    float angle = clamp(dot(normalize(NORMAL), VIEW), 0.0, 1.0);
    float limb = mix(0.65, 1.0, pow(angle, 0.6));

    ALBEDO = color * brightness * limb;
}