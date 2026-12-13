// Live frame: mix the pre-rendered light passes, then print the artwork onto its surfaces.
#include <metal_stdlib>
using namespace metal;

struct Frame {
    float4 lamp, window, room;     // linear gains per pass
    float4 patch;                  // tonearm patch in plate uv: origin, size
    float4 crop;                   // view uv -> plate uv: offset, scale
    float4 base;                   // the part of the plate the scene textures hold, in plate uv
    float4 hole;                   // left clear for the moving part drawn over it; zero size = none
    float4 origin;                 // screen pixel of this view's top left, so the dither runs on across views;
                                   // z: draw only the inside of this artwork slot
    float3x3 armA, armB;           // plate uv of the wanted arm -> where it is in each rendered position
    float angle, range, bare, between; // record rotation; bare = only objects and shadows; between the two
    float4 shelf;                  // the part of the wall the shelf covers, in plate uv; zero size = no shelf
    float4 held;                   // the part of it the shelf textures hold
    float4 plants;                 // x: which plants are on it, one bit each
    float4 desk, wallColour;       // linear colour; desk.w = how much wood grain shows
    float4 eye, right, up, fwd, lens;  // the camera, to find where on the desk or wall a pixel lies
};

struct Out { float4 pos [[position]]; float2 uv; };

vertex Out fullscreen(uint v [[vertex_id]]) {
    float2 p = float2((v << 1) & 2, v & 2);
    return { float4(p * float2(2, -2) + float2(-1, 1), 0, 1), p };
}

static float3 encode(float3 c) {
    return select(1.055 * pow(c, 1 / 2.4) - 0.055, c * 12.92, c <= 0.0031308);
}

// The id map's word at uv: id 4 bits | desk or wall share 4 | artwork v 12 | u 12.
static uint wordAt(texture2d<uint> ids, float2 uv) {
    float2 size = float2(ids.get_width(), ids.get_height());
    return ids.read(uint2(clamp(uv * size, float2(0), size - 1))).r;
}

// Whether this word of an id map is something every turntable's render has alike: artwork, or bare wall.
static bool still(uint t) {
    int id = t >> 28;
    return (id >= 1 && id <= 5) || (id == 9 && (t >> 24 & 15) == 15);
}

// How much of the moving tonearm is at uv. `reach` widens it, so no fringe is left behind.
static float armAt(texture2d<uint> ids, float2 uv, float reach) {
    if (any(uv < 0) || any(uv > 1)) return 0;
    float2 texel = 1.0 / float2(ids.get_width(), ids.get_height());
    float n = 0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++)
        n += wordAt(ids, uv + texel * float2(x, y) * reach) >> 28 == 15 ? 1 : 0;
    return n / 9;
}

static float3 mixLight(constant Frame &F, texture2d<float> l, texture2d<float> w, texture2d<float> r, float2 uv) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    return l.sample(s, uv).rgb * F.lamp.rgb + w.sample(s, uv).rgb * F.window.rgb + r.sample(s, uv).rgb * F.room.rgb;
}

// The shelf with one more plant on it. Where the plant hides what was there, it is simply what was rendered.
// Elsewhere it scales the light by what it changes, so the shadows of several plants add up; but not where it
// changes next to nothing, or on another plant, where all that would add is render noise.
static float3 planted(float3 there, float3 empty, float3 alone, thread float &covered) {
    float change = length(alone - empty) / (length(empty) + 0.01);
    float3 shade = mix(float3(1), alone / max(empty, 1e-4), smoothstep(0.03, 0.12, change) * (1 - covered));
    float cover = smoothstep(0.2, 0.5, change);
    covered = max(covered, cover);
    return mix(there * shade, alone, cover);
}

// The id map's word at uv, taken from a plant's own map wherever that plant changes it.
static uint idAt(texture2d<uint> base, texture2d<uint> money, texture2d<uint> jade, texture2d<uint> lily,
    int present, float2 uv) {
    uint bare = wordAt(base, uv), t = bare;
    if (present & 1) { uint p = wordAt(money, uv); if (p != bare) t = p; }
    if (present & 2) { uint p = wordAt(jade, uv); if (p != bare) t = p; }
    if (present & 4) { uint p = wordAt(lily, uv); if (p != bare) t = p; }
    return t;
}

// Where the ray through this point of the picture meets a flat surface: axis 1 = desk top, 2 = wall face.
static float3 meets(constant Frame &F, float2 plate, int axis, float at) {
    float2 ref = plate * float2(2380, 1546);
    float3 d = F.fwd.xyz + F.right.xyz * (ref.x - F.lens.y) / F.lens.x - F.up.xyz * (ref.y - F.lens.z) / F.lens.x;
    return F.eye.xyz + d * ((at - F.eye[axis]) / d[axis]);
}

fragment float4 composite(Out in [[stage_in]], constant Frame &F [[buffer(0)]],
    texture2d<float> lamp [[texture(0)]], texture2d<float> window [[texture(1)]], texture2d<float> room [[texture(2)]],
    texture2d<uint> ids [[texture(3)]],
    texture2d<float> eLamp [[texture(4)]], texture2d<float> eWindow [[texture(5)]], texture2d<float> eRoom [[texture(6)]],
    texture2d<uint> eIds [[texture(7)]],
    array<texture2d<float>, 7> art [[texture(8)]],
    texture2d<float> aLamp [[texture(15)]], texture2d<float> aWindow [[texture(16)]], texture2d<float> aRoom [[texture(17)]],
    texture2d<uint> aIds [[texture(18)]],
    texture2d<float> bLamp [[texture(19)]], texture2d<float> bWindow [[texture(20)]], texture2d<float> bRoom [[texture(21)]],
    texture2d<uint> bIds [[texture(22)]],
    texture2d<float> dLamp [[texture(23)]], texture2d<float> dWindow [[texture(24)]], texture2d<float> dRoom [[texture(25)]],
    texture2d<uint> dIds [[texture(26)]],
    // lamp, window, room, ids, with that plant alone on the shelf
    texture2d<float> mLamp [[texture(27)]], texture2d<float> mWindow [[texture(28)]], texture2d<float> mRoom [[texture(29)]],
    texture2d<uint> mIds [[texture(30)]],
    texture2d<float> jLamp [[texture(31)]], texture2d<float> jWindow [[texture(32)]], texture2d<float> jRoom [[texture(33)]],
    texture2d<uint> jIds [[texture(34)]],
    texture2d<float> lLamp [[texture(35)]], texture2d<float> lWindow [[texture(36)]], texture2d<float> lRoom [[texture(37)]],
    texture2d<uint> lIds [[texture(38)]],
    texture2d<float> wood [[texture(39)]], texture2d<float> plaster [[texture(40)]])
{
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    constexpr sampler trilinear(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(8));
    constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
    float2 p = F.crop.xy + in.uv * F.crop.zw;
    if (F.hole.z > 0 && all(p >= F.hole.xy) && all(p <= F.hole.xy + F.hole.zw)) return float4(0);
    float2 bp = (p - F.base.xy) / F.base.zw;
    float2 q = (p - F.patch.xy) / F.patch.zw;
    bool onArm = all(q >= 0) && all(q <= 1);

    float3 light, armLight = 0;
    float arm = 0;                                  // coverage of the moving arm at this pixel
    if (onArm) {
        // Behind the arm: the rendered position (which has its shadow), except where it holds the arm itself.
        float3 bare = mixLight(F, eLamp, eWindow, eRoom, q);
        float3 a = mix(mixLight(F, aLamp, aWindow, aRoom, q), bare, saturate(armAt(aIds, q, 1.5) * 9));
        float3 b = mix(mixLight(F, bLamp, bWindow, bRoom, q), bare, saturate(armAt(bIds, q, 1.5) * 9));
        light = mix(a, b, F.between);
        // The arm: each rendered position turned to the wanted angle, where the two line up.
        float3 ha = F.armA * float3(p, 1), hb = F.armB * float3(p, 1);
        float2 qa = (ha.xy / ha.z - F.patch.xy) / F.patch.zw, qb = (hb.xy / hb.z - F.patch.xy) / F.patch.zw;
        float wa = saturate(armAt(aIds, qa, 0.8) * 1.8) * (1 - F.between);
        float wb = saturate(armAt(bIds, qb, 0.8) * 1.8) * F.between;
        arm = wa + wb;
        if (arm > 0) armLight = (mixLight(F, aLamp, aWindow, aRoom, qa) * wa
                                 + mixLight(F, bLamp, bWindow, bRoom, qb) * wb) / arm;
    } else {
        light = mixLight(F, lamp, window, room, bp);
    }
    float2 dq = (p - F.shelf.xy) / F.shelf.zw;
    bool onShelf = F.shelf.z > 0 && all(dq >= 0) && all(dq <= 1);
    float2 sq = (p - F.held.xy) / F.held.zw;        // the same place in the shelf textures
    int present = int(F.plants.x);
    // Low down, this area reaches behind the turntables, and the shelf's renders have only the first one in them:
    // there it may only change what is bare wall or artwork both here and in those renders.
    if (onShelf && dq.y > 0.75)
        onShelf = still(onArm ? wordAt(eIds, q) : wordAt(ids, bp)) && still(wordAt(dIds, sq));
    if (onShelf) {                                  // feathered, so no edge shows
        float2 edge = smoothstep(0.0, 0.05, dq) * smoothstep(0.0, 0.05, 1 - dq);
        float3 empty = mixLight(F, dLamp, dWindow, dRoom, sq), there = empty;
        float covered = 0;
        if (present & 1) there = planted(there, empty, mixLight(F, mLamp, mWindow, mRoom, sq), covered);
        if (present & 2) there = planted(there, empty, mixLight(F, jLamp, jWindow, jRoom, sq), covered);
        if (present & 4) there = planted(there, empty, mixLight(F, lLamp, lWindow, lRoom, sq), covered);
        light = mix(light, there, edge.x * edge.y);
    }
    light *= F.range;
    armLight *= F.range;

    // Average artwork and surface colours over neighbouring texels so their edges are not jagged.
    texture2d<uint> here = onArm ? eIds : onShelf ? dIds : ids;
    texture2d<float> shade = onArm ? eLamp : onShelf ? dLamp : lamp;   // its alpha: the soft shadow
    float2 at = onArm ? q : onShelf ? sq : bp;
    float4 area = onArm ? F.patch : onShelf ? F.held : F.base;      // where `here` sits in the plate
    float2 texel = 1.0 / float2(here.get_width(), here.get_height());
    constexpr sampler tile(filter::linear, mip_filter::linear, address::repeat);
    int outlines = onShelf && !onArm ? present : 0;  // the plants' id maps lie over the shelf, not the arm patch
    if (F.origin.z > 0) {                           // only pixels wholly inside that artwork
        for (int i = 0; i < 4; i++) {
            float2 where = at + texel * (float2(i & 1, i >> 1) - 0.5) * 1.5;
            if (idAt(here, mIds, jIds, lIds, outlines, where) >> 28 != uint(F.origin.z))
                return float4(0);
        }
    }
    float3 albedo = 0;
    float kept = 0, solid = 0;
    for (int i = 0; i < 4; i++) {
        float2 where = at + texel * (float2(i & 1, i >> 1) - 0.5) * 0.7;
        uint t = idAt(here, mIds, jIds, lIds, outlines, where);
        float soft = shade.sample(nearest, where).a;
        kept += soft / 4;
        solid += (soft > 0.99 ? 0.25 : 0.0);
        int id = t >> 28;
        float cover = float(t >> 24 & 15) / 15;     // desk and wall only: their share of the pixel
        // Edge pixels were rendered partly white, so let the artwork claim them: no pale fringe.
        for (int k = 0; k < 4 && (id == 0 || id == 8 || id == 9); k++) {
            float2 next = at + texel * float2(k < 2 ? (k * 2 - 1) : 0, k < 2 ? 0 : (k * 2 - 5)) * 1.2;
            uint n = idAt(here, mIds, jIds, lIds, outlines, next);
            int other = n >> 28;
            if (other >= 1 && other <= 7) { t = n; id = other; }
        }
        float2 drawn = float2(t & 4095, t >> 12 & 4095) / 4095;     // artwork only: where on it
        float3 a = 1;
        if (id >= 1 && id <= 6) {
            float2 uv = drawn;
            if (id == 6) {                      // the label turns with the record
                float c = cos(F.angle), n = sin(F.angle);
                uv = float2x2(float2(c, -n), float2(n, c)) * (uv - 0.5) + 0.5;
            }
            // Explicit level: implicit derivatives break across surface boundaries.
            a = art[id - 1].sample(trilinear, uv, level(0.5)).rgb * 1.4;   // surfaces were rendered at 0.8; a little extra keeps covers vivid
        } else if (id == 7) {                   // maker's mark pressed into the plinth
            float ink = art[6].sample(tile, drawn).a;
            float lip = art[6].sample(tile, drawn + float2(0, 0.06)).a;
            a = 1 - 0.6 * ink + 1.2 * saturate(lip - ink);
        } else if (id == 8) {                   // desk: rendered at 0.2
            float2 world = meets(F, area.xy + where * area.zw, 1, 0).xz;
            float3 g = wood.sample(tile, world.yx * float2(0.11, 0.075), level(0.5)).rgb;
            float3 grain = g * g * 4.6;
            // The 0.06 stands for the varnish's reflection, which is white whatever the wood.
            a = mix(float3(1), (F.desk.rgb * mix(float3(1), grain, F.desk.w) + 0.06) / 0.26, cover);
        } else if (id == 9) {                   // wall: rendered at 0.55
            float2 world = meets(F, area.xy + where * area.zw, 2, -3.46).xy;
            float3 w = plaster.sample(tile, world * 0.085, level(0.5)).rgb;
            float grain = 0.55 + 0.45 * dot(w, float3(0.33)) / 0.55;
            a = mix(float3(1), F.wallColour.rgb / 0.55 * grain, cover);
        }
        albedo += a / 4;
    }
    float3 c = mix(light * albedo, armLight, arm);
    kept = max(kept, arm);
    solid = max(solid, arm);
    // Gentle highlight shoulder, so the bulb rolls off instead of clipping flat.
    c = select(c, 0.72 + 0.28 * (1 - exp(-(c - 0.72) / 0.28)), c > 0.72);

    float3 e = saturate(encode(c));
    float noise = fract(sin(dot(in.pos.xy + F.origin.xy, float2(12.9898, 78.233))) * 43758.5453);
    e += (noise - 0.5) / 255;
    if (F.bare > 0.5)                           // premultiplied: objects, plus black where they cast shade
        return float4(e * solid, kept);
    return float4(e, 1);
}
