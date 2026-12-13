// Offline path tracer for the scene plates. Light from the lamp, the window and the
// room is accumulated separately so the app can re-mix them live.
#include <metal_stdlib>
using namespace metal;
using namespace raytracing;

// albedo.w = type;  p = roughness, metalness, anisotropy, art slot;  q.x = coverage class
struct Mat { float4 albedo; float4 p; float4 q; };
struct Uni {
    float4 camPos, right, up, fwd;
    float4 lens;                                   // focal, principal x, principal y, reference px per render px
    float4 record;                                 // xz of the spindle; z: the shelf is on the wall
    uint sample, topView, originX, originY;
};
enum { PBR = 0, SHADE = 1, TABLE = 2, PLINTH = 3, WALL = 4, VINYL = 5, ART = 6 };

constant float3 LAMP = float3(5.95, 1.45, -2.28);                 // hidden inside the shade
constant float3 LAMP_POWER = float3(1.0, 0.45, 0.13) * 31.0;
constant float LAMP_R = 0.30;

struct Rect { float3 c, u, v, L; };               // one-sided, emits along cross(u, v)
// 0: low sun through the window, 1: broad window fill, 2: backlight behind the picture,
// 3, 4: soft warm and daylight sources used when looking down at the table
constant Rect RECTS[5] = {
    { float3(-8.3, 1.5, -2.5), float3(0, 0, -0.4), float3(0, 0.45, 0), float3(34.0) },
    { float3(-13.0, 7.0, 7.0), float3(1.8, 0, 2.2), float3(-0.9, 2.6, 0.7), float3(2.4) },
    { float3(1.76, 4.48, -3.39), float3(-1.27, 0, 0), float3(0, 1.65, 0), float3(1.0, 0.50, 0.20) * 5.0 },
    { float3(8.0, 7.0, -4.0), float3(1.0, 0, 1.0), float3(0.7, -1.0, -0.7), float3(1.0, 0.55, 0.26) * 13.0 },
    { float3(-9.0, 8.0, -2.0), float3(0.3, 0, -1.3), float3(1.1, 1.2, 0.25), float3(7.0) },
};

// Soft accent light, the colour of the picture's backlight: a strip under the shelf, and a glow around the
// record on show (behind it and at the foot of its stand; looking down, along its four edges).
constant float3 ACCENT = float3(1.0, 0.50, 0.20);
constant Rect SHELF_STRIP = { float3(-3.68, 2.86, -3.22), float3(2.6, 0, 0), float3(0, 0, 0.04), ACCENT * 55.0 };
constant Rect BEHIND = { float3(-4.41, 1.6, 0.61), float3(-1.284, 0, 0.202), float3(0, 1.2, 0), ACCENT * 16.0 };
constant Rect FOOT = { float3(-4.265, 0.16, 1.515), float3(1.58, 0, -0.247), float3(0.0046, 0, 0.0296), ACCENT * 6.0 };
// Seen from above the cover lies flat: a strip just beyond each edge, facing the desk.
constant Rect HALO[4] = {
    { float3(-4.72, 0.05, -1.606), float3(1.596, 0, -0.112), float3(0.0028, 0, 0.0399), ACCENT * 6.0 },
    { float3(-4.48, 0.05, 1.706), float3(1.596, 0, -0.112), float3(0.0028, 0, 0.0399), ACCENT * 6.0 },
    { float3(-6.256, 0.05, -0.066), float3(0.0399, 0, -0.0028), float3(0.112, 0, 1.596), ACCENT * 6.0 },
    { float3(-2.944, 0.05, 0.166), float3(0.0399, 0, -0.0028), float3(0.112, 0, 1.596), ACCENT * 6.0 },
};

static uint pcg(thread uint &s) {
    s = s * 747796405u + 2891336453u;
    uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
    return (w >> 22u) ^ w;
}
static float rnd(thread uint &s) { return float(pcg(s) >> 8) * 0x1p-24; }

static void basis(float3 n, thread float3 &t, thread float3 &b) {
    float3 a = abs(n.x) > 0.9 ? float3(0, 1, 0) : float3(1, 0, 0);
    t = normalize(cross(a, n)); b = cross(n, t);
}
static float3 cosineDir(float3 n, thread uint &s) {
    float3 t, b; basis(n, t, b);
    float r = sqrt(rnd(s)), a = 2 * M_PI_F * rnd(s);
    return normalize(t * r * cos(a) + b * r * sin(a) + n * sqrt(max(0.0, 1 - r * r)));
}

// Anisotropic GGX in the local frame (z = normal).
static float D_ggx(float3 h, float ax, float ay) {
    float k = h.x * h.x / (ax * ax) + h.y * h.y / (ay * ay) + h.z * h.z;
    return 1 / (M_PI_F * ax * ay * k * k);
}
static float lambda_ggx(float3 v, float ax, float ay) {
    float k = (ax * ax * v.x * v.x + ay * ay * v.y * v.y) / max(v.z * v.z, 1e-6);
    return (sqrt(1 + k) - 1) / 2;
}
static float3 sampleVNDF(float3 v, float ax, float ay, thread uint &s) {
    float3 vh = normalize(float3(ax * v.x, ay * v.y, v.z));
    float l = vh.x * vh.x + vh.y * vh.y;
    float3 t1 = l > 0 ? float3(-vh.y, vh.x, 0) / sqrt(l) : float3(1, 0, 0);
    float3 t2 = cross(vh, t1);
    float r = sqrt(rnd(s)), a = 2 * M_PI_F * rnd(s);
    float p1 = r * cos(a), p2 = r * sin(a), k = 0.5 * (1 + vh.z);
    p2 = (1 - k) * sqrt(1 - p1 * p1) + k * p2;
    float3 nh = p1 * t1 + p2 * t2 + sqrt(max(0.0, 1 - p1 * p1 - p2 * p2)) * vh;
    return normalize(float3(ax * nh.x, ay * nh.y, max(1e-6, nh.z)));
}

struct Surf { float3 n, t, b, albedo; float ax, ay, metal; };

// f(wo, wi) * cos(wi)
static float3 brdf(Surf s, float3 wo, float3 wi) {
    float3 o = float3(dot(wo, s.t), dot(wo, s.b), dot(wo, s.n));
    float3 i = float3(dot(wi, s.t), dot(wi, s.b), dot(wi, s.n));
    if (i.z <= 0 || o.z <= 0) return 0;
    float3 h = normalize(o + i);
    float3 F0 = mix(float3(0.04), s.albedo, s.metal);
    float3 F = F0 + (1 - F0) * pow(1 - saturate(dot(o, h)), 5.0);
    float G = 1 / (1 + lambda_ggx(o, s.ax, s.ay) + lambda_ggx(i, s.ax, s.ay));
    float3 spec = F * D_ggx(h, s.ax, s.ay) * G / (4 * o.z);
    float3 diff = s.albedo * (1 - s.metal) * (1 - F) * i.z / M_PI_F;
    return spec + diff;
}

struct Scene {
    primitive_acceleration_structure accel;
    const device packed_float3 *nrm;
    const device packed_float2 *uv;
    const device uint *idx;
    const device uint *triMat;
    const device Mat *mats;
};

static intersection_result<triangle_data> trace(Scene sc, float3 o, float3 d, float tmax) {
    intersector<triangle_data> it;
    it.assume_geometry_type(geometry_type::triangle);
    ray r(o, d, 0.0008, tmax);
    return it.intersect(r, sc.accel);
}

// Transmission along a shadow ray: the lamp shade lets some light through.
static float visible(Scene sc, float3 o, float3 d, float dist) {
    float T = 1;
    for (int k = 0; k < 6; k++) {
        auto h = trace(sc, o, d, dist);
        if (h.type == intersection_type::none) return T;
        if (int(sc.mats[sc.triMat[h.primitive_id]].albedo.w) != SHADE) return 0;
        T *= 0.3;
        o += d * (h.distance + 0.002); dist -= h.distance + 0.002;
    }
    return T;
}

// One sample of a rectangular light's share at p. `weight` makes up for lights picked at random.
static float3 fromRect(Scene sc, Surf s, Rect l, float3 p, float3 wo, float3 thr, float weight, thread uint &seed) {
    float3 n = s.n;
    float3 q = l.c + l.u * (2 * rnd(seed) - 1) + l.v * (2 * rnd(seed) - 1);
    float3 ln = cross(l.u, l.v); float area = 4 * length(ln); ln = normalize(ln);
    float3 d = q - p; float dist = length(d); d /= dist;
    float c = dot(n, d), cl = -dot(ln, d);
    if (c <= 0 || cl <= 0) return 0;
    float3 f = brdf(s, wo, d);
    float3 add = thr * f * l.L * (weight * cl * area / (dist * dist)) * visible(sc, p + n * 0.002, d, dist - 0.01);
    return min(add, float3(thr.x < 0.99 ? 0.8 : 6.0));
}

// Next-event estimation. Adds into lamp / window / room.
static void direct(Scene sc, Surf s, float3 p, float3 wo, float3 thr, bool topView, bool shelf,
                   thread uint &seed, thread float3 *acc) {
    float3 n = s.n;
    // lamp bulb as a small sphere light
    if (!topView) {
        float z = 1 - 2 * rnd(seed), a = 2 * M_PI_F * rnd(seed), r = sqrt(1 - z * z);
        float3 q = LAMP + LAMP_R * float3(r * cos(a), z, r * sin(a));
        float3 d = q - p; float dist = length(d); d /= dist;
        float c = dot(n, d);
        if (c > 0) {
            float3 f = brdf(s, wo, d);
            float v = visible(sc, p + n * 0.002, d, dist);
            float3 add = thr * f * LAMP_POWER * v / (dist * dist);
            acc[0] += min(add, float3(thr.x < 0.99 ? 0.8 : 6.0));
        }
    }
    for (int i = 0; i < 5; i++) {
        if (topView ? i < 3 : i > 2) continue;
        acc[(i < 2 || i == 4) ? 1 : 0] += fromRect(sc, s, RECTS[i], p, wo, thr, 1, seed);
    }
    // The accents join the lamp's pass, so they follow its slider, like the picture's backlight.
    if (topView) {
        acc[0] += fromRect(sc, s, HALO[pcg(seed) & 3], p, wo, thr, 4, seed);
    } else {
        acc[0] += fromRect(sc, s, BEHIND, p, wo, thr, 1, seed);
        acc[0] += fromRect(sc, s, FOOT, p, wo, thr, 1, seed);
        if (shelf) acc[0] += fromRect(sc, s, SHELF_STRIP, p, wo, thr, 1, seed);
    }
}

static float3 texAt(texture2d<float> t, float2 uv) {
    constexpr sampler s(filter::linear, mip_filter::linear, address::repeat);
    return t.sample(s, uv, level(0.5)).rgb;
}

kernel void pathTrace(
    primitive_acceleration_structure accel [[buffer(0)]],
    const device packed_float3 *nrm [[buffer(1)]],
    const device packed_float2 *uvs [[buffer(2)]],
    const device uint *idx [[buffer(3)]],
    const device uint *triMat [[buffer(4)]],
    const device Mat *mats [[buffer(5)]],
    constant Uni &U [[buffer(6)]],
    texture2d<float, access::read_write> outLamp [[texture(0)]],
    texture2d<float, access::read_write> outWindow [[texture(1)]],
    texture2d<float, access::read_write> outRoom [[texture(2)]],
    texture2d<float, access::read_write> gAlbedo [[texture(3)]],
    texture2d<float, access::read_write> gNormal [[texture(4)]],
    texture2d<float> tTable [[texture(5)]],
    texture2d<float> tPlinth [[texture(6)]],
    texture2d<float> tWall [[texture(7)]],
    constant uint2 &tile [[buffer(7)]],
    uint2 local [[thread_position_in_grid]])
{
    uint2 gid = local + tile;
    Scene sc = { accel, nrm, uvs, idx, triMat, mats };
    bool topView = U.topView != 0;
    uint2 px = gid + uint2(U.originX, U.originY);
    uint seed = px.x * 1973u + px.y * 9277u + U.sample * 26699u + 1u;
    pcg(seed);

    float2 ref = (float2(px) + float2(rnd(seed), rnd(seed))) * U.lens.w;
    float3 o = U.camPos.xyz;
    float3 d = normalize(U.fwd.xyz + U.right.xyz * (ref.x - U.lens.y) / U.lens.x
                                   - U.up.xyz * (ref.y - U.lens.z) / U.lens.x);

    float3 acc[3] = { 0, 0, 0 };
    float3 thr = 1;
    bool specular = true;        // whether an emitter hit by this ray still needs counting
    int bounces = 0;

    for (int step = 0; step < 10 && bounces < 4; step++) {
        auto h = trace(sc, o, d, 200);
        if (h.type == intersection_type::none) {
            // The unseen rest of the room: a soft warm dome, brighter overhead.
            float up = saturate(d.y * 0.5 + 0.5);
            acc[2] += thr * mix(float3(0.09, 0.055, 0.035), float3(0.46, 0.36, 0.28), up);
            break;
        }
        uint tri = h.primitive_id;
        Mat m = mats[triMat[tri]];
        int type = int(m.albedo.w);
        float2 bc = h.triangle_barycentric_coord;
        uint i0 = idx[tri * 3], i1 = idx[tri * 3 + 1], i2 = idx[tri * 3 + 2];
        float3 n = normalize(float3(nrm[i0]) * (1 - bc.x - bc.y) + float3(nrm[i1]) * bc.x + float3(nrm[i2]) * bc.y);
        float3 p = o + d * h.distance;
        if (dot(n, d) > 0) n = -n;

        // The shade glows by itself, brightest low down and along the pleats, and is also an ordinary
        // surface, so it still shows by daylight with the lamp turned off.
        if (type == SHADE && specular) {
            float pleat = abs(sin(36 * atan2(p.z - LAMP.z, p.x - LAMP.x)));
            float height = saturate((p.y - 0.75) / 1.7), facing = saturate(-dot(d, n));
            float glow = (0.55 + 0.45 * pleat) * mix(1.0, 0.55, height) * (0.5 + 0.5 * facing);
            if (n.y > 0.9) glow = 0.42;                 // the flat top of the shade
            acc[0] += thr * float3(1.15, 0.33, 0.012) * glow;
        }

        Surf s;
        s.n = n;
        s.albedo = m.albedo.rgb;
        s.metal = m.p.y;
        float rough = m.p.x;
        float3 an = abs(float3(nrm[i0]));
        float2 planar = an.y > 0.6 ? p.xz : (an.z > an.x ? p.xy : p.zy);
        if (type == TABLE) {
            s.albedo = 0.2;               // neutral: the app colours the desk and the wall live
        } else if (type == PLINTH) {
            float3 g = texAt(tPlinth, planar.yx * 0.22);
            s.albedo *= g * g * 4.6;
        } else if (type == WALL) {
            s.albedo = 0.55;
        }
        basis(n, s.t, s.b);
        float aniso = m.p.z;
        if (type == VINYL && n.y > 0.7) {
            // Grooves run in circles: rough across them, smooth along them.
            float2 r = p.xz - U.record.xy;
            float rad = length(r);
            s.t = normalize(float3(-r.y, 0, r.x));
            s.b = cross(n, s.t);
            float band = 0.5 + 0.5 * sin(rad * 46.0) * sin(rad * 17.0 + 1.3);
            rough = 0.26 + 0.10 * band;
            s.albedo *= 0.8 + 0.5 * band;
            if (rad < 0.62 || rad > 1.47) { aniso = 0; rough = 0.2; }
        }
        float a = max(0.02, rough * rough);
        s.ax = a * (1 - 0.82 * aniso);
        s.ay = min(1.0, a * (1 + 3.0 * aniso));

        if (bounces == 0 && gNormal.read(gid).w == 0 && type != SHADE) {
            gAlbedo.write(float4(type == ART ? float3(0.8) : s.albedo + 0.04, 1), gid);
            gNormal.write(float4(n, h.distance), gid);
        }

        direct(sc, s, p, -d, thr, topView, U.record.z > 0.5, seed, acc);

        // Continue the path.
        float3 wo = -d;
        float3 lo = float3(dot(wo, s.t), dot(wo, s.b), dot(wo, s.n));
        if (lo.z <= 0) break;
        float pSpec = mix(clamp(0.5 - rough * 0.4, 0.12, 0.6), 1.0, s.metal);
        float3 wi;
        if (rnd(seed) < pSpec) {
            float3 hl = sampleVNDF(lo, s.ax, s.ay, seed);
            float3 li = reflect(-lo, hl);
            wi = s.t * li.x + s.b * li.y + s.n * li.z;
            specular = rough < 0.35;
        } else {
            wi = cosineDir(n, seed);
            specular = false;
        }
        float cw = dot(wi, n);
        if (cw <= 0) break;
        float3 li = float3(dot(wi, s.t), dot(wi, s.b), dot(wi, s.n));
        float3 hl = normalize(lo + li);
        float pdfS = D_ggx(hl, s.ax, s.ay) / (1 + lambda_ggx(lo, s.ax, s.ay)) / (4 * lo.z);
        float pdf = pSpec * pdfS + (1 - pSpec) * cw / M_PI_F;
        thr *= brdf(s, wo, wi) / max(pdf, 1e-5);
        thr = min(thr, float3(3));
        d = wi;
        o = p + n * 0.002;
        bounces++;

    }

    float4 l = outLamp.read(gid), w = outWindow.read(gid), r = outRoom.read(gid);
    if (U.sample == 0) { l = 0; w = 0; r = 0; }
    outLamp.write(l + float4(acc[0], 0), gid);
    outWindow.write(w + float4(acc[1], 0), gid);
    outRoom.write(r + float4(acc[2], 0), gid);
}

// Edge-avoiding à-trous filter on lighting (colour / albedo), guided by normal and depth.
kernel void denoise(
    texture2d<float> src [[texture(0)]],
    texture2d<float, access::write> dst [[texture(1)]],
    texture2d<float> gAlbedo [[texture(2)]],
    texture2d<float> gNormal [[texture(3)]],
    constant int &step [[buffer(0)]],
    constant float &spp [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]])
{
    float4 c = src.read(gid);
    float4 g = gNormal.read(gid);
    if (g.w == 0) { dst.write(c, gid); return; }
    float3 ca = c.rgb / spp / gAlbedo.read(gid).rgb;
    float lc = dot(ca, float3(0.33));
    float3 sum = 0; float wsum = 0;
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        int2 q = int2(gid) + int2(x, y) * step;
        if (q.x < 0 || q.y < 0 || q.x >= int(src.get_width()) || q.y >= int(src.get_height())) continue;
        float4 gq = gNormal.read(uint2(q));
        if (gq.w == 0) continue;
        float3 cq = src.read(uint2(q)).rgb / spp / gAlbedo.read(uint2(q)).rgb;
        float w = exp(-float(x * x + y * y) / 4.0)
                * pow(saturate(dot(g.xyz, gq.xyz)), 48.0)
                * exp(-abs(g.w - gq.w) * 14.0 / float(step))
                * exp(-abs(dot(cq, float3(0.33)) - lc) / (0.10 * lc + 0.012));
        sum += cq * w; wsum += w;
    }
    dst.write(float4(sum / max(wsum, 1e-5) * gAlbedo.read(gid).rgb * spp, c.w), gid);
}

// One clean primary ray per pixel: which artwork is visible there and where on it (rgb),
// and how much of the pixel stays when the background is hidden (a).
kernel void idPass(
    primitive_acceleration_structure accel [[buffer(0)]],
    const device packed_float3 *nrm [[buffer(1)]],
    const device packed_float2 *uvs [[buffer(2)]],
    const device uint *idx [[buffer(3)]],
    const device uint *triMat [[buffer(4)]],
    const device Mat *mats [[buffer(5)]],
    constant Uni &U [[buffer(6)]],
    texture2d<float, access::write> out [[texture(0)]],
    uint2 gid [[thread_position_in_grid]])
{
    Scene sc = { accel, nrm, uvs, idx, triMat, mats };
    uint2 px = gid + uint2(U.originX, U.originY);
    float2 ref = (float2(px) + 0.5) * U.lens.w;
    float3 o = U.camPos.xyz;
    float3 d = normalize(U.fwd.xyz + U.right.xyz * (ref.x - U.lens.y) / U.lens.x
                                   - U.up.xyz * (ref.y - U.lens.z) / U.lens.x);
    float4 result = float4(0);
    for (int k = 0; k < 4; k++) {
        auto h = trace(sc, o, d, 200);
        if (h.type == intersection_type::none) break;
        uint tri = h.primitive_id;
        Mat m = mats[triMat[tri]];
        if (m.p.w > 0) {
            float2 bc = h.triangle_barycentric_coord;
            float2 uv = float2(uvs[idx[tri * 3]]) * (1 - bc.x - bc.y)
                      + float2(uvs[idx[tri * 3 + 1]]) * bc.x + float2(uvs[idx[tri * 3 + 2]]) * bc.y;
            result = float4(uv, m.p.w * 4096.0 / 65535.0, 0);
        }
        if (m.q.y == 1) result.b = 15 * 4096.0 / 65535.0;   // moving tonearm: the app cuts it out by this
        if (m.q.x == 1) result.a = 1;
        if (m.q.x == 2) {
            // Contact shadow: how much of the sky the objects around hide from this bit of table.
            float3 p = o + d * h.distance + float3(0, 0.002, 0);
            uint seed = px.x * 1973u + px.y * 9277u + 7u;
            float hidden = 0;
            for (int i = 0; i < 48; i++) {
                auto sh = trace(sc, p, cosineDir(float3(0, 1, 0), seed), 2.2);
                if (sh.type != intersection_type::none && mats[triMat[sh.primitive_id]].q.x == 1)
                    hidden += 1 - sh.distance / 2.2;
            }
            result.a = min(0.75, 1.3 * hidden / 48);
        }
        break;
    }
    // How much of the pixel is desk (8) or wall (9), and where on it, so the app can colour exactly that.
    if (result.b == 0) {
        float hits = 0, which = 0;
        float2 where = 0;
        for (int i = 0; i < 16; i++) {
            float2 at = (float2(px) + (float2(i % 4, i / 4) + 0.5) / 4) * U.lens.w;
            float3 from = U.camPos.xyz;
            float3 dir = normalize(U.fwd.xyz + U.right.xyz * (at.x - U.lens.y) / U.lens.x
                                             - U.up.xyz * (at.y - U.lens.z) / U.lens.x);
            for (int k = 0; k < 4; k++) {
                auto h = trace(sc, from, dir, 200);
                if (h.type == intersection_type::none) break;
                int type = int(mats[triMat[h.primitive_id]].albedo.w);
                if (type == TABLE || type == WALL) {
                    float3 q = from + dir * h.distance;
                    hits += 1;
                    which = type == TABLE ? 8 : 9;
                    where = type == TABLE ? float2((q.x + 24) / 48, (q.z + 12) / 32)
                                          : float2((q.x + 24) / 48, (q.y + 2) / 24);
                }
                break;
            }
        }
        if (hits > 0) result = float4(where, (which * 4096 + hits / 16 * 4095) / 65535.0, result.a);
    }
    out.write(result, gid);
}
