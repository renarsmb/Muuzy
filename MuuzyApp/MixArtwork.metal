#include <metal_stdlib>
#include <SwiftUI/SwiftUI.h>
using namespace metal;

[[ stitchable ]] float2 muuzyWaterRipple(float2 position, float2 size, float progress) {
    float2 center = size * float2(0.52, 0.46);
    float2 delta = position - center;
    float distance = length(delta);
    float reach = length(size) * 0.60;
    float front = distance - reach * progress;
    float band = max(20.0, reach * 0.13);
    float normalizedFront = front / band;
    float envelope = exp(-normalizedFront * normalizedFront);
    float strength = sin(progress * 3.14159265) * 13.0;
    float2 direction = delta / max(distance, 1.0);
    float2 samplePosition = position + direction * sin(front * 0.17) * envelope * strength;
    return clamp(samplePosition, float2(0.0), max(float2(0.0), size - float2(1.0)));
}

[[ stitchable ]] half4 muuzyPlaylistBlur(float2 position, SwiftUI::Layer layer,
                                        float viewportY, float viewportHeight, float artworkHeight) {
    float y = position.y + viewportY;
    float top = 1.0 - smoothstep(14.0, 100.0, y);
    float bottom = smoothstep(viewportHeight - 86.0, viewportHeight - 8.0, y);
    float artwork = artworkHeight > 0.0 ? smoothstep(artworkHeight - 164.0, artworkHeight - 36.0, position.y) : 0.0;
    float radius = max(max(top, bottom), artwork) * 13.0;
    half4 pixel = layer.sample(position);
    if (radius > 0.2) {
        float2 horizontal = float2(radius, 0.0);
        float2 vertical = float2(0.0, radius);
        pixel = pixel * 0.16h
            + (layer.sample(position + horizontal) + layer.sample(position - horizontal)
               + layer.sample(position + vertical) + layer.sample(position - vertical)) * 0.05h
            + (layer.sample(position + horizontal * 0.5) + layer.sample(position - horizontal * 0.5)
               + layer.sample(position + vertical * 0.5) + layer.sample(position - vertical * 0.5)) * 0.10h
            + (layer.sample(position + (horizontal + vertical) * 0.65)
               + layer.sample(position + (vertical - horizontal) * 0.65)
               + layer.sample(position + (horizontal - vertical) * 0.65)
               + layer.sample(position - (horizontal + vertical) * 0.65)) * 0.06h;
    }

    if (artworkHeight > 0.0) {
        half4 base = half4(0.023h, 0.029h, 0.075h, 1.0h);
        half edge = half(smoothstep(artworkHeight - 58.0, artworkHeight, position.y));
        pixel = mix(pixel * half4(0.88h, 0.88h, 0.88h, 1.0h), base, edge);
    }
    return pixel;
}
