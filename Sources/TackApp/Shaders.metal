#include <metal_stdlib>
using namespace metal;

struct Fragment {
    float4 position [[position]];
    /// 0 to 1 across the rectangle, (0, 0) at its top-left corner.
    float2 uv;
};

/// Draws one rectangle as a four-vertex triangle strip. `rect` is (left, top, right, bottom) in
/// clip space: -1 to 1 across the drawable, x right and y up.
vertex Fragment quadVertex(uint vertexID [[vertex_id]], constant float4 &rect [[buffer(0)]]) {
    float2 corner = float2(vertexID & 1, vertexID >> 1);
    float2 position = float2(mix(rect.x, rect.z, corner.x), mix(rect.y, rect.w, corner.y));
    return { float4(position, 0, 1), corner };
}

/// A texture's colour, premultiplied by its alpha, mixed over what is drawn by `opacity`, 0 to 1.
fragment float4 textureFragment(Fragment in [[stage_in]],
                                texture2d<float> image [[texture(0)]],
                                sampler imageSampler [[sampler(0)]],
                                constant float &opacity [[buffer(0)]]) {
    return image.sample(imageSampler, in.uv) * opacity;
}

/// One flat colour, premultiplied by its alpha.
fragment float4 colorFragment(Fragment in [[stage_in]], constant float4 &color [[buffer(0)]]) {
    return color;
}

/// The fill of a panel whose image is not there: linear colours, opaque.
struct TileColors {
    float4 topLeft;
    float4 bottomRight;
};

/// A gradient mostly from top to bottom, with a line of light one pixel wide just inside the edge.
fragment float4 tileFragment(Fragment in [[stage_in]], constant TileColors &colors [[buffer(0)]]) {
    float4 fill = mix(colors.topLeft, colors.bottomRight, dot(in.uv, float2(0.33, 0.67)));
    float2 pixel = fwidth(in.uv);
    bool edge = any(in.uv < pixel) || any(in.uv > 1 - pixel);
    return edge ? mix(fill, float4(1), 0.035) : fill;
}

/// Marks Core Graphics drew on a transparent sRGB bitmap, which keeps colour premultiplied by alpha in
/// sRGB-encoded values: made linear, then premultiplied again, so they blend over what is drawn as a
/// texture's colour does.
fragment float4 markFragment(Fragment in [[stage_in]],
                             texture2d<float> marks [[texture(0)]],
                             sampler markSampler [[sampler(0)]]) {
    float4 sampled = marks.sample(markSampler, in.uv);
    if (sampled.a <= 0) {
        return float4(0);
    }
    float3 encoded = saturate(sampled.rgb / sampled.a);
    float3 linear = select(pow((encoded + 0.055) / 1.055, 2.4), encoded / 12.92, encoded <= 0.04045);
    return float4(linear * sampled.a, sampled.a);
}

/// The canvas and text colours of a label, sRGB-encoded.
struct LabelColors {
    float4 canvas;
    float4 text;
};

/// A label's text on the canvas. Coverage mixes the two colours in sRGB-encoded values, as Core Text
/// blends text onto an sRGB bitmap; the mix is made linear for the drawable, which encodes it again.
fragment float4 labelFragment(Fragment in [[stage_in]],
                              texture2d<float> coverage [[texture(0)]],
                              sampler coverageSampler [[sampler(0)]],
                              constant LabelColors &colors [[buffer(0)]]) {
    float3 encoded = mix(colors.canvas.rgb, colors.text.rgb, coverage.sample(coverageSampler, in.uv).r);
    float3 linear = select(pow((encoded + 0.055) / 1.055, 2.4), encoded / 12.92, encoded <= 0.04045);
    return float4(linear, 1);
}
