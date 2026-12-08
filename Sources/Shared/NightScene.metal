#include <metal_stdlib>
using namespace metal;

// All distances are measured in display heights. The scene therefore keeps
// its proportions on portrait, ultrawide, Retina, and external displays.
struct NightUniforms {
    float2 resolution;
    float time;
    uint scene;
    float speed;
    float starDensity;
    float exposure;
    uint meteors;
    float aurora;
    float reserved0;
    float reserved1;
    float reserved2;
};

struct NightVertexOut {
    float4 position [[position]];
};

vertex NightVertexOut nightVertex(uint id [[vertex_id]]) {
    float2 v = float2((id << 1) & 2, id & 2);
    NightVertexOut out;
    out.position = float4(v * 2.0 - 1.0, 0.0, 1.0);
    return out;
}

static float hash11(float p) {
    p = fract(p * 0.1031);
    p *= p + 33.33;
    return fract(p * (p + p));
}

static float hash21(float2 p) {
    float3 q = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973));
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

static float2 hash22(float2 p) {
    float3 q = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973));
    q += dot(q, q.yzx + 33.33);
    return fract((q.xx + q.yz) * q.zy);
}

static float noise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash21(i), hash21(i + float2(1, 0)), f.x),
               mix(hash21(i + float2(0, 1)), hash21(i + 1.0), f.x), f.y);
}

static float fbm(float2 p) {
    float n = 0.0, a = 0.5;
    for (int i = 0; i < 4; ++i) {
        n += a * noise(p);
        p = float2(1.63 * p.x - 1.18 * p.y, 1.18 * p.x + 1.63 * p.y) + 13.2;
        a *= 0.5;
    }
    return n;
}

static float peak(float x, float center, float height, float width) {
    return height * max(0.0, 1.0 - abs(x - center) / width);
}

static float alpineRidge(float x, float layer) {
    float z = x + layer * 0.087;
    float r = max(max(peak(z, -0.57, 0.22, 0.36), peak(z, -0.24, 0.16, 0.20)),
                  max(peak(z, 0.12, 0.25, 0.31), peak(z, 0.50, 0.17, 0.27)));
    r = max(r, max(peak(z, -0.43, 0.181, 0.21), peak(z, 0.238, 0.202, 0.20)));
    r = max(r, max(peak(z, -0.12, 0.105, 0.14), peak(z, 0.65, 0.191, 0.25)));
    r = max(r, max(peak(z, -1.02, 0.29, 0.48), peak(z, 1.0, 0.28, 0.47)));
    r += (noise(float2(x * 23.0, 2.8 + layer)) - 0.5) * 0.027;
    r += (noise(float2(x * 75.0, 6.2 + layer)) - 0.5) * 0.017;
    r += (noise(float2(x * 231.0, 13.6 + layer)) - 0.5) * 0.006;
    r += (noise(float2(x * 587.0, 35.6 + layer)) - 0.5) * 0.0025;
    return 0.285 + r * (1.0 - layer * 0.17);
}

static float3 starField(float2 p, float t, float scale, float density, float pixel,
                        float seed, float galaxy) {
    float2 cell = floor(p * scale), local = fract(p * scale);
    float2 random = hash22(cell + seed);
    float existence = hash21(cell + seed + 71.3);
    float threshold = 0.962 - density * 0.024 - galaxy * 0.025;
    if (existence < threshold) return 0.0;
    float2 offset = (local - (0.19 + 0.62 * random)) / scale;
    float radius = pixel * (0.50 + pow(random.x, 9.0) * 1.4);
    float core = exp(-dot(offset, offset) / (radius * radius));
    float twinkle = 0.78 + 0.22 * sin(t * (0.45 + random.y) + random.x * 61.0);
    float3 temperature = mix(float3(0.60, 0.76, 1.0), float3(1.0, 0.83, 0.58), random.y);
    float bright = 0.42 + pow(random.x, 5.0) * 1.4;
    if (random.x > 0.982 && scale < 180.0) {
        float2 a = abs(offset);
        float cross = exp(-a.x / (pixel * 0.45) - a.y / (pixel * 3.2))
                    + exp(-a.y / (pixel * 0.45) - a.x / (pixel * 3.2));
        core += cross * 0.14;
    }
    return temperature * core * twinkle * bright;
}

static float3 moon(float2 p, float aspect, float pixel, uint scene) {
    float2 center = float2(aspect * 0.295, scene == 1 ? 0.765 : 0.778);
    float radius = scene == 2 ? 0.037 : 0.031;
    float2 q = (p - center) / radius;
    float d = length(q);
    float3 result = float3(0.30, 0.42, 0.66) * exp(-d * 1.1) * 0.030;
    result += float3(0.35, 0.48, 0.74) * exp(-d * 0.22) * 0.010;
    if (d < 1.0 + pixel / radius) {
        float z = sqrt(max(0.0, 1.0 - d * d));
        float lit = smoothstep(-0.06, 0.12, dot(float3(q, z), normalize(float3(-0.57, 0.20, 0.80))));
        float texture = fbm(q * 9.0 + 7.2);
        float maria = smoothstep(0.33, 0.66, fbm(q * 3.6 + 17.0));
        float craters = noise(q * 48.0);
        float surface = (0.76 + texture * 0.24 - maria * 0.20 - craters * 0.045);
        float edge = 1.0 - smoothstep(1.0 - pixel / radius, 1.0 + pixel / radius, d);
        float limb = 0.68 + 0.32 * pow(z, 0.35);
        result += mix(float3(0.023, 0.037, 0.062), float3(0.94, 0.94, 0.85) * surface * limb, lit) * edge;
    }
    return result;
}

static float3 auroraLight(float2 p, float t, float strength) {
    // Two softly folded curtains; the narrow vertical texture moves independently
    // of the large folds, as it does in a real auroral arc.
    float3 color = 0.0;
    float horizonFade = smoothstep(0.36, 0.57, p.y);
    float edgeFade = smoothstep(1.10, 0.83, p.y);
    for (int i = 0; i < 2; ++i) {
        float phase = float(i) * 4.0;
        float x = p.x + t * (i == 0 ? 0.008 : -0.005);
        float fold = sin(x * 5.0 + phase + t * 0.035) * 0.042
                   + sin(x * 10.5 + phase * 0.7 - t * 0.047) * 0.025
                   + sin(x * 21.0 + phase - t * 0.06) * 0.010;
        float base = 0.63 + float(i) * 0.15 + fold;
        float h = p.y - base;
        float ribbon = exp(-abs(h) * (h < 0.0 ? 72.0 : 11.0));
        float rays = 0.52 + 0.48 * noise(float2(x * 170.0 + t * 0.11, 1.8 + phase));
        rays *= 0.75 + 0.25 * sin(x * 390.0 + t * 0.13 + h * 4.0);
        float gaps = 0.4 + 0.6 * noise(float2(x * 5.0 - t * 0.025, phase));
        float3 tint = mix(float3(0.075, 0.78, 0.43), float3(0.43, 0.19, 0.78), smoothstep(0.03, 0.23, h));
        float sharpHem = exp(-abs(h) * 200.0) * 0.16;
        color += tint * (ribbon * rays * gaps * 0.31 + sharpHem * gaps) * (i == 0 ? 1.0 : 0.56);
    }
    return color * strength * horizonFade * edgeFade;
}

static float3 shootingStar(float2 p, float t, float aspect) {
    float interval = 14.0;
    float event = floor(t / interval);
    float age = fmod(t, interval);
    if (age > 1.65) return 0.0;
    float random = hash11(event + 93.4);
    float2 start = float2((random - 0.5) * aspect * 0.80, 0.88 + hash11(event + 12.0) * 0.1);
    float2 direction = normalize(float2(-0.81, -0.48));
    float2 head = start + direction * age * 0.31;
    float2 q = p - head;
    float along = dot(q, -direction);
    float across = abs(q.x * direction.y - q.y * direction.x);
    float trail = exp(-across * 6000.0) * exp(-max(along, 0.0) * 15.0)
                * smoothstep(-0.003, 0.003, along) * smoothstep(0.22, 0.12, along);
    float envelope = smoothstep(0.0, 0.16, age) * smoothstep(1.65, 0.9, age);
    return float3(0.70, 0.86, 1.0) * trail * envelope * 0.65;
}

static float3 skyColor(float2 p, float aspect, float t, constant NightUniforms &u) {
    float altitude = smoothstep(0.26, 1.05, p.y);
    float3 low = u.scene == 1 ? float3(0.084, 0.046, 0.069) : float3(0.026, 0.062, 0.104);
    float3 high = u.scene == 1 ? float3(0.009, 0.014, 0.047) : float3(0.006, 0.016, 0.046);
    float3 col = mix(low, high, pow(altitude, 0.60));
    float glow = exp(-pow((p.x + aspect * 0.34) * 1.8, 2.0) - pow((p.y - 0.34) * 6.0, 2.0));
    col += (u.scene == 1 ? float3(0.070, 0.027, 0.009) : float3(0.010, 0.035, 0.045)) * glow;

    // The star cloud is deliberately irregular, with cool dust lanes and warm
    // core knots, instead of a uniform airbrushed stripe.
    float2 gal = float2(p.x, p.y - 0.75 - p.x * 0.55);
    float cloud = fbm(float2(gal.x * 3.8, gal.y * 8.0) + float2(14.0, 3.0));
    float band = exp(-pow(gal.y / (0.075 + cloud * 0.10), 2.0));
    float knots = fbm(float2(gal.x * 15.0, gal.y * 23.0) + 4.0);
    float dust = smoothstep(0.36, 0.68, fbm(float2(gal.x * 31.0, gal.y * 49.0) + 28.0));
    float galaxy = band * (0.22 + knots) * (1.0 - dust * 0.68);
    col += mix(float3(0.083, 0.086, 0.153), float3(0.17, 0.135, 0.15), knots) * galaxy * 0.44;
    col += float3(0.041, 0.025, 0.066) * band * cloud * 0.17;

    float pixel = 1.0 / max(u.resolution.y, 1.0);
    // Slow sidereal travel is kept small so foreground compositions stay restful.
    float2 starsP = p + float2(t * 0.00012, t * 0.000025);
    float3 stars = starField(starsP, t, 92.0, u.starDensity, pixel, 12.1, band);
    stars += starField(starsP, t, 181.0, u.starDensity, pixel * 0.70, 51.6, band) * 0.68;
    stars += starField(starsP, t, 359.0, u.starDensity, pixel * 0.48, 23.8, band) * 0.34;
    col += stars * smoothstep(0.28, 0.58, p.y);
    if (u.scene == 0 && u.aurora > 0.001) col += auroraLight(p, t, u.aurora);

    // Very thin moving cirrus passes over the stars in broad, transparent wisps.
    float wisps = fbm(float2(p.x * 3.1 + t * 0.002, p.y * 19.0 + t * 0.0008) + 16.0);
    float cloudMask = smoothstep(0.55, 0.83, wisps) * 0.18 * smoothstep(0.34, 0.55, p.y);
    col = col * (1.0 - cloudMask * 1.8) + float3(0.14, 0.17, 0.23) * cloudMask;
    col += moon(p, aspect, pixel, u.scene);
    if (u.meteors != 0) col += shootingStar(p, t + 8.0, aspect);
    return col;
}

static float3 alpineEnvironment(float2 p, float aspect, float t, constant NightUniforms &u) {
    float ridge = alpineRidge(p.x, 0.0);
    if (p.y >= ridge) return skyColor(p, aspect, t, u);
    float distanceBelow = ridge - p.y;
    float warp = fbm(p * float2(21.0, 14.0) + 8.0);
    float2 rockUV = float2(p.x * 74.0 + p.y * 37.0 + warp * 4.0, p.y * 31.0);
    float facets = fbm(rockUV);
    float gullies = abs(fbm(rockUV * float2(1.3, 0.48) + 61.0) * 2.0 - 1.0);
    float grain = noise(p * float2(1191.0, 857.0));
    float slope = (alpineRidge(p.x + 0.025, 0.0) - alpineRidge(p.x - 0.025, 0.0)) * 20.0;
    float faceLight = clamp(0.58 - slope * 0.23 + (facets - 0.5) * 0.55, 0.17, 1.0);
    float3 rock = mix(float3(0.026, 0.042, 0.064), float3(0.011, 0.023, 0.041), smoothstep(0.0, 0.18, distanceBelow));
    rock *= 0.65 + faceLight * 0.85;
    rock += float3(0.011, 0.018, 0.024) * (facets + grain * 0.08);
    float snowline = 0.368 + warp * 0.09 + (facets - 0.5) * 0.022;
    float snow = smoothstep(snowline - 0.012, snowline + 0.006, p.y)
               * (1.0 - smoothstep(0.020, 0.115, distanceBelow));
    // Snow clings to shallow ledges and splits into narrow, branching couloirs.
    snow *= smoothstep(0.025, 0.29, gullies + distanceBelow * 0.6);
    float3 snowColor = mix(float3(0.049, 0.080, 0.120), float3(0.156, 0.207, 0.258), faceLight);
    snowColor *= 0.75 + facets * 0.35 + grain * 0.045;
    rock = mix(rock, snowColor, snow * 0.91);
    // A second range gives atmospheric depth beneath the snow peaks.
    float nearRidge = 0.282 + 0.065 * noise(float2(p.x * 4.7 + 21.0, 7.0))
                    + 0.020 * noise(float2(p.x * 31.0, 2.0));
    if (p.y < nearRidge) {
        float forestTexture = noise(float2(p.x * 471.0 + p.y * 23.0, p.y * 271.0));
        rock = float3(0.009, 0.025, 0.036) + float3(0.002, 0.004, 0.005) * forestTexture;
        rock += float3(0.007, 0.014, 0.019) * exp(-(nearRidge - p.y) * 45.0);
    }
    return rock;
}

static float pine(float2 p, float base, float density, float seed, float maxHeight) {
    float id = floor(p.x * density);
    float r = hash11(id + seed);
    float center = (id + 0.3 + r * 0.4) / density;
    float h = maxHeight * (0.45 + 0.55 * hash11(id + seed + 53.0));
    float y = (p.y - base) / h;
    if (y < 0.0) return 1.0;
    if (y > 1.0) return 0.0;
    float branches = 0.63 + 0.37 * pow(fract(y * 9.0), 0.55);
    float width = (1.0 - y) * h * 0.25 * branches;
    float trunk = h * 0.009 * (1.0 - y);
    return 1.0 - smoothstep(max(width, trunk), max(width, trunk) + 0.00065, abs(p.x - center));
}

static float3 alpineScene(float2 p, float aspect, float t, constant NightUniforms &u) {
    const float waterline = 0.279;
    float3 col;
    if (p.y >= waterline) {
        col = alpineEnvironment(p, aspect, t, u);
    } else {
        float depth = (waterline - p.y) / waterline;
        float ripple = sin(p.y * 183.0 - t * 1.18 + sin(p.x * 12.0 + t * 0.07) * 2.0);
        float small = sin(p.y * 517.0 + p.x * 31.0 + t * 0.83);
        float chop = noise(float2(p.x * 58.0 + t * 0.015, p.y * 391.0 - t * 0.26));
        float slow = sin(p.y * 74.0 + p.x * 17.0 - t * 0.41);
        float2 reflected = float2(p.x + (ripple + small * 0.35 + (chop - 0.5)) * (0.001 + depth * 0.011),
                                  waterline * 2.0 - p.y + (ripple * 0.007 + slow * 0.012 + (chop - 0.5) * 0.014) * depth);
        col = alpineEnvironment(reflected, aspect, t, u) * mix(0.65, 0.31, depth);
        col += float3(0.004, 0.014, 0.021) * (0.5 + depth * 0.5);
        float wave = pow(max(0.0, sin(p.y * 792.0 + sin(p.x * 36.0 + t * 0.16) * 2.0 - t * 1.35)), 18.0);
        wave *= smoothstep(0.24, 0.80, chop);
        float glimmer = exp(-pow((p.x - aspect * 0.295) / (0.027 + depth * 0.125), 2.0));
        col += float3(0.28, 0.36, 0.42) * wave * glimmer * (0.13 + 0.25 * depth);
        col += float3(0.015, 0.038, 0.052) * pow(max(ripple, 0.0), 16.0) * depth * (0.12 + chop * 0.25);
    }
    // Near banks frame an open path through the lake. Trees have layered branch
    // silhouettes and deliberately irregular heights, down to subpixel needles.
    float side = abs(p.x) / max(aspect * 0.5, 0.01);
    float bank = 0.015 + pow(saturate((side - 0.38) / 0.62), 2.0) * 0.235;
    bank += noise(float2(p.x * 24.0, 2.0)) * 0.009;
    float forestZone = smoothstep(0.37, 0.63, side);
    if (forestZone > 0.001) {
        float back = pine(p, bank + 0.007, 48.0, 13.0, 0.078 * forestZone);
        col = mix(col, float3(0.007, 0.020, 0.025), back * forestZone);
        float front = pine(p, bank, 27.0, 58.0, 0.145 * forestZone);
        col = mix(col, float3(0.0035, 0.010, 0.014), front * forestZone);
    }
    if (p.y < bank) col = float3(0.0025, 0.007, 0.010);
    return col;
}

static float3 desertScene(float2 p, float aspect, float t, constant NightUniforms &u) {
    float3 col = skyColor(p, aspect, t, u);
    float distant = 0.264 + sin(p.x * 5.1 + 1.3) * 0.030 + sin(p.x * 11.0) * 0.009;
    if (p.y < distant) {
        float depth = distant - p.y;
        col = mix(float3(0.044, 0.037, 0.063), float3(0.065, 0.057, 0.080), exp(-depth * 32.0));
    }
    float far = 0.231 + 0.045 * sin(p.x * 4.5 + 2.1) + 0.018 * cos(p.x * 8.7);
    if (p.y < far) {
        float depth = far - p.y;
        float slope = 0.045 * 4.5 * cos(p.x * 4.5 + 2.1) - 0.018 * 8.7 * sin(p.x * 8.7);
        float lit = smoothstep(0.2, -0.2, slope);
        col = mix(float3(0.037, 0.031, 0.051), float3(0.10, 0.069, 0.081), lit * exp(-depth * 12.0));
    }
    float middle = 0.191 + 0.069 * sin(p.x * 3.7 - 0.6) + 0.017 * sin(p.x * 8.2);
    if (p.y < middle) {
        float ridgeDistance = middle - p.y;
        float slope = 0.069 * 3.7 * cos(p.x * 3.7 - 0.6) + 0.017 * 8.2 * cos(p.x * 8.2);
        float light = exp(-ridgeDistance * 11.0) * (0.48 + 0.52 * smoothstep(0.3, -0.3, slope));
        col = mix(float3(0.029, 0.022, 0.039), float3(0.127, 0.087, 0.092), light * 0.87);
        float warp = noise(p * float2(9.0, 21.0)) * 8.0;
        float wind = sin(p.x * 90.0 + p.y * 630.0 + sin(p.x * 12.0) * 3.0 + warp);
        float grain = noise(p * float2(1721.0, 1173.0));
        col += float3(0.009, 0.006, 0.008) * wind * smoothstep(0.0, 0.02, ridgeDistance);
        col += float3(0.006, 0.005, 0.006) * (grain - 0.5);
        col += float3(0.09, 0.060, 0.061) * exp(-ridgeDistance * 350.0) * 0.3;
    }
    float front = 0.071 + 0.088 * cos(p.x * 3.0 + 0.8) + 0.026 * sin(p.x * 7.1 + 1.4);
    if (p.y < front) {
        float dist = front - p.y;
        float rim = exp(-dist * 130.0);
        float slope = -0.088 * 3.0 * sin(p.x * 3.0 + 0.8) + 0.026 * 7.1 * cos(p.x * 7.1 + 1.4);
        float moonlight = smoothstep(0.32, -0.32, slope) * exp(-dist * 7.0);
        col = mix(float3(0.017, 0.013, 0.025), float3(0.065, 0.040, 0.047), moonlight);
        col += float3(0.11, 0.07, 0.068) * rim * 0.48;
        float ripples = sin(p.y * 820.0 + sin(p.x * 4.0) * 25.0 + p.x * 95.0 + noise(p * 23.0) * 6.0);
        float grain = noise(p * float2(1821.0, 1591.0));
        col += float3(0.005, 0.003, 0.005) * ripples * smoothstep(0.015, 0.10, dist);
        col += float3(0.005, 0.004, 0.005) * (grain - 0.5);
    }
    // A drifting, almost transparent veil of windblown sand at the dune crests.
    float haze = exp(-abs(p.y - middle) * 100.0) * noise(float2(p.x * 23.0 - t * 0.06, p.y * 110.0));
    col += float3(0.060, 0.045, 0.052) * haze * 0.18;
    return col;
}

static float3 coastScene(float2 p, float aspect, float t, constant NightUniforms &u) {
    const float horizon = 0.307;
    float3 col;
    if (p.y >= horizon) col = skyColor(p, aspect, t, u);
    else {
        float depth = (horizon - p.y) / horizon;
        float w = sin(p.y * 267.0 + sin(p.x * 22.0 + t * 0.09) * 1.7 - t * 1.04);
        float chop = noise(float2(p.x * 74.0 + t * 0.02, p.y * 519.0 - t * 0.28));
        float2 reflected = float2(p.x + w * depth * 0.013, horizon * 2.0 - p.y + (chop - 0.5) * depth * 0.018);
        col = skyColor(reflected, aspect, t, u) * mix(0.54, 0.20, depth);
        col += float3(0.003, 0.015, 0.024);
        float silver = exp(-pow((p.x - aspect * 0.295) / (0.018 + depth * 0.18), 2.0));
        float crests = pow(max(0.0, sin(p.y * 791.0 + sin(p.x * 46.0 + t * 0.1) * 2.8 - t * 1.6)), 16.0);
        crests *= smoothstep(0.20, 0.76, chop);
        col += float3(0.24, 0.34, 0.42) * crests * silver * (0.12 + depth * 0.32);
        float surfPhase = p.y * 82.0 + p.x * 9.0 + sin(p.x * 7.0) * 1.7 - t * 0.20;
        float swell = pow(max(0.0, sin(surfPhase)), 28.0) * depth;
        col += float3(0.030, 0.072, 0.091) * swell * (0.15 + 0.85 * noise(float2(p.x * 48.0, p.y * 460.0 + t * 0.1)));
        col += float3(0.008, 0.023, 0.032) * (chop - 0.5) * depth;
    }
    // Two headlands and a low sea stack: the coast remains open beneath the moon.
    float left = 0.165 + smoothstep(-0.05, -aspect * 0.46, p.x) * 0.25;
    left *= smoothstep(-aspect * 0.13, -aspect * 0.235, p.x);
    left += (noise(float2(p.x * 42.0, 3.0)) - 0.5) * 0.016;
    left += (noise(float2(p.x * 141.0, 31.0)) - 0.5) * 0.005;
    if (p.x < -aspect * 0.13 && p.y < left) {
        float warp = noise(p * float2(14.0, 18.0));
        float cliff = fbm(float2(p.x * 97.0 + p.y * 27.0 + warp * 4.0, p.y * 48.0));
        float cracks = smoothstep(0.08, 0.0, abs(fbm(p * float2(63.0, 137.0)) - 0.43));
        float strata = noise(float2(p.x * 37.0 + p.y * 7.0, p.y * 217.0));
        col = float3(0.006, 0.014, 0.023) + float3(0.023, 0.033, 0.040) * cliff * (0.65 + strata * 0.35);
        col *= 1.0 - cracks * 0.3;
        float edge = exp(-abs(p.y - left) * 180.0);
        col += float3(0.012, 0.032, 0.033) * edge;
    }
    float right = 0.015 + pow(saturate((p.x / aspect - 0.16) * 3.0), 1.7) * 0.28;
    right += noise(float2(p.x * 35.0, 24.0)) * 0.020;
    right += noise(float2(p.x * 117.0, 11.0)) * 0.005;
    if (p.x > aspect * 0.10 && p.y < right) {
        float rock = fbm(p * float2(159.0, 131.0) + 16.0);
        col = float3(0.003, 0.009, 0.014) + float3(0.004, 0.008, 0.009) * rock;
    } else if (p.x > aspect * 0.10 && p.y < horizon) {
        float shore = p.y - right;
        float surf = sin(shore * 410.0 - t * 0.48 + noise(p * 71.0) * 3.0);
        float foam = pow(max(0.0, surf), 9.0) * exp(-shore * 50.0);
        col += float3(0.05, 0.12, 0.14) * foam * (0.35 + noise(p * 537.0) * 0.65);
    }
    float stackX = p.x + aspect * 0.045;
    float stackWidth = 0.014 + (0.265 - p.y) * 0.14;
    float top = 0.276 + noise(float2(p.x * 130.0, 11.0)) * 0.008;
    if (abs(stackX) < stackWidth && p.y < top && p.y > 0.227) col = float3(0.012, 0.026, 0.038);
    return col;
}

// An original drawing in the spirit of the Macintosh After Dark Starry Night
// module: black city silhouettes, individual gold windows, and gray pinpoints.
// Its deliberately discrete pixels and accumulating lights are independent of
// the modern landscapes above. No original artwork or executable is bundled.
static float4 legacyBuilding(float2 pixel, float2 canvas, float cycle,
                             float progress, float t, uint layer) {
    float cellWidth = max(9.0, floor(canvas.y * (layer == 0 ? 0.067 : 0.092)));
    float offset = layer == 0 ? 0.0 : cellWidth * 0.43;
    float building = floor((pixel.x + offset) / cellWidth);
    float seed = cycle * 417.0 + float(layer) * 153.0;
    float r = hash11(building + seed + 19.7);
    float width = floor(cellWidth * (0.78 + r * 0.20));
    float left = floor((cellWidth - width) * hash11(building + seed + 76.0));
    float x = pixel.x + offset - building * cellWidth - left;
    float height = floor(canvas.y * (layer == 0 ? 0.13 + 0.255 * hash11(building + seed + 93.8)
                                                           : 0.045 + 0.13 * hash11(building + seed + 58.3)));
    // A few setback roofs interrupt the simple rectangular city blocks.
    float setback = hash11(building + seed + 34.0) > 0.82 ? floor(width * 0.18) : 0.0;
    float roof = pixel.y > height - floor(canvas.y * 0.028) ? setback : 0.0;
    if (x < roof || x >= width - roof || pixel.y >= height) return float4(0.0);

    float3 color = 0.0;
    float windowX = max(2.0, floor(canvas.y / 124.0 + 0.5));
    float windowY = max(2.0, floor(canvas.y / 103.0 + 0.5));
    float inset = max(2.0, floor(canvas.y / 200.0));
    float2 windows = pixel - float2(building * cellWidth + left - offset + inset, inset);
    float2 grid = floor(windows / float2(windowX, windowY));
    float2 inWindow = windows - grid * float2(windowX, windowY);
    float windowWidth = max(1.0, floor(windowX * 0.58));
    bool windowPixel = inWindow.x < windowWidth && inWindow.y == 0.0;
    if (windowPixel && x >= inset && x < width - inset && pixel.y > inset && pixel.y < height - inset) {
        float2 address = grid + float2(building * 29.1, seed);
        float occupied = hash21(address + 48.1);
        float birth = hash21(address + 17.3);
        if (occupied < 0.68 && birth < progress) {
            // The completed skyline stays alive through occasional discrete
            // window changes. Most lights remain steady, as on a distant city.
            bool on = occupied > 0.018 || hash21(address + floor(t / 4.0)) > 0.32;
            if (on) {
                float brightness = 0.38 + hash21(address + 81.0) * 0.58;
                color = float3(0.95, 0.79, 0.006) * brightness;
            }
        }
    }
    return float4(color, 1.0);
}

static float3 legacyNight(float2 displayPixel, float t, constant NightUniforms &u) {
    // Four physical pixels on a typical Retina panel become one classic pixel;
    // integer scaling avoids blur, uneven dot widths, and resampling artifacts.
    float scale = max(1.0, floor(u.resolution.y / 480.0));
    float2 canvas = floor(u.resolution / scale);
    float2 pixel = floor(float2(displayPixel.x, u.resolution.y - displayPixel.y) / scale);

    // The source references establish gradual accumulation over several minutes.
    // The exact original timing is not documented: this recreation builds for
    // 150 seconds, holds for 55, then clears pinpoints over 15 seconds and reseeds.
    // A small initial head start makes a newly selected preview recognizable.
    float clock = max(0.0, t) + 18.0;
    float cycle = floor(clock / 220.0);
    float stage = fmod(clock, 220.0);
    float progress = stage <= 150.0 ? stage / 150.0
                   : stage <= 205.0 ? 1.0 : (220.0 - stage) / 15.0;
    float3 color = 0.0;

    float cellSize = max(3.0, floor(canvas.y / 70.0));
    float2 starCell = floor(pixel / cellSize);
    float2 local = pixel - starCell * cellSize;
    float2 random = hash22(starCell + cycle * 311.0 + 5.7);
    float2 location = min(floor(random * cellSize), cellSize - 1.0);
    float chance = 0.24 * mix(0.50, 1.50, clamp(u.starDensity, 0.0, 1.0));
    float exists = hash21(starCell + cycle * 311.0 + 71.0);
    float birth = hash21(starCell + cycle * 311.0 + 23.0);
    if (all(local == location) && exists < chance && birth < progress && pixel.y > canvas.y * 0.055) {
        float intensity = 0.11 + pow(hash21(starCell + 89.0), 1.7) * 0.57;
        bool on = exists > 0.008 || hash21(starCell + floor(t / 5.0)) > 0.22;
        if (on) color = float3(intensity);
    }

    // Black silhouettes occlude the star field even before their windows light.
    float4 back = legacyBuilding(pixel, canvas, cycle, progress, t, 0);
    if (back.a > 0.5) color = back.rgb;
    float4 front = legacyBuilding(pixel, canvas, cycle, progress, t, 1);
    if (front.a > 0.5) color = front.rgb;
    return color;
}

#include "ModernCity.metalinc"
#include "Starship.metalinc"
#include "PrancingPony.metalinc"
#include "Narnia.metalinc"
#include "BackToTheFuture.metalinc"
#include "DisplayCare.metalinc"

// A specialized pipeline lets Metal remove unrelated scene branches and their
// register requirements. Unspecified constants retain the general renderer.
constant uint specializedScene [[function_constant(0)]];
constant bool omitComplexScenes [[function_constant(1)]];

fragment float4 nightFragment(NightVertexOut in [[stage_in]], constant NightUniforms &u [[buffer(0)]],
                             texture2d<float> registryAtlas [[texture(0)]],
                             texture2d<float> ponySignAtlas [[texture(1)]],
                             texture2d<float> ponyMaterials [[texture(2)]],
                             texture2d<float> narniaTrees [[texture(3)]],
                             texture2d<float> hillValleyMaterials [[texture(4)]], sampler registrySampler [[sampler(0)]]) {
    float aspect = u.resolution.x / max(u.resolution.y, 1.0);
    uint careFlags = uint(max(0.0, u.reserved1));
    bool careEnabled = (careFlags & 1u) != 0u;
    bool careRotate = u.reserved2 > 0.5;
    float careTime = max(0.0, u.reserved0);
    // A fully dark output skips all scene/rain/material work.
    if (careEnabled && careGain(careTime, careFlags, careRotate) <= 0.0) return float4(0, 0, 0, 1);
    float2 p = float2((in.position.x - u.resolution.x * 0.5) / max(u.resolution.y, 1.0),
                      1.0 - in.position.y / max(u.resolution.y, 1.0));
    if (careEnabled) p = careCoordinates(p, aspect, careTime);
    float t = u.time * clamp(u.speed, 0.05, 4.0);
    uint scene = is_function_constant_defined(specializedScene) ? specializedScene : u.scene;
    bool complexScenes = is_function_constant_defined(omitComplexScenes) ? !omitComplexScenes : true;
    if (scene == 3) {
        // Preserve the original black field and crisp, unglowing palette.
        float2 pixel = in.position.xy;
        if (careEnabled) pixel += round(careOffset(careTime, aspect) * u.resolution.y) * float2(1, -1);
        float3 legacy = clamp(legacyNight(pixel, t, u) * max(u.exposure, 0.15), 0.0, 1.0);
        return float4(careOutput(legacy, careTime, careFlags, careRotate), 1.0);
    }
    float3 col;
    if (scene == 1) col = desertScene(p, aspect, t, u);
    else if (scene == 2) col = coastScene(p, aspect, t, u);
    else if (scene == 4) col = modernCityScene(p, aspect, t, u);
    else if (scene == 5) col = starshipScene(p, aspect, t, u, registryAtlas, registrySampler);
    else if (complexScenes && scene == 6) col = prancingPonyScene(p, aspect, t, u, ponySignAtlas, ponyMaterials, registrySampler);
    else if (complexScenes && scene == 7) col = narniaScene(p, aspect, t, u, narniaTrees, registrySampler);
    else if (complexScenes && scene == 8) col = backToTheFutureScene(p, aspect, t, u, hillValleyMaterials, registrySampler);
    else col = alpineScene(p, aspect, t, u);

    // Gentle lens falloff, filmic highlights, and a final display transform.
    float2 v = float2(p.x / max(aspect, 0.01), p.y - 0.51);
    col *= 1.0 - 0.28 * dot(v, v);
    col *= max(u.exposure, 0.15);
    col = col / (1.0 + col * 0.22);
    // The renderer uses an sRGB drawable, so output must remain linear.
    return float4(careOutput(max(col, 0.0), careTime, careFlags, careRotate), 1.0);
}
