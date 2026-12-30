shader_type spatial;

render_mode blend_mix, depth_draw_never, cull_back;

uniform sampler2D cloud_texture : repeat_enable, filter_linear_mipmap;

uniform vec4 cloud_color : source_color = vec4(0.95, 0.97, 1.0, 1.0);

uniform float coverage : hint_range(0.0, 1.0) = 0.52;
uniform float opacity : hint_range(0.0, 1.0) = 0.75;
uniform float cloud_speed = 0.0005;
uniform float distortion = 0.003;

varying vec3 local_position;

void vertex() {
    local_position = VERTEX;
}

void fragment() {
    vec3 p = normalize(local_position);

    // Вращение облачности
    float angle = TIME * cloud_speed * TAU;
    float c = cos(angle);
    float s = sin(angle);

    p = vec3(
        p.x * c - p.z * s,
        p.y,
        p.x * s + p.z * c
    );

    // Плавное смешивание трёх проекций
    vec3 weights = pow(abs(p), vec3(4.0));
    weights /= weights.x + weights.y + weights.z;

    // Незначительная деформация облаков
    p += distortion * vec3(
        sin(p.y * 8.0 + TIME * 0.03),
        sin(p.z * 8.0 + TIME * 0.03),
        sin(p.x * 8.0 + TIME * 0.03)
    );

    vec2 scale = vec2(0.16, 0.32);

    float nx = texture(cloud_texture, p.zy * scale + 0.5).r;
    float ny = texture(cloud_texture, p.xz * scale + 0.5).r;
    float nz = texture(cloud_texture, p.xy * scale + 0.5).r;

    float noise_value =
        nx * weights.x +
        ny * weights.y +
        nz * weights.z;

    float clouds = smoothstep(
        coverage,
        coverage + 0.18,
        noise_value
    );

    ALBEDO = cloud_color.rgb;
    ALPHA = clouds * opacity;

    ROUGHNESS = 1.0;
    METALLIC = 0.0;
    SPECULAR = 0.0;
}