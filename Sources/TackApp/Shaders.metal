#include <metal_stdlib>
using namespace metal;

struct Fragment {
    float4 position [[position]];
    /// 0 to 1 across the rectangle, (0, 0) at its top-left corner; for a mapped one, where in the texture it is.
    float2 uv;
};

/// Draws one rectangle as a four-vertex triangle strip. `rect` is (left, top, right, bottom) in
/// clip space: -1 to 1 across the drawable, x right and y up.
vertex Fragment quadVertex(uint vertexID [[vertex_id]], constant float4 &rect [[buffer(0)]]) {
    float2 corner = float2(vertexID & 1, vertexID >> 1);
    float2 position = float2(mix(rect.x, rect.z, corner.x), mix(rect.y, rect.w, corner.y));
    return { float4(position, 0, 1), corner };
}

/// Draws one rectangle as `quadVertex` does, with its own place in the texture at each corner. `uv` holds the ends of the
/// top edge and then those of the bottom one, the left end first.
vertex Fragment mappedQuadVertex(uint vertexID [[vertex_id]], constant float4 &rect [[buffer(0)]],
                                 constant float4 *uv [[buffer(1)]]) {
    float2 corner = float2(vertexID & 1, vertexID >> 1);
    float2 position = float2(mix(rect.x, rect.z, corner.x), mix(rect.y, rect.w, corner.y));
    float4 ends = uv[vertexID >> 1];
    return { float4(position, 0, 1), (vertexID & 1) == 0 ? ends.xy : ends.zw };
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

/// A tile of the icon on its way to its place, in fractions of the icon's side.
struct LiquidTile {
    /// Its centre, and half its width and height.
    float4 box;
    /// Its corner radius, its opacity on its way, and how opaque its white is at the top and at the bottom.
    float4 look;
};

/// What the rectangle drawn holds of the icon, and how its tiles flow into one another.
struct Liquid {
    float2 origin;
    float2 size;
    /// How far apart two tiles still join, 0 for none.
    float join;
    /// The side of a pixel.
    float pixel;
    /// How thick the light along a tile's edge is.
    float line;
};

constant int liquidTileCount = 18;

/// How far `p` is outside a rounded rectangle about the origin, and negative inside it.
static float roundedBox(float2 p, float2 halfSize, float radius) {
    float2 outside = abs(p) - halfSize + radius;
    return length(max(outside, 0)) + min(max(outside.x, outside.y), 0.0) - radius;
}

/// The icon's tiles as one liquid, white premultiplied by its alpha in sRGB-encoded values, as Core Animation blends. With nothing
/// joined they look as the layers of MosaicView do, which take their place.
fragment float4 liquidFragment(Fragment in [[stage_in]],
                               constant Liquid &liquid [[buffer(0)]],
                               constant LiquidTile *tiles [[buffer(1)]]) {
    float2 p = liquid.origin + in.uv * liquid.size;
    float distances[liquidTileCount];
    float nearest = 1e3;
    for (int i = 0; i < liquidTileCount; i++) {
        float4 box = tiles[i].box;
        distances[i] = tiles[i].look.y > 0 ? roundedBox(p - box.xy, box.zw, min(tiles[i].look.x, min(box.z, box.w))) : 1e3;
        nearest = min(nearest, distances[i]);
    }

    // 1 while they flow, and 0 once each is a tile of its own.
    float flow = smoothstep(0.0, 0.02, liquid.join);
    float reach = mix(400.0, 60.0, flow);
    float joined = 0, weights = 0, opacity = 0, shade = 0;
    for (int i = 0; i < liquidTileCount; i++) {
        float4 box = tiles[i].box, look = tiles[i].look;
        if (look.y <= 0) continue;
        joined += exp((nearest - distances[i]) / max(liquid.join, 1e-4));
        // A place between two tiles has something of both.
        float weight = exp((max(nearest, 0.0) - max(distances[i], 0.0)) * reach);
        float top = box.y - box.w;
        float own = mix(look.z, look.w, saturate((p.y - top) / (2 * box.w)));
        own = mix(own, 0.5, saturate((top + liquid.line - p.y) / liquid.pixel + 0.5));
        weights += weight;
        opacity += weight * look.y;
        shade += weight * own;
    }
    if (weights <= 0) return float4(0);
    float edge = nearest - max(liquid.join, 1e-4) * log(joined);
    float2 slope = float2(dfdx(edge), dfdy(edge));

    // A tile of its own has a line inside its edge; the liquid has light where its edge faces up.
    float own = shade / weights;
    own += (1 - own) * 0.08 * saturate((edge + liquid.line) / liquid.pixel + 0.5);
    float up = saturate(-slope.y / max(length(slope), 1e-9));
    float rim = 1 - smoothstep(0.2, 1.6, abs(edge / liquid.pixel + 0.8));
    float flowing = mix(0.23, 0.1, saturate(p.y)) + rim * (0.05 + 0.24 * up * up);

    float alpha = mix(own, flowing, flow) * saturate(0.5 - edge / liquid.pixel) * opacity / weights;
    return float4(alpha);
}
