#include <metal_stdlib>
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
