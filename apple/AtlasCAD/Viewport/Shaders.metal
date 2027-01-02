#include <metal_stdlib>
using namespace metal;

// Layouts match the Swift structs in MeshRenderer.swift. Colours are linear;
// the render target is sRGB.

struct SurfaceVertex {
    float3 position;
    float3 normal;
    uint face;
};

struct EdgeSegment {
    float3 start;
    float3 end;
};

struct SceneUniforms {
    float4x4 clipFromModel;
    float4x4 viewFromModel;
    float2 viewport;   // pixels
    float edgeWidth;   // pixels
    float edgeBias;    // clip depth
    uint highlighted;  // face ID, 0 for none
};

struct BackdropVarying {
    float4 position [[position]];
    float height;  // 0 at the bottom, 1 at the top
};

// One triangle that covers the whole target.
vertex BackdropVarying backdropVertex(uint id [[vertex_id]])
{
    const float2 corner = float2(id == 1 ? 2.0 : 0.0, id == 2 ? 2.0 : 0.0);
    BackdropVarying out;
    out.position = float4(corner * 2.0 - 1.0, 0.0, 1.0);
    out.height = corner.y;
    return out;
}

fragment float4 backdropFragment(BackdropVarying in [[stage_in]],
                                 constant float4 *colors [[buffer(0)]])
{
    return mix(colors[1], colors[0], in.height);
}

struct SurfaceVarying {
    float4 position [[position]];
    float3 normal;
    uint highlighted [[flat]];
};

vertex SurfaceVarying surfaceVertex(uint id [[vertex_id]],
                                    const device SurfaceVertex *vertices [[buffer(0)]],
                                    constant SceneUniforms &scene [[buffer(1)]])
{
    SurfaceVarying out;
    out.position = scene.clipFromModel * float4(vertices[id].position, 1.0);
    out.normal = (scene.viewFromModel * float4(vertices[id].normal, 0.0)).xyz;
    out.highlighted = scene.highlighted != 0 && vertices[id].face == scene.highlighted ? 1 : 0;
    return out;
}

// Lights are fixed to the view, so each planar face keeps a distinct tone.
fragment float4 surfaceFragment(SurfaceVarying in [[stage_in]])
{
    const float3 normal = normalize(in.normal);
    const float3 key = normalize(float3(-0.45, 0.75, 0.60));
    const float3 fill = normalize(float3(0.80, 0.10, 0.55));
    const float3 halfway = normalize(key + float3(0.0, 0.0, 1.0));

    const float ambient = 0.30 + 0.10 * normal.y;
    const float diffuse = 0.62 * saturate(dot(normal, key)) + 0.32 * saturate(dot(normal, fill));
    const float highlight = 0.06 * pow(saturate(dot(normal, halfway)), 48.0);

    const float3 base = in.highlighted != 0 ? float3(0.95, 0.50, 0.10) : float3(0.30, 0.42, 0.55);
    return float4(base * (ambient + diffuse) + highlight, 1.0);
}

// Each instance is one segment, widened to a constant pixel width.
vertex float4 edgeVertex(uint corner [[vertex_id]],
                         uint segment [[instance_id]],
                         const device EdgeSegment *segments [[buffer(0)]],
                         constant SceneUniforms &scene [[buffer(1)]])
{
    // The projection is orthographic, so w is 1 throughout.
    const float4 start = scene.clipFromModel * float4(segments[segment].start, 1.0);
    const float4 end = scene.clipFromModel * float4(segments[segment].end, 1.0);
    const float2 delta = (end.xy - start.xy) * 0.5 * scene.viewport;
    const float span = length(delta);
    const float2 along = span > 1e-4 ? delta / span : float2(1.0, 0.0);
    const float2 across = float2(-along.y, along.x);

    const bool atEnd = (corner & 2) != 0;
    const float side = (corner & 1) != 0 ? 1.0 : -1.0;
    const float2 offset = (across * side + along * (atEnd ? 1.0 : -1.0)) * 0.5 * scene.edgeWidth;

    float4 position = atEnd ? end : start;
    position.xy += offset * 2.0 / scene.viewport;
    position.z = max(position.z - scene.edgeBias, 0.0);
    return position;
}

fragment float4 edgeFragment()
{
    return float4(0.012, 0.020, 0.032, 1.0);
}
