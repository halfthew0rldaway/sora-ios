#include <metal_stdlib>
using namespace metal;

static float soraHash12(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031f);
    p3 += dot(p3, p3.yzx + 33.33f);
    return fract((p3.x + p3.y) * p3.z);
}

/// Machined bead-blasted matte turntable plinth shader.
/// Seamlessly blends Alabaster (#F6F8FC -> #E3E7EE) and Obsidian Studio (#242833 -> #161920).
[[ stitchable ]] half4 soraPlinth(float2 position, half4 currentColor, float2 size, float isDark) {
    float2 uv = position / max(size, float2(1.0f));
    float diag = uv.x * 0.55f + uv.y * 0.45f;

    float3 topLight = float3(0.965f, 0.974f, 0.990f);
    float3 botLight = float3(0.892f, 0.908f, 0.935f);
    float3 topDark  = float3(0.145f, 0.162f, 0.202f);
    float3 botDark  = float3(0.088f, 0.098f, 0.124f);

    float3 topCol = mix(topLight, topDark, isDark);
    float3 botCol = mix(botLight, botDark, isDark);
    float3 col = mix(topCol, botCol, diag);

    float grainAmp = mix(0.016f, 0.012f, isDark);
    float fineGrain = (soraHash12(floor(position * 0.85f)) - 0.5f) * grainAmp;
    float brush = (soraHash12(float2(floor(position.y * 0.7f), floor(position.x * 0.08f))) - 0.5f) * (grainAmp * 0.5f);
    col += fineGrain + brush;

    float2 centered = uv - 0.5f;
    float edgeDist = dot(centered, centered);
    col -= edgeDist * mix(0.032f, 0.024f, isDark);

    return half4(half3(clamp(col, 0.0f, 1.0f)), 1.0h);
}

/// Physically convincing semi-gloss black vinyl record shader:
/// - Concentric micro-grooves + LP quiet track-band separators
/// - Anisotropic bowtie specular light reflection subtly modulated by disc rotation
/// - Outer bevel lip and smooth inner dead-wax ring
[[ stitchable ]] half4 soraVinyl(float2 position, half4 currentColor, float2 size, float rotationRad) {
    float2 center = size * 0.5f;
    float radius = min(size.x, size.y) * 0.5f;
    float2 rel = (position - center) / max(radius, 1.0f);
    float dist = length(rel);

    if (dist > 1.0f) {
        return half4(0.0h);
    }

    float angle = atan2(rel.y, rel.x);
    float rotAngle = angle - rotationRad;

    // Deep charcoal-black vinyl (never flat #000, never plastic chrome)
    float3 base = float3(0.068f, 0.072f, 0.082f);

    // Subtle outer bevel & raised lip
    float lip = smoothstep(0.935f, 0.975f, dist) * (1.0f - smoothstep(0.975f, 1.0f, dist));
    float outerShadow = smoothstep(0.96f, 1.0f, dist);
    float lightDir = dot(normalize(rel + float2(0.0001f)), normalize(float2(-0.707f, -0.707f)));
    base += lip * (0.045f + 0.035f * lightDir);
    base -= outerShadow * 0.045f;

    // Groove region (0.41..0.93)
    float inGrooves = smoothstep(0.40f, 0.415f, dist) * (1.0f - smoothstep(0.925f, 0.94f, dist));

    float g1 = sin(dist * 340.0f + sin(rotAngle * 2.0f) * 0.15f) * 0.5f + 0.5f;
    float g2 = sin(dist * 145.0f + 1.3f) * 0.5f + 0.5f;
    float g3 = sin(dist * 48.0f) * 0.5f + 0.5f;

    float bandGap1 = exp(-pow((dist - 0.56f) * 55.0f, 2.0f));
    float bandGap2 = exp(-pow((dist - 0.72f) * 55.0f, 2.0f));
    float bandGap3 = exp(-pow((dist - 0.85f) * 60.0f, 2.0f));
    float bandSmooth = clamp(bandGap1 + bandGap2 + bandGap3, 0.0f, 1.0f);

    float groovePattern = mix((g1 * 0.55f + g2 * 0.30f + g3 * 0.15f), 0.18f, bandSmooth);

    // Anisotropic bowtie specular reflection
    float sheenAxis = cos((angle + 0.7854f) * 2.0f);
    float primarySheen = pow(max(0.0f, sheenAxis), 5.0f);
    float secondarySheen = pow(max(0.0f, cos((angle - 0.45f) * 2.0f)), 14.0f) * 0.35f;

    float rotRipple = 0.88f + 0.12f * sin(rotAngle * 3.0f + dist * 12.0f);
    float grain = (soraHash12(floor(float2(dist * 240.0f, rotAngle * 60.0f))) - 0.5f) * 0.022f;

    float specular = (primarySheen * 0.15f + secondarySheen * 0.09f) * rotRipple;
    float grooveLight = inGrooves * (groovePattern * (0.045f + specular * 1.45f) + specular * 0.55f + grain);

    float deadWax = smoothstep(0.36f, 0.38f, dist) * (1.0f - smoothstep(0.405f, 0.42f, dist));
    float deadWaxSheen = deadWax * primarySheen * 0.08f;

    float3 color = base + float3(grooveLight * 0.96f, grooveLight * 0.98f, grooveLight * 1.04f) + deadWaxSheen;
    color = clamp(color, 0.02f, 0.42f);

    float edgeAlpha = 1.0f - smoothstep(0.992f, 1.0f, dist);
    return half4(half3(color * edgeAlpha), half(edgeAlpha));
}
