// The run's 3D scene: ground, woods, trails, names, the line, clouds and light
// (ST-179). This is the source; native/scripts/shaders.sh writes the Metal the
// app loads from it. Names in `Frame` match SceneFrame.swift, in this order.
//
// Drawn in five passes: the solid things, the air at half size, that air
// softened, the light drawn out from the sun, and all of it together. The line
// and every name are among the solid things, so clouds and fog cover them.
//
// Two looks are made of something else than light and air: ink and wash on
// paper, and a model on a table (`style.x`). They share the ground, the plants,
// the line and the words, are shaded in "drawn and modelled" near the end, and
// have one pass after the solid things, `print_f`.

struct Frame {
    clip: mat4x4f,
    eye: vec4f,        // where the camera is; seconds
    look: vec4f,       // what it looks at; how far that is
    right: vec4f,      // half the width of the view, one unit ahead
    up: vec4f,         // half its height
    ahead: vec4f,      // its middle; how far times over the same ground lie apart, 0 to 1
    ground: vec4f,     // half the block east and south; its highest point; model units in a metre
    sunAt: vec4f,      // the sun on the screen, 0 to 1; how far it is in view; width by height
    size: vec4f,       // pixels across and down; the line's radius; one pixel, one unit away
    head: vec4f,       // the end of the line drawn so far; how much of it that is
    steps: vec4f,      // through the air; towards the sun; corners across the ground; down
    paint: vec4f,      // height lines; hill shading; metres above the sea at the model's 0; pixels in a point
    sun: vec4f,        // towards the light; how strong
    disc: vec4f,       // towards the sun that is seen; how strong its rays
    sunC: vec4f,       // its colour; how strong the light from everywhere
    skyC: vec4f,       // light from above; how thick the haze
    bounce: vec4f,     // light from the ground; how much clouds shade the air
    cool: vec4f,       // the air in shadow; how high fog lies
    clouds: vec4f,     // how high they float; how many; exposure; snow, 0 or 1
    flakes: vec4f,     // snow, dust or pollen in the air: how much; how fast it sinks and drifts; its size
    flakeC: vec4f,     // its colour; how much of the sun it scatters
    lineEdge: vec4f,   // beside the line; how much larger the light at its end is
    lineRim: vec4f,    // and beside that
    trail: vec4f,
    trailEdge: vec4f,
    nameInk: vec4f,
    nameEdge: vec4f,
    grassA: vec4f,
    grassB: vec4f,
    forestA: vec4f,
    forestB: vec4f,
    rockA: vec4f,
    rockB: vec4f,
    scrubA: vec4f,
    scrubB: vec4f,
    sandA: vec4f,
    sandB: vec4f,
    water: vec4f,
    earth: vec4f,      // how much of the measured colour shows on bare and on open ground; rock's layers; scree's speckle
    paving: vec4f,     // a town: between its houses, its streets, its walls, roofs and lawns
    street: vec4f,
    wallA: vec4f,
    wallB: vec4f,
    roof: vec4f,
    lawn: vec4f,
    route: vec4f,      // the middle of the run east and south, and how far it reaches from there
    plants: array<vec4f, 8>, // four colours of trees, two of scrub, two of stones
    plantA: vec4f,     // half widths of the lower and upper cone, their heights
    plantB: vec4f,     // where the upper one starts, how wide and how tall it all is; how much fog heaves
    shapes: array<vec4f, 4>, // the other plants: half the width at the foot and higher up, how high that is, the top
    back0: vec4f,      // the sky from below the horizon to overhead: a colour, and how high it is
    back1: vec4f,
    back2: vec4f,
    back3: vec4f,
    back4: vec4f,
    back5: vec4f,
    back6: vec4f,
    back7: vec4f,
    names: array<vec4f, 32>, // how strongly each name on the ground shows, four to each
    style: vec4f,      // 0 light and air, 1 ink and wash, 2 a model; how much clouds shade its ground
    inks: array<vec4f, 5>, // ink: the paper, the ink, the washes of woods, of shade and of the sky; model: the table, the wall behind it, two layers of soil, snow
}

@group(0) @binding(0) var<uniform> f: Frame;
// Shadow's upper edge, the ground's height, its normal's x and z.
@group(0) @binding(1) var shadeT: texture_2d<f32>;
@group(0) @binding(2) var noiseT: texture_3d<f32>;
// Woods, bare rock, water, snow.
@group(0) @binding(3) var coverT: texture_2d<f32>;
@group(0) @binding(4) var colourT: texture_2d<f32>;
// How much sun reaches the ground; how far it faces up.
@group(0) @binding(5) var lightT: texture_2d<f32>;
// Letters: their fill and their edge.
@group(0) @binding(6) var wordsT: texture_2d<f32>;
@group(0) @binding(7) var solidT: texture_2d<f32>;
// One over the distance, 0 is the sky; and 1 where a word or the run is.
@group(0) @binding(8) var nearT: texture_2d<f32>;
@group(0) @binding(9) var airT: texture_2d<f32>;
@group(0) @binding(10) var rayT: texture_2d<f32>;
// Sand, scrub, how built-up it is, lawns.
@group(0) @binding(11) var moreT: texture_2d<f32>;
@group(0) @binding(14) var tintT: texture_2d<f32>;
// How open the ground is: `LEVEL` where it is flat, less in a hollow, more on a crest.
@group(0) @binding(15) var openT: texture_2d<f32>;
// How much light reaches it past what stands there: 0 at the foot of a tree or a wall.
@group(0) @binding(16) var feetT: texture_2d<f32>;
@group(0) @binding(12) var held: sampler;
@group(0) @binding(13) var tiled: sampler;

struct Solid {
    @location(0) colour: vec4f,
    @location(1) near: vec4f,
}

// MARK: shared

fn hash(q: vec2f) -> f32 {
    var p = fract(q * vec2f(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

fn grain(p: vec2f) -> f32 {
    let i = floor(p);
    var u = fract(p);
    u = u * u * (3.0 - 2.0 * u);
    return mix(mix(hash(i), hash(i + vec2f(1.0, 0.0)), u.x), mix(hash(i + vec2f(0.0, 1.0)), hash(i + vec2f(1.0, 1.0)), u.x), u.y);
}

fn rough(q: vec2f) -> f32 {
    var p = q;
    var a = 0.5;
    var s = 0.0;
    for (var k = 0; k < 4; k++) {
        s += a * grain(p);
        p = p * 2.03 + vec2f(17.0, 9.0);
        a *= 0.5;
    }
    return s;
}

fn noise(p: vec3f) -> vec2f { return textureSampleLevel(noiseT, tiled, p, 0.0).rg; }

/// Where a place lies in a picture that has a pixel for every corner of the ground.
fn corner(xz: vec2f) -> vec2f {
    let n = f.steps.zw;
    return (xz / f.ground.xy * 0.5 + 0.5) * (1.0 - 1.0 / n) + 0.5 / n;
}

/// How near the end of the ground: 1 there, on an even curve without corners.
/// Everything on it ends along the same one.
fn rim(xz: vec2f) -> f32 {
    let e = pow(abs(xz) / f.ground.xy, vec2f(6.0));
    return pow(e.x + e.y, 1.0 / 6.0);
}

/// Where nothing stands any more. A model is cut straight.
fn ended(xz: vec2f) -> bool {
    let e = abs(xz) / f.ground.xy;
    return select(rim(xz) > 0.94, max(e.x, e.y) > EDGE, isStyled());
}

/// How far the camera looks down, 0 as low as it follows and 1 from high above.
fn above() -> f32 { return smoothstep(0.50, 0.74, dot(normalize(f.eye.xyz - f.look.xyz), vec3f(0.0, 1.0, 0.0))); }

fn shade(xz: vec2f) -> vec4f { return textureSampleLevel(shadeT, held, corner(xz), 0.0); }

/// What `SceneGround.open` writes for level ground.
const LEVEL = 0.75;

/// How much of the light is left: a little more on a crest, less in a hollow,
/// least at a foot. Ground that is dark by itself keeps more of it and is lit
/// a little more, or a wood would read as a hole.
fn depth(open: f32, feet: f32, own: vec3f) -> f32 {
    let k = open / LEVEL;
    let left = (mix(0.50, 1.0, min(k, 1.0)) + 0.5 * max(k - 1.0, 0.0)) * mix(0.46, 1.0, feet);
    return mix(left, 1.0 + 1.25 * left, smoothstep(0.16, 0.03, dot(own, vec3f(0.21, 0.72, 0.07))));
}

fn lit(p: vec3f) -> f32 { return mix(1.0, smoothstep(-0.02, 0.05, p.y - shade(p.xz).x), f.paint.y); }

/// The shadow of the clouds overhead.
fn under(p: vec3f) -> f32 {
    let q = p + f.sun.xyz * ((f.clouds.x + 0.3 - p.y) / max(f.sun.y, 0.15));
    let n = noise(vec3f(q.x + f.eye.w * 0.10, (f.clouds.x + 0.3) * 1.1, q.z + f.eye.w * 0.045) * 0.115).x;
    return 1.0 - 0.62 * smoothstep(-0.02, 0.16, n - (1.0 - max(f.clouds.y, f.style.y) * 0.80) + 0.04);
}

fn around(up: f32) -> vec3f { return mix(f.bounce.rgb * 0.6, f.skyC.rgb, up) * f.sunC.w; }

fn facing(n: vec3f) -> f32 { return max(0.0, dot(n, f.sun.xyz) * 0.85 + 0.15); }

fn light(n: vec3f, reach: f32) -> vec3f { return f.sunC.rgb * f.sun.w * facing(n) * reach + around(n.y * 0.5 + 0.5); }

fn tone(x: vec3f) -> vec3f {
    let c = x * 0.62 * f.clouds.z;
    return clamp((c * (2.51 * c + 0.03)) / (c * (2.43 * c + 0.59) + 0.14), vec3f(0.0), vec3f(1.0));
}

/// Painted things take the light, but never sink into the dark.
fn painted(c: vec3f, l: vec3f) -> vec3f { return tone(c * max(l, vec3f(0.98, 0.89, 0.85))); }

fn solid(c: vec3f, a: f32, p: vec3f) -> Solid { return Solid(vec4f(c, a), vec4f(1.0 / distance(p, f.eye.xyz), 0.0, 0.0, a)); }

/// The same for the run and for words: the pen draws no outline over them.
fn crisp(c: vec3f, a: f32, p: vec3f) -> Solid { return Solid(vec4f(c, a), vec4f(1.0 / distance(p, f.eye.xyz), 1.0, 0.0, a)); }

fn isStyled() -> bool { return f.style.x > 0.5; }
fn isInk() -> bool { return isStyled() && f.style.x < 1.5; }

/// On the screen where it is, but `by` closer to the camera when it is asked
/// what is in front: lines and letters then never sink into a fold of the ground.
fn closer(p: vec3f, by: f32) -> vec4f {
    var c = f.clip * vec4f(p, 1.0);
    let to = f.eye.xyz - p;
    let q = f.clip * vec4f(p + to * min(0.5, by / length(to)), 1.0);
    c.z = q.z / q.w * c.w;
    return c;
}

struct Whole {
    @builtin(position) at: vec4f,
    @location(0) uv: vec2f,
}

/// One triangle over the whole picture.
@vertex fn whole_v(@builtin(vertex_index) i: u32) -> Whole {
    let uv = vec2f(f32((i << 1u) & 2u), f32(i & 2u));
    return Whole(vec4f(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0, 1.0, 1.0), uv);
}

fn ray(uv: vec2f) -> vec3f { return normalize(f.ahead.xyz + f.right.xyz * (uv.x * 2.0 - 1.0) + f.up.xyz * (1.0 - uv.y * 2.0)); }

/// The measured colour of the bare ground here as paint, and how sure it is.
fn measured(uv: vec2f) -> vec4f {
    let t = textureSampleLevel(tintT, held, uv, 0.0);
    // Satellites see it through air, duller and about half as bright as it is painted here.
    let c = pow(t.rgb / max(t.a, 0.01), vec3f(2.2));
    let most = max(max(c.r, c.g), max(c.b, 0.001));
    return vec4f(pow(c / most, vec3f(1.8)) * min(most * 2.0, 0.86), smoothstep(0.05, 0.6, t.a));
}

// MARK: the ground, once

struct Baked {
    @location(0) colour: vec4f,
    @location(1) light: vec4f,
}

/// Everything about the ground that does not move: what grows on it, and how
/// much sun reaches it past the hills and the woods.
@fragment fn bake_f(v: Whole) -> Baked {
    let xz = (v.uv * 2.0 - 1.0) * f.ground.xy;
    let s = shade(xz);
    var n = vec3f(s.z, sqrt(max(0.0, 1.0 - s.z * s.z - s.w * s.w)), s.w);
    let jitter = (vec2f(rough(xz * 9.0), rough(xz * 9.0 + 40.0)) - 0.5) * 0.008;
    let m = textureSampleLevel(coverT, held, v.uv + jitter, 0.0);
    let water = smoothstep(0.4, 0.6, m.z);
    let wood = m.x * (1.0 - water);
    let big = rough(xz * 1.6);
    let mid = rough(xz * 14.0);
    let fine = rough(xz * vec2f(70.0, 55.0));
    let more = textureSampleLevel(moreT, held, v.uv + jitter, 0.0) * (1.0 - water);
    let t = measured(v.uv);
    let open = mix(f.grassA.rgb, f.grassB.rgb, smoothstep(0.3, 0.75, big * 0.6 + mid * 0.4));
    var a = mix(open, t.rgb * (0.86 + 0.28 * mid), t.a * f.earth.y) * (0.82 + 0.36 * fine);
    a = mix(a, mix(f.scrubA.rgb, f.scrubB.rgb, mid) * (0.78 + 0.44 * fine), smoothstep(0.25, 0.6, more.y) * (0.55 + 0.45 * smoothstep(0.35, 0.6, mid)) * (1.0 - 0.45 * f.earth.y));
    a = mix(a, f.lawn.rgb * (0.80 + 0.4 * mid), smoothstep(0.3, 0.6, more.w) * 0.85);
    // Between houses: calm, so that the blocks and the run carry it.
    let town = smoothstep(0.15, 0.6, more.z);
    a = mix(a, f.paving.rgb * (0.90 + 0.2 * mid), town * (1.0 - 0.8 * smoothstep(0.3, 0.6, more.w)));
    a = mix(a, mix(f.forestA.rgb, f.forestB.rgb, mid) * (0.85 + 0.3 * fine), smoothstep(0.25, 0.6, wood));
    let strata = grain(vec2f(s.y * 26.0 + mid * 3.0, big * 4.0));
    let parts = strata * 0.7 + fine * 0.3;
    // Layers a few metres thick, thin ones between thick ones.
    let layer = grain(vec2f(s.y * 60.0 + mid * 1.2, 3.0)) * 0.6 + grain(vec2f(s.y * 170.0 + mid * 2.0, 7.0)) * 0.4;
    var rock = mix(mix(f.rockA.rgb, f.rockB.rgb, parts), t.rgb * mix(1.12, 0.74, parts), t.a * f.earth.x);
    rock *= 1.0 + f.earth.z * (smoothstep(0.35, 0.65, layer) - 0.5) * 0.55;
    // Loose stones, light and dark.
    let stones = grain(xz * 190.0) * 0.6 + grain(xz * 410.0) * 0.4;
    rock *= 1.0 + f.earth.w * (smoothstep(0.3, 0.7, stones) - 0.5) * 0.7;
    let steep = smoothstep(0.70, 0.5, n.y + (mid - 0.5) * 0.22) * (1.0 - town);
    a = mix(a, rock, clamp(max(steep * (1.0 - 0.6 * wood), m.y * 0.85 * (1.0 - town)), 0.0, 1.0));
    // Wind draws sand into ripples across it, that bend and run out.
    let sand = smoothstep(0.3, 0.65, more.x) * (1.0 - steep);
    let wave = dot(xz, vec2f(0.86, 0.5)) * 105.0 + (big - 0.5) * 34.0 + (mid - 0.5) * 5.0;
    let blown = smoothstep(0.30, 0.55, rough(xz * 2.6 + 9.0));
    a = mix(a, mix(mix(f.sandA.rgb, f.sandB.rgb, big), t.rgb * 1.06, t.a * f.earth.x) * (0.94 + 0.12 * fine) * (1.0 + 0.07 * sin(wave) * blown), sand);
    let snow = max(f.clouds.w, smoothstep(0.4, 0.6, m.w)) * smoothstep(0.34, 0.56, n.y + (mid - 0.5) * 0.25)
        * (1.0 - wood * mix(0.35 * smoothstep(0.45, 0.7, fine), 0.90, f.clouds.w));
    // On a ski day the woods are dark under their trees, so the pistes stand out.
    a = mix(a, vec3f(0.035, 0.085, 0.085), f.clouds.w * smoothstep(0.25, 0.75, wood) * 0.85);
    a = mix(a, mix(vec3f(0.84, 0.89, 0.97), vec3f(0.95, 0.97, 1.0), f.clouds.w), snow);
    a = mix(a, f.water.rgb * (0.9 + 0.2 * fine), water);
    let e = 0.004;
    let bump = vec3f(rough((xz + vec2f(e, 0.0)) * 22.0) - rough((xz - vec2f(e, 0.0)) * 22.0), 0.0,
                     rough((xz + vec2f(0.0, e)) * 22.0) - rough((xz - vec2f(0.0, e)) * 22.0));
    n = normalize(n - bump * mix(1.0, 0.4, max(snow, sand)) * (1.0 - water) - vec3f(0.86, 0.0, 0.5) * cos(wave) * blown * 0.16 * sand);
    let reach = lit(vec3f(xz.x, s.y + 0.012, xz.y));
    // Without hill shading every slope is lit alike.
    let sun = mix(0.45, facing(n) * reach, f.paint.y);
    // A drawing needs no light here, but where the pen goes.
    if (isInk()) { return Baked(vec4f(a, 1.0), vec4f(strokes(xz, 1.0), strokes(xz, 2.3), 0.0, 1.0)); }
    return Baked(vec4f(a, textureSampleLevel(openT, held, corner(xz), 0.0).r), vec4f(sun, n.y * 0.5 + 0.5, 0.0, 1.0));
}

// MARK: solid things

@fragment fn sky_f(v: Whole) -> Solid {
    let to = ray(v.uv);
    // From high above there is no horizon in the picture: the sky is drawn down
    // to its upper edge, and falls away to its deepest colour at its foot.
    if (isStyled()) { return Solid(vec4f(backdrop(to, v.uv), 1.0), vec4f(0.0)); }
    let high = above();
    let d = normalize(vec3f(to.x, to.y + high * 0.80 * pow(1.0 - v.uv.y, 1.4), to.z));
    var c = f.back0.rgb;
    c = mix(c, f.back1.rgb, smoothstep(f.back0.w, f.back1.w, d.y));
    c = mix(c, f.back2.rgb, smoothstep(f.back1.w, f.back2.w, d.y));
    c = mix(c, f.back3.rgb, smoothstep(f.back2.w, f.back3.w, d.y));
    c = mix(c, f.back4.rgb, smoothstep(f.back3.w, f.back4.w, d.y));
    c = mix(c, f.back5.rgb, smoothstep(f.back4.w, f.back5.w, d.y));
    c = mix(c, f.back6.rgb, smoothstep(f.back5.w, f.back6.w, d.y));
    c = mix(c, f.back7.rgb, smoothstep(f.back6.w, f.back7.w, d.y));
    let g = max(0.0, dot(d, f.disc.xyz));
    c += f.sunC.rgb * (0.05 * pow(g, 8.0) + 0.22 * pow(g, 70.0) + 0.35 * pow(g, 900.0) + 1.4 * smoothstep(0.9992, 0.9995, g));
    // High, thin cloud, lit from the sun's side.
    let q = d.xz / max(0.05, d.y + 0.16) * 0.10 + vec2f(f.eye.w * 0.002, 0.0);
    var veil = noise(vec3f(q.x, 0.3, q.y * 2.2)).x * 0.6 + noise(vec3f(q.x * 3.1, 0.6, q.y * 6.0)).y * 0.4;
    veil = smoothstep(0.44, 0.62, veil) * smoothstep(-0.10, 0.04, d.y) * smoothstep(0.75, 0.15, d.y);
    let warm = smoothstep(0.0, 0.9, pow(g, 5.0) * 0.8 + 0.35 * noise(vec3f(q.x * 3.1, 0.6, q.y * 6.0 + 0.10)).y);
    c = mix(c, mix(c * vec3f(0.72, 0.62, 0.70), f.sunC.rgb * vec3f(1.0, 0.82, 0.72), warm), veil * 0.75);
    // Paper is as light below as above.
    if (high > 0.0 && f.paint.x < 2.0) {
        c *= mix(vec3f(1.0), vec3f(0.30, 0.30, 0.46), high * smoothstep(-0.15, -0.85, d.y));
        // The ground stands in its own light, warmer towards the sun.
        if (to.y < 0.0) {
            let p = f.eye.xyz + to * (-f.eye.y / to.y);
            let sunward = dot(normalize(p.xz), normalize(f.disc.xz)) * 0.5 + 0.5;
            c += f.sunC.rgb * vec3f(1.0, 0.62, 0.50) * high * mix(0.05, 0.42, sunward * sunward) * exp(-max(0.0, rim(p.xz) - 0.94) * 5.0);
        }
    }
    return Solid(vec4f(c, 1.0), vec4f(0.0));
}

struct Ground {
    @builtin(position) at: vec4f,
    @location(0) p: vec3f,
}

@vertex fn ground_v(@location(0) p: vec3f) -> Ground { return Ground(f.clip * vec4f(p, 1.0), p); }

/// Water: clear at the edge, deep in the middle, with the sky in it and the sun
/// on its ripples.
fn lake(p: vec3f, uv: vec2f, sun: f32) -> vec3f {
    let d = normalize(p - f.eye.xyz);
    // How much water lies around: little by the shore.
    var deep = 0.0;
    for (var k = 0; k < 8; k++) {
        let t = f32(k) * 0.7853982 + 0.3;
        let far = 0.035 + 0.045 * f32(k & 1);
        deep += textureSampleLevel(coverT, held, uv + vec2f(cos(t), sin(t)) * far / f.ground.xy, 0.0).z;
    }
    deep = smoothstep(0.55, 1.0, deep / 8.0);
    let t = f.eye.w * 0.03;
    let a = noise(vec3f(p.x * 1.9 + t, 0.31, p.z * 1.9)).xy;
    let b = noise(vec3f(p.x * 7.0 - t * 2.0, 0.77, p.z * 7.0 + t)).xy;
    let n = normalize(vec3f((a.x - 0.5) * 0.10 + (b.x - 0.5) * 0.16, 1.0, (a.y - 0.5) * 0.10 + (b.y - 0.5) * 0.16));
    let back = reflect(d, n);
    let sky = mix(f.back4.rgb, f.back6.rgb, smoothstep(0.0, 0.65, back.y));
    let see = 0.20 + 0.70 * pow(1.0 - max(0.0, -dot(d, n)), 3.0);
    let bed = mix(f.water.rgb * vec3f(0.80, 0.78, 0.60) + vec3f(0.035, 0.045, 0.03), f.water.rgb * vec3f(0.30, 0.40, 0.52), deep);
    var c = tone(bed * (f.sunC.rgb * f.sun.w * sun * 0.55 + around(1.0)));
    c = mix(c, sky, see);
    // Sparks where a ripple turns the sun to the eye, in flecks with an edge.
    let hit = max(0.0, dot(normalize(back + vec3f(0.0, 0.10, 0.0)), normalize(f.disc.xyz + vec3f(0.0, 0.22, 0.0))));
    let fleck = smoothstep(0.55, 0.62, b.y * 0.65 + a.y * 0.35 + 0.16 * pow(hit, 10.0));
    c += f.sunC.rgb * fleck * (0.06 + 0.75 * pow(hit, 10.0)) * mix(0.25, 1.0, sun);
    // A thin light edge where it meets the land.
    return c * mix(1.10, 1.0, deep);
}

@fragment fn ground_f(v: Ground) -> Solid {
    if (isStyled()) { return land(v.p); }
    let uv = v.p.xz / f.ground.xy * 0.5 + 0.5;
    let own = textureSample(colourT, held, uv);
    var a = own.rgb;
    let l = textureSample(lightT, held, uv).rg;
    // Close up, more grain than the picture of the ground can hold.
    let fine = textureSample(noiseT, tiled, vec3f(v.p.x * 5.3, 0.21, v.p.z * 5.3)).g + textureSample(noiseT, tiled, vec3f(v.p.z * 9.7, 0.63, v.p.x * 9.7)).g;
    a *= 0.74 + 0.36 * fine;
    // Height lines pressed into it, every 20 m and stronger at 100.
    let metres = v.p.y / f.ground.w + f.paint.z;
    let slope = fwidth(metres) / 20.0;
    let q = abs(fract(vec2f(metres / 20.0, metres / 100.0) - 0.5) - 0.5);
    let minor = 1.0 - smoothstep(0.0, 1.3, q.x / max(slope, 1e-5));
    let major = 1.0 - smoothstep(0.0, 1.6, q.y / max(slope * 0.2, 1e-5));
    a *= 1.0 - f.paint.x * max(minor * 0.16 * smoothstep(0.35, 0.1, slope), major * 0.34 * smoothstep(1.6, 0.4, slope));
    let sun = l.x * under(v.p);
    let left = depth(own.a, textureSample(feetT, held, uv).r, own.rgb);
    // Hollows keep the sky's cool light, so they are deep and not dirty.
    let cool = pow(vec3f(left), vec3f(1.12, 1.0, 0.84));
    var c = tone(a * (f.sunC.rgb * f.sun.w * sun * mix(vec3f(1.0), cool, 0.65) + around(l.y) * cool));
    let wet = smoothstep(0.35, 0.65, textureSampleLevel(coverT, held, uv, 0.0).z);
    // Not on paper, the one look with height lines this strong.
    if (wet > 0.0 && f.paint.x < 2.0) { c = mix(c, lake(v.p, uv, sun), wet); }
    return solid(c, 1.0 - smoothstep(0.89, 0.995, rim(v.p.xz)), v.p);
}

struct Tree {
    @builtin(position) at: vec4f,
    @location(0) p: vec3f,
    @location(1) colour: vec3f,
    @location(2) light: vec3f,
    /// How much light gets to it past its own crown.
    @location(3) open: f32,
}

/// Plants and stones, made here with six sides: each is only its place, its
/// size, how it is turned, its colour and its shape. Shape 0 is two cones, 36
/// corners; the others are a band and a lid, 54.
@vertex fn tree_v(@builtin(vertex_index) i: u32, @location(0) place: vec4f, @location(1) kind: vec4f) -> Tree {
    let shape = u32(kind.w + 0.5);
    var low = 0.0;
    var wide = 0.0;
    var y = 0.0;
    var lean = 0.3;
    var side = 0u;
    var corner = 0u;
    var stretch = f.plantB.yzy;
    var open = 1.0;
    if (shape == 0u) {
        let upper = i >= 18u;
        side = (i % 18u) / 3u;
        corner = i % 3u;
        wide = select(f.plantA.x, f.plantA.y, upper);
        let tall = select(f.plantA.z, f.plantA.w, upper);
        low = select(0.0, f.plantB.x, upper);
        lean = wide / tall + 0.3;
        y = select(low, low + tall, corner == 2u);
        // Dark at the foot and under the upper cone, light at the top.
        open = select(select(0.55, 1.04, upper), select(1.58, 1.80, upper), corner == 2u);
        if (corner == 2u) { wide = 0.0; }
        // The corners that only the others have lie in one point.
        if (i >= 36u) { wide = 0.0; y = 0.0; }
    } else {
        let form = f.shapes[shape - 1u];
        stretch = vec3f(1.0);
        if (i < 36u) {
            side = i / 6u;
            let k = i % 6u;
            let above = k == 2u || k == 4u || k == 5u;
            corner = select(0u, 1u, k == 1u || k == 3u || k == 4u);
            wide = select(form.x, form.y, above);
            y = select(0.0, form.z, above);
            lean = select(0.25, 0.8, above);
            open = select(0.55, 1.50, above);
        } else {
            side = (i - 36u) / 3u;
            corner = i % 3u;
            wide = select(form.y, 0.0, corner == 2u);
            y = select(form.z, form.w, corner == 2u);
            lean = select(0.8, 9.0, corner == 2u);
            open = select(1.50, 1.74, corner == 2u);
        }
        // No two stones alike, and none quite round.
        if (shape == 4u) {
            let bend = hash(vec2f(f32((side + select(0u, 1u, corner == 1u)) % 6u) + 1.0, kind.x + 1.0));
            wide *= 0.62 + 0.6 * bend;
            y *= 0.8 + 0.4 * bend;
        }
    }
    // Beside snow a wood is darker.
    open *= 1.0 - 0.18 * f.clouds.w;
    let tip = corner == 2u && wide == 0.0;
    let size = place.w * select(1.0 - smoothstep(0.88, 0.96, rim(place.xz)), 1.0, isStyled());
    let turn = f32(side + select(0u, 1u, corner == 1u)) * 1.0471976 + kind.x;
    let out = vec2f(cos(turn), -sin(turn));
    let local = vec3f(out * wide, y).xzy;
    let p = place.xyz + local * size * stretch;
    let half_side = f32(side) * 1.0471976 + 0.5235988 + kind.x;
    let n = normalize(vec3f(select(out, vec2f(cos(half_side), -sin(half_side)), tip), lean).xzy);
    var tint = f.plants[u32(kind.y) & 7u].rgb;
    if (shape == 4u) {
        let t = measured(place.xz / f.ground.xy * 0.5 + 0.5);
        tint = mix(tint, t.rgb * 0.92, t.a * f.earth.x);
    }
    // Snow on the upper side only: a wood stays darker than a piste.
    let snow = f.clouds.w * select(1.0, 0.0, isInk());
    let white = snow * 0.62 * smoothstep(0.55, 1.05, kind.z * 0.55 + n.y * 0.7);
    tint = mix(tint, tint * vec3f(0.42, 0.62, 0.86), snow);
    // A wood keeps the shape of its hill: lighter where that faces the sun.
    let hill = shade(place.xz);
    let up = sqrt(max(0.0, 1.0 - hill.z * hill.z - hill.w * hill.w));
    let slope = mix(1.0, clamp(facing(vec3f(hill.z, up, hill.w)) / facing(vec3f(0.0, 1.0, 0.0)), 0.62, 1.6), 0.75 * f.paint.y);
    let reach = mix(0.18, 1.0, lit(place.xyz + vec3f(0.0, y * place.w * 1.3 + 0.02, 0.0)));
    return Tree(f.clip * vec4f(p, 1.0), p, mix(tint, vec3f(0.88, 0.93, 1.0), white), light(n, reach * under(place.xyz)) * select(slope, 1.0, isStyled()), open);
}

@fragment fn tree_f(v: Tree) -> Solid {
    if (isStyled()) { return stood(v.colour, v.light, v.open, v.p); }
    // Never black, not even in a hill's shadow.
    return solid(tone(v.colour * max(v.light, vec3f(0.80, 0.84, 0.98))) * v.open, 1.0, v.p);
}

// MARK: where things stand, once

struct Foot {
    @builtin(position) at: vec4f,
    @location(0) q: vec2f,
    @location(1) dark: f32,
}

fn foot(xz: vec2f, q: vec2f, dark: f32) -> Foot {
    let at = xz / f.ground.xy;
    return Foot(vec4f(at.x, -at.y, 0.5, 1.0), q, dark);
}

/// The soft dark under a plant, a little to the side the sun does not reach.
@vertex fn plant_foot_v(@builtin(vertex_index) i: u32, @location(0) place: vec4f, @location(1) kind: vec4f) -> Foot {
    let q = array<vec2f, 6>(vec2f(-1.0, -1.0), vec2f(-1.0, 1.0), vec2f(1.0, -1.0), vec2f(1.0, -1.0), vec2f(-1.0, 1.0), vec2f(1.0, 1.0))[i % 6u];
    let shape = u32(kind.w + 0.5);
    var wide = f.plantA.x * f.plantB.y;
    if (shape > 0u) { wide = max(f.shapes[shape - 1u].x, 0.16); }
    let r = place.w * wide * 2.1;
    return foot(place.xz - normalize(f.sun.xz) * r * 0.30 + q * r, q, 0.80);
}

/// A skirt round each wall of a building, dark where it meets the ground.
@vertex fn block_foot_v(@location(0) a: vec4f) -> Foot {
    let up = floor(a.w / 4096.0);
    let way = a.w % 512.0;
    let turn = way * 0.024543693;
    let out = select(vec2f(cos(turn), sin(turn)), vec2f(0.0), way > 255.5);
    return foot(a.xz + out * 0.040 * up, vec2f(0.0), 0.75 * (1.0 - up));
}

/// The same for landmarks, lift houses and towers, and nothing for what hangs in the air.
@vertex fn lift_foot_v(@location(0) p: vec3f, @location(1) n: vec3f, @location(2) colour: vec3f) -> Foot {
    let up = smoothstep(0.0, 0.05, p.y - shade(p.xz).y);
    return foot(p.xz + n.xz * 0.045 * up, vec2f(0.0), 0.75 * (1.0 - up));
}

@fragment fn foot_f(v: Foot) -> @location(0) vec4f {
    let a = max(0.0, 1.0 - dot(v.q, v.q));
    return vec4f(0.0, 0.0, 0.0, v.dark * a * a);
}

struct Lift {
    @builtin(position) at: vec4f,
    @location(0) p: vec3f,
    @location(1) n: vec3f,
    @location(2) colour: vec3f,
}

/// Towers, cables, chairs and houses. They fade at the edge of the ground.
@vertex fn lift_v(@location(0) p: vec3f, @location(1) n: vec3f, @location(2) colour: vec3f) -> Lift {
    return Lift(closer(p, 0.004), p, n, colour);
}

@fragment fn lift_f(v: Lift) -> Solid {
    if (ended(v.p.xz)) { discard; }
    if (isStyled()) { return thing(v.colour, normalize(v.n), 1.0, 0.0, v.p); }
    let l = light(normalize(v.n), mix(0.5, 1.0, lit(v.p + vec3f(0.0, 0.02, 0.0))) * under(v.p));
    return solid(tone(v.colour * max(l, vec3f(0.62))), 1.0, v.p);
}

struct Strip {
    @builtin(position) at: vec4f,
    @location(0) p: vec3f,
    @location(1) across: f32,
    @location(2) faint: f32,
}

/// A strip on the ground, `width` wide, never thinner on the screen than a
/// line can be seen; there it grows fainter instead.
fn strip(middle: vec2f, side: vec2f, across: f32, width: f32) -> Strip {
    let y = shade(middle).y;
    let pixel = distance(vec3f(middle.x, y, middle.y), f.eye.xyz) * f.size.w;
    let shown = max(width, pixel * 2.2);
    let xz = middle + side * across * shown * 0.5;
    let p = vec3f(xz.x, shade(xz).y + 0.002, xz.y);
    // Before the trees beside it, so that it stays one line.
    return Strip(closer(p, 0.12), p, across, max(0.6, width / shown));
}

@vertex fn trail_edge_v(@location(0) a: vec4f, @location(1) b: vec4f) -> Strip { return strip(a.xy, a.zw, b.x, b.y * 1.9); }
@vertex fn trail_v(@location(0) a: vec4f, @location(1) b: vec4f) -> Strip { return strip(a.xy, a.zw, b.x, b.y); }

fn worn(v: Strip, c: vec4f) -> Solid {
    let l = light(vec3f(0.0, 1.0, 0.0), lit(v.p + vec3f(0.0, 0.012, 0.0)) * under(v.p));
    let soft = 1.0 - smoothstep(1.0 - fwidth(v.across) * 1.2, 1.0, abs(v.across));
    if (isStyled()) {
        let e = abs(v.p.xz) / f.ground.xy;
        return solid(path(c.rgb, v.p), c.a * v.faint * soft * (1.0 - step(EDGE - 0.005, max(e.x, e.y))), v.p);
    }
    return solid(painted(c.rgb, l), c.a * v.faint * soft * (1.0 - smoothstep(0.86, 0.95, rim(v.p.xz))), v.p);
}

@fragment fn trail_edge_f(v: Strip) -> Solid { return worn(v, f.trailEdge); }
@fragment fn trail_f(v: Strip) -> Solid { return worn(v, f.trail); }

/// A street: it lies under everything that stands, and a small one is only
/// there from near.
@vertex fn street_v(@location(0) a: vec4f, @location(1) b: vec4f) -> Strip {
    var s = strip(a.xy, a.zw, b.x, b.y);
    s.at = closer(s.p, 0.05);
    let pixel = distance(s.p, f.eye.xyz) * f.size.w;
    s.faint = b.w * smoothstep(0.35, 1.6, b.y / pixel);
    return s;
}

@fragment fn street_f(v: Strip) -> Solid { return worn(v, f.street); }

struct Block {
    @builtin(position) at: vec4f,
    @location(0) p: vec3f,
    @location(1) up: f32,
    @location(2) @interpolate(flat) n: vec3f,
    @location(3) @interpolate(flat) tone: f32,
}

/// Buildings. `a.w` is which way the wall faces, 0 to 255, or 256 for a roof;
/// its colour in 512ths; and 4096 at the top.
@vertex fn block_v(@location(0) a: vec4f) -> Block {
    let up = floor(a.w / 4096.0);
    let tone = floor((a.w - up * 4096.0) / 512.0);
    let way = a.w - up * 4096.0 - tone * 512.0;
    let turn = way * 0.024543693;
    let n = select(vec3f(cos(turn), 0.0, sin(turn)), vec3f(0.0, 1.0, 0.0), way > 255.5);
    // Lower and lower towards the end of the ground.
    let p = vec3f(a.x, mix(a.y, shade(a.xz).y - 0.01, select(smoothstep(0.86, 0.94, rim(a.xz)), 0.0, isStyled())), a.z);
    return Block(f.clip * vec4f(p, 1.0), p, up, n, tone);
}

@fragment fn block_f(v: Block) -> Solid {
    if (ended(v.p.xz)) { discard; }
    let roof = step(0.5, v.n.y);
    if (isStyled()) { return house(v, roof); }
    // From afar a block is smaller than a pixel or two: there its sides and its
    // colour come closer to its neighbours', and the town reads as one ground.
    let pixel = distance(v.p, f.eye.xyz) * f.size.w;
    let far = smoothstep(0.004, 0.016, pixel);
    let tone_ = mix(v.tone / 7.0, 0.35, far * 0.7);
    var c = mix(mix(f.wallA.rgb, f.wallB.rgb, tone_), mix(f.roof.rgb, f.wallB.rgb, 0.05 + 0.22 * tone_), roof);
    // Storeys and windows, only where they are more than a pixel.
    let metres = v.p.y / f.ground.w;
    let along = dot(v.p.xz, vec2f(-v.n.z, v.n.x)) / f.ground.w;
    let grid = vec2f(along / 6.5, metres / 6.0);
    let fine = max(fwidth(grid.x), fwidth(grid.y));
    let q = abs(fract(grid) - 0.5);
    let glass = (1.0 - roof) * smoothstep(0.34, 0.26, q.x) * smoothstep(0.30, 0.22, q.y) * smoothstep(0.55, 0.2, fine);
    c *= 1.0 - 0.22 * glass;
    // Snow lies on roofs.
    c = mix(c, vec3f(0.90, 0.93, 0.99), f.clouds.w * roof);
    // Little light gets down between houses.
    let deep = mix(0.62, 1.0, smoothstep(0.0, 0.9, v.up));
    // A roof leans a little with its hill, so the hills under a town still show.
    let s = shade(v.p.xz);
    let lean = normalize(vec3f(s.z * 1.6, 1.0, s.w * 1.6));
    let n = normalize(mix(v.n, lean, max(roof, far * 0.6)));
    let l = light(n, lit(v.p + vec3f(0.0, 0.02, 0.0)) * under(v.p)) * deep;
    var shown = tone(c * max(l, vec3f(0.30, 0.28, 0.32)));
    // Some windows are lit, once the sun is low enough for that.
    let lamp = step(0.72, hash(floor(grid) + v.tone)) * glass * f.roof.w;
    shown = mix(shown, vec3f(1.0, 0.72, 0.36), lamp);
    return solid(shown, 1.0, v.p);
}

struct Dark {
    @builtin(position) at: vec4f,
    @location(0) p: vec3f,
    @location(1) across: f32,
    @location(2) along: f32,
}

/// The soft dark beside the line, away from the sun: it touches the ground.
@vertex fn touch_v(@location(0) a: vec4f, @location(1) b: vec4f) -> Dark {
    let away = -normalize(f.sun.xz) * f.size.z * 1.2;
    let xz = a.xy + away + a.zw * (b.x * 2.6 + b.w * 2.0 * f.ahead.w) * f.size.z;
    let p = vec3f(xz.x, shade(xz).y + 0.002, xz.y);
    return Dark(closer(p, 0.03), p, b.x, b.z);
}

@fragment fn touch_f(v: Dark) -> Solid {
    if (v.along > f.head.w) { discard; }
    let a = 1.0 - v.across * v.across;
    if (isStyled()) { return solid(vec3f(0.10, 0.09, 0.12), 0.5 * a * a, v.p); }
    return solid(vec3f(0.03, 0.02, 0.03), 0.60 * a, v.p);
}

struct Letter {
    @builtin(position) at: vec4f,
    @location(0) p: vec3f,
    @location(1) uv: vec2f,
    @location(2) strength: f32,
}

/// Names of trails, painted along them. `b` is how
/// high, and the name's place in the list.
@vertex fn letter_v(@location(0) a: vec4f, @location(1) b: vec2f) -> Letter {
    let p = vec3f(a.x, b.x, a.y);
    let i = u32(b.y + 0.5);
    let s = f.names[i / 4u][i % 4u];
    // One that does not show is moved out of the picture.
    let at = select(vec4f(0.0, 0.0, -2.0, 1.0), closer(p, 0.12), s > 0.0);
    return Letter(at, p, a.zw, s);
}

@fragment fn letter_f(v: Letter) -> Solid {
    let w = textureSample(wordsT, held, v.uv).rg;
    let l = light(vec3f(0.0, 1.0, 0.0), lit(v.p + vec3f(0.0, 0.012, 0.0)) * under(v.p));
    let a = max(w.x, w.y * f.nameEdge.w);
    if (isStyled()) { return crisp(mix(f.nameEdge.rgb, f.nameInk.rgb, w.x), a * v.strength, v.p); }
    // Full sun would wash out the dark of the two.
    return solid(painted(mix(f.nameEdge.rgb, f.nameInk.rgb, w.x), min(l, vec3f(1.3))), a * v.strength, v.p);
}

struct Line {
    @builtin(position) at: vec4f,
    @location(0) p: vec3f,
    @location(1) n: vec3f,
    @location(2) colour: vec3f,
    @location(3) along: f32,
    @location(4) seen: f32,
}

/// 1 where no hill stands between a place on the ground and the camera, else 0.
/// Asked of the ground itself, because the line is drawn nearer than it is, for
/// the trees beside it: so it still ends right on the ridge it goes over.
fn seen(at: vec3f) -> f32 {
    let p = vec3f(at.x, max(at.y, shade(at.xz).y) + 0.03, at.z);
    let to = f.eye.xyz - p;
    let long = length(to);
    let way = to / long;
    // Above the highest ground nothing is in the way.
    let far = min(long, select(20.0, max(0.0, f.ground.z - p.y) / max(way.y, 1e-4), way.y > 1e-4));
    for (var i = 1; i <= 32; i++) {
        let t = f32(i) / 32.0;
        let q = p + way * far * t * sqrt(t);
        if (abs(q.x) > f.ground.x || abs(q.z) > f.ground.y) { return 1.0; }
        if (shade(q.xz).y > q.y + 0.004) { return 0.0; }
    }
    return 1.0;
}

/// `side.w` is how many widths of the line this strand lies beside the first
/// time over the same ground, `up.w` the angle round the band, `c.w` how wide
/// the strand is, 2 more for a part painted over the line, 4 more for a lift.
/// From afar the strands are one line, a little wider each time
/// (RouteStrands.shutWidth); a lift is as thin as it is, near and far.
fn band(a: vec4f, side: vec4f, up: vec4f, c: vec4f, more: f32, by: f32) -> Line {
    let lift = step(3.5, c.w);
    let over = step(1.5, c.w) - lift;
    let wide = c.w - 2.0 * over - 4.0 * lift;
    let shut = select(0.0, mix(2.7 - 1.7 * wide, wide, lift), wide > 0.0);
    // Thin before they are apart, so that the whole never swells on the way.
    let r = f.size.z * mix(shut, wide, min(1.0, 2.0 * f.ahead.w)) * (1.0 + 0.1 * over);
    let n = side.xyz * cos(up.w) + up.xyz * sin(up.w);
    let round = side.xyz * cos(up.w) + up.xyz * sin(up.w) * 0.55;
    let xz = a.xz + normalize(side.xz) * side.w * f.size.z * 2.0 * f.ahead.w;
    // As high over the ground there as the middle is here.
    let middle = vec3f(xz.x, a.y + shade(xz).y - shade(a.xz).y, xz.y);
    let p = middle + round * r * more + vec3f(0.0, r * 0.35, 0.0);
    return Line(closer(p, by + f.size.z), p, n, c.rgb, a.w, seen(middle));
}

/// The run: a rounded band lying on the ground, lit by the same sun. Its width
/// follows the camera here, so it is never made again.
@vertex fn line_v(@location(0) a: vec4f, @location(1) side: vec4f, @location(2) up: vec4f, @location(3) c: vec4f) -> Line {
    return band(a, side, up, c, 1.0, 0.25);
}
/// Two edges, one dark and one light, so that some ground may match either but
/// none matches both. Drawn twice: the outer one first, the inner one over it.
@vertex fn line_edge_v(@builtin(instance_index) i: u32, @location(0) a: vec4f, @location(1) side: vec4f, @location(2) up: vec4f, @location(3) c: vec4f) -> Line {
    let edge = select(f.lineRim.rgb, f.lineEdge.rgb, i == 1u);
    return band(a, side, up, vec4f(edge, c.w), select(1.85, 1.5, i == 1u), 0.24);
}

@fragment fn line_f(v: Line) -> Solid {
    if (v.along > f.head.w || v.seen < 0.5) { discard; }
    let n = normalize(v.n);
    let l = light(n, mix(0.55, 1.0, lit(v.p + vec3f(0.0, 0.03, 0.0))) * under(v.p));
    let head = smoothstep(f.head.w - 0.012, f.head.w, v.along) * step(f.head.w, 0.999);
    if (isStyled()) { return crisp(mix(run(v.colour, n), vec3f(1.0), head * 0.6), 1.0, v.p); }
    var c = tone(v.colour * max(l * 0.75, vec3f(0.8)) + v.colour * 0.75 * (0.6 + 0.4 * n.y));
    // Round: darker down both its sides, with a thin light along the one to the sun.
    c *= mix(0.66, 1.03, smoothstep(0.0, 0.75, n.y));
    c = mix(c, vec3f(1.0, 0.97, 0.9), max(head * 0.75, 0.28 * smoothstep(0.955, 0.995, dot(n, normalize(vec3f(f.sun.x, 1.5, f.sun.z))))));
    return solid(c, 1.0, v.p);
}

@fragment fn line_edge_f(v: Line) -> Solid {
    if (v.along > f.head.w || v.seen < 0.5) { discard; }
    return crisp(v.colour, 0.96, v.p);
}

struct Sign {
    @builtin(position) at: vec4f,
    @location(0) p: vec3f,
    @location(1) uv: vec2f,
    @location(2) ink: vec4f,
    @location(3) edge: vec4f,
}

/// A name standing in the scene: `b` is points across and up from its place,
/// and where its letters are. No letters (below 0) is the post.
@vertex fn sign_v(@location(0) a: vec4f, @location(1) b: vec4f, @location(2) ink: vec4f, @location(3) edge: vec4f) -> Sign {
    var c = f.clip * vec4f(a.xyz, 1.0);
    let by = b.xy * f.paint.w / f.size.xy * 2.0 * c.w;
    c = vec4f(c.xy + by, c.zw);
    return Sign(c, a.xyz, b.zw, vec4f(ink.rgb, ink.a * a.w), vec4f(edge.rgb, edge.a * a.w));
}

@fragment fn sign_f(v: Sign) -> Solid {
    let w = textureSample(wordsT, held, max(v.uv, vec2f(0.0))).rg;
    if (v.uv.x < 0.0) { return crisp(v.ink.rgb, v.ink.a * 0.75, v.p); }
    return crisp(mix(v.edge.rgb, v.ink.rgb, w.x), max(w.x * v.ink.a, w.y * v.edge.a), v.p);
}

/// The light at the end of the line while it is drawn.
@vertex fn spark_v(@builtin(vertex_index) i: u32) -> Whole {
    let q = array<vec2f, 4>(vec2f(-1.0, -1.0), vec2f(1.0, -1.0), vec2f(-1.0, 1.0), vec2f(1.0, 1.0))[i & 3u];
    var c = closer(f.head.xyz + vec3f(0.0, 0.02, 0.0), 0.3);
    c = vec4f(c.xy + q * 23.0 * (1.0 + f.lineEdge.w) * f.paint.w / f.size.xy * 2.0 * c.w, c.zw);
    return Whole(c, q);
}

@fragment fn spark_f(v: Whole) -> Solid {
    let r = length(v.uv);
    let core = 1.0 - smoothstep(0.15, 0.24, r);
    // Light does not show on white paper: there it is a dot with a ring.
    if (isStyled()) { return crisp(mix(f.nameInk.rgb, vec3f(1.0), core), 1.0 - smoothstep(0.30, 0.36, r), f.head.xyz); }
    let glow = 0.75 * pow(max(0.0, 1.0 - r), 1.6);
    return solid(mix(vec3f(1.0, 0.62, 0.25), vec3f(1.0), core), max(core, glow), f.head.xyz);
}

// MARK: air

/// How far behind the run a place in the air is, 0 to 1: outside the ground it
/// covers, and further from the camera than what that looks at. Clouds and haze
/// are only there, from wherever the map is seen.
fn behind(p: vec3f) -> f32 {
    let on = dot(p - f.eye.xyz, normalize(f.look.xyz - f.eye.xyz)) / f.look.w;
    return smoothstep(0.5, 2.6, distance(p.xz, f.route.xy) - f.route.z) * smoothstep(0.9, 1.3, on);
}

/// Heaped clouds, as much of them as `room` leaves.
fn cumulus(p: vec3f, room: f32, detail: bool) -> f32 {
    let h = (p.y - f.clouds.x) / 0.75;
    if (h < 0.0 || h > 1.0) { return 0.0; }
    let q = vec3f(p.x + f.eye.w * 0.10, p.y * 1.1, p.z + f.eye.w * 0.045);
    let shape = smoothstep(0.0, 0.18, h) * smoothstep(1.0, 0.35, h);
    var d = noise(q * 0.115).x - (1.0 - f.clouds.y * 0.80) + 0.20 * shape - 0.12;
    if (detail) { d -= 0.13 * (1.0 - noise(q * 0.55).y); }
    d -= 0.5 * (1.0 - room);
    return clamp(d * 7.0 * shape, 0.0, 1.0);
}

/// Sixteen offsets in a square of four, which `soft_f` averages away again.
fn dither(p: vec2f) -> f32 {
    let q = vec2u(p) & vec2u(3u);
    let x = q.x ^ q.y;
    return (f32(((x & 1u) << 3u) | ((q.y & 1u) << 2u) | ((x & 2u)) | (q.y >> 1u)) + 0.5) / 16.0;
}

@fragment fn air_f(v: Whole) -> @location(0) vec4f {
    let d = ray(v.uv);
    let near = textureSampleLevel(nearT, held, v.uv, 0.0).x;
    let stop = select(1e4, 1.0 / max(near, 1e-4), near > 0.0);
    // Nothing in the air hides the ground of the run: what a ray from there
    // meets on its way is left out.
    let hit = f.eye.xyz + d * min(stop, 1e3);
    let free = select(1.0, smoothstep(0.3, 1.8, distance(hit.xz, f.route.xy) - f.route.z), near > 0.0);
    let low = vec3f(-f.ground.x - 9.0, -2.4, -f.ground.y - 9.0);
    let high = vec3f(f.ground.x + 9.0, f.clouds.x + 0.76, f.ground.y + 9.0);
    let a = (low - f.eye.xyz) / d;
    let b = (high - f.eye.xyz) / d;
    let first = min(a, b);
    let last = max(a, b);
    let start = max(0.0, max(first.x, max(first.y, first.z)));
    let end = min(min(last.x, min(last.y, last.z)), stop);
    if (end <= start) { return vec4f(0.0, 0.0, 0.0, 1.0); }
    let count = i32(f.steps.x);
    let step_ = (end - start) / f32(count);
    var at = start + step_ * dither(v.at.xy);
    var through = 1.0;
    var c = vec3f(0.0);
    let toward = 0.5 + 1.6 * pow(max(0.0, dot(d, normalize(f.disc.xyz + f.sun.xyz)) * 0.5 + 0.5), 4.0);
    let rim = pow(max(0.0, dot(d, f.disc.xyz)), 6.0);
    let warm = f.sunC.rgb * 1.15;
    // From above, the sea of fog would be a grey sheet under everything.
    let sea = 1.0 - above();
    for (var k = 0; k < count; k++) {
        let p = f.eye.xyz + d * at;
        at += step_;
        let o = abs(p.xz) - f.ground.xy;
        let out = max(o.x, o.y);
        let inside = out < 0.0;
        let edge = smoothstep(9.0, 5.0, length(max(o, vec2f(0.0))));
        if (edge <= 0.0) { continue; }
        var m = vec2f(-9.0);
        if (inside) { m = shade(p.xz).xy; }
        let back = behind(p);
        // Fog lies all round the block. By its edge it begins below it and
        // thickens slowly downward, so the ground stands in the clear; further
        // off it rises to a sea of cloud with billows on top.
        var fog = 0.0;
        var lid = -9.0;
        if (p.y < m.y) { m.x = -9.0; }
        if (p.y < f.cool.w + 0.95 && (!inside || p.y < m.y)) {
            let q = vec3f(p.x + f.eye.w * 0.05, p.y * 1.3, p.z + f.eye.w * 0.02);
            let off = smoothstep(0.0, 3.8, out);
            lid = mix(-0.20, f.cool.w + 0.30, off) + ((noise(q * 0.16).x - 0.45) * 0.85 + (noise(q * 0.62 + vec3f(0.0, f.eye.w * 0.01, 0.0)).y - 0.5) * 0.22) * f.plantB.w * mix(0.35, 1.0, off);
            fog = smoothstep(0.0, mix(1.7, 0.16, off), lid - p.y);
        }
        let thin = f.skyC.w * (0.10 * exp(-max(0.0, p.y) * 1.1) + 0.012) * mix(0.25, 1.5, back);
        let room = back * free;
        var cloud = 0.0;
        if (room > 0.0) { cloud = cumulus(p, room, true); }
        let density = (fog * 3.4 * free * sea + cloud * 3.6 * mix(0.35, 1.0, sea) + thin * sea) * edge;
        if (density < 0.002) { continue; }
        var reach = 1.0;
        if (inside) { reach = smoothstep(-0.05, 0.12, p.y - m.x); }
        var thick = 0.0;
        if (fog > 0.02) { thick += smoothstep(0.0, 0.35, lid - (p.y + f.sun.y * 0.3)) * 1.1; }
        if (cloud > 0.02) {
            thick += cumulus(p + f.sun.xyz * 0.16, room, false) * 1.1 + cumulus(p + f.sun.xyz * 0.34, room, false) * 0.8;
        } else {
            reach *= mix(1.0, under(p), f.bounce.w);
        }
        let self_ = exp(-thick * 1.25);
        let e = 1.0 - exp(-density * step_);
        var col = mix(f.cool.rgb * select(0.55, 0.70, cloud >= 0.02), warm * (toward * 0.50 + 0.45 * rim * self_), clamp(reach * self_, 0.0, 1.0));
        col += f.skyC.rgb * 0.10;
        c += through * e * col;
        through *= 1.0 - e;
        if (through < 0.02) { break; }
    }
    return vec4f(c, through);
}

/// Averages exactly the square of `dither`, then a little more.
@fragment fn soft_f(v: Whole) -> @location(0) vec4f {
    let px = 1.0 / vec2f(textureDimensions(airT));
    var s = vec4f(0.0);
    for (var j = 0; j < 3; j++) {
        for (var i = 0; i < 3; i++) {
            s += textureSampleLevel(airT, held, v.uv + (vec2f(f32(i), f32(j)) * 2.0 - 2.0) * px + 0.5 * px, 0.0)
                * f32((2 - abs(i - 1)) * (2 - abs(j - 1)));
        }
    }
    return s / 16.0;
}

fn sky_seen(uv: vec2f) -> f32 {
    let open = step(textureSampleLevel(nearT, held, uv, 0.0).x, 1e-5);
    return open * pow(textureSampleLevel(airT, held, uv, 0.0).a, 1.5);
}

/// Light that gets past the ridges and between the clouds, drawn out from the sun.
@fragment fn rays_f(v: Whole) -> @location(0) vec4f {
    if (f.sunAt.z <= 0.0) { return vec4f(0.0); }
    let wide = vec2f(f.sunAt.w, 1.0);
    let to = f.sunAt.xy - v.uv;
    let count = i32(f.steps.y);
    let j = fract(52.9829189 * fract(dot(v.at.xy, vec2f(0.06711056, 0.00583715))));
    var s = 0.0;
    var w = 0.0;
    for (var k = 0; k < count; k++) {
        let q = (f32(k) + j) / f32(count);
        let u = v.uv + to * q;
        let ds = (u - f.sunAt.xy) * wide;
        let g = mix(0.35, 1.0, q);
        s += sky_seen(clamp(u, vec2f(0.002), vec2f(0.998))) * exp(-dot(ds, ds) * 16.0) * g;
        w += g;
    }
    s /= w;
    let q = -to * wide;
    let a = atan2(-q.y, q.x);
    let fan = 0.45 + 0.85 * smoothstep(0.38, 0.70, noise(vec3f(a * 0.55 + f.eye.w * 0.004, 0.2, 0.7)).x * 0.6
        + noise(vec3f(a * 1.7 - f.eye.w * 0.006, 0.5, 0.1)).y * 0.4);
    let far = exp(-length(q) * 1.5);
    return vec4f(f.sunC.rgb * (s * 1.9 + 0.02 * far) * fan * far * min(1.0, f.sunAt.z * 8.0), 1.0);
}

@fragment fn last_f(v: Whole) -> @location(0) vec4f {
    let a = textureSampleLevel(airT, held, v.uv, 0.0);
    var c = textureSampleLevel(solidT, held, v.uv, 0.0).rgb * a.a + a.rgb;
    let land = 1.0 - step(textureSampleLevel(nearT, held, v.uv, 0.0).x, 1e-5);
    let r = textureSampleLevel(rayT, held, v.uv, 0.0).rgb * f.disc.w;
    c += r * mix(0.9, 1.35, land) * (1.0 - 0.6 * clamp(dot(c, vec3f(0.33)), 0.0, 1.0));
    c = mix(c, c * 1.06 - 0.012, land);
    c = c / (1.0 + max(vec3f(0.0), c - 0.8) * 0.55);
    let q = v.uv - 0.5;
    c *= 1.0 - dot(q, q) * 0.22;
    c += (hash(v.at.xy + fract(f.eye.w) * 31.0) - 0.5) * 0.012;
    return vec4f(max(c, vec3f(0.0)), 1.0);
}

// MARK: drawn and modelled

/// How far a model reaches towards the rim of the ground, and the table's height.
const EDGE = 0.95;
const FLOOR = -0.42;

/// Marks that run down the slope, as an engraver's do: noise smeared along the
/// fall of the ground.
fn strokes(xz: vec2f, k: f32) -> f32 {
    var s = 0.0;
    for (var side = 0; side < 2; side++) {
        var p = xz;
        for (var i = 0; i < 9; i++) {
            let g = shade(p).zw;
            let long = length(g);
            p += select(vec2f(0.7, 0.7), g / max(long, 1e-4), long > 0.02) * (f32(side) * 2.0 - 1.0) * 0.016 / k;
            s += grain(p * 46.0 * k);
        }
    }
    return clamp((s / 18.0 - 0.5) * 2.6 + 0.5, 0.0, 1.0);
}

struct Kind { wood: f32, rock: f32, snow: f32, water: f32, town: f32, lawn: f32, sand: f32, scrub: f32 }

/// What covers the ground, in shapes with an edge. `rag` is how uneven it is.
fn kind(xz: vec2f, up: f32, rag: f32) -> Kind {
    let j = (noise(vec3f(xz * 1.3, 0.37)).xy - 0.5) + (noise(vec3f(xz * 5.1, 0.11)).yx - 0.5) * 0.5;
    let uv = xz / f.ground.xy * 0.5 + 0.5 + j * rag * 0.02;
    let m = textureSampleLevel(coverT, held, uv, 0.0);
    let more = textureSampleLevel(moreT, held, uv, 0.0);
    let dry = 1.0 - smoothstep(0.42, 0.58, m.z);
    let town = smoothstep(0.25, 0.5, more.z) * dry;
    let wood = smoothstep(0.42, 0.55, m.x) * dry;
    let rock = max(smoothstep(0.70, 0.58, up + j.x * rag * 0.25), smoothstep(0.4, 0.55, m.y)) * (1.0 - town) * dry * (1.0 - wood * 0.6);
    let snow = max(f.clouds.w, smoothstep(0.4, 0.6, m.w)) * smoothstep(0.36, 0.48, up + j.x * rag * 0.2) * dry * (1.0 - wood * 0.92);
    return Kind(wood, rock, snow, 1.0 - dry, town, smoothstep(0.4, 0.55, more.w) * dry, smoothstep(0.4, 0.55, more.x) * dry, smoothstep(0.4, 0.55, more.y) * dry);
}

/// Open and bare ground in this land's colours.
fn bare(k: Kind) -> vec3f {
    return mix(mix(mix(f.grassA.rgb, f.scrubA.rgb, k.scrub), f.sandA.rgb, k.sand), f.rockA.rgb, k.rock * (1.0 - k.sand * 0.8));
}

/// One flat colour for each kind of ground, as card and paint have.
fn coloured(k: Kind) -> vec3f {
    var c = mix(bare(k), f.paving.rgb, k.town);
    c = mix(c, f.lawn.rgb, k.lawn);
    c = mix(c, f.forestA.rgb, k.wood);
    c = mix(c, f.inks[4].rgb, k.snow);
    return mix(c, f.water.rgb, k.water);
}

/// `facing` for a style; every slope is alike without hill shading.
fn sloped(n: vec3f) -> f32 { return mix(0.7, facing(n), f.paint.y); }

struct Side {
    @builtin(position) at: vec4f,
    @location(0) p: vec3f,
    @location(1) @interpolate(flat) n: vec3f,
}

/// The four cut sides of the model, from the ground down to the table. Made
/// from their number alone: 256 pieces a side.
@vertex fn side_v(@builtin(vertex_index) i: u32) -> Side {
    let piece = i / 6u;
    let k = i % 6u;
    let face = piece / 256u;
    let along = (f32(piece % 256u) + select(0.0, 1.0, k == 1u || k == 3u || k == 4u)) / 256.0 * 2.0 - 1.0;
    let q = select(select(select(vec2f(-1.0, along), vec2f(1.0, along), face == 1u), vec2f(along, -1.0), face == 2u), vec2f(along, 1.0), face == 3u);
    let n = select(select(select(vec3f(-1.0, 0.0, 0.0), vec3f(1.0, 0.0, 0.0), face == 1u), vec3f(0.0, 0.0, -1.0), face == 2u), vec3f(0.0, 0.0, 1.0), face == 3u);
    let xz = q * f.ground.xy * EDGE;
    let p = vec3f(xz.x, select(FLOOR, shade(xz).y, k == 2u || k == 4u || k == 5u), xz.y);
    return Side(f.clip * vec4f(p, 1.0), p, n);
}

/// What grows on it, then two layers of soil.
@fragment fn side_f(v: Side) -> Solid {
    let l = 0.62 + 0.38 * max(0.0, dot(normalize(v.n.xz), normalize(f.sun.xz)));
    let deep = shade(v.p.xz).y - v.p.y;
    let wave = noise(vec3f(v.p.x * 0.6, 0.2, v.p.z * 0.6)).x - 0.5;
    let k = kind(v.p.xz * 0.998, 1.0, 0.0);
    let soil = mix(f.inks[2].rgb, f.inks[3].rgb, step(0.16 + wave * 0.16, deep));
    let top = mix(coloured(k) * 0.85, f.water.rgb * 0.75, k.water);
    return solid(mix(top, soil, step(0.035, deep) * (1.0 - k.water * (1.0 - step(0.10, deep)))) * l, 1.0, v.p);
}

/// Behind a drawing its paper, with a wash for the sky that stays where it is
/// while the ground turns. Behind a model the table, which turns into a wall,
/// and the model's shade on it.
fn backdrop(d: vec3f, uv: vec2f) -> vec3f {
    if (isInk()) {
        let up = 1.0 - uv.y / 0.46;
        let wobble = (noise(vec3f(uv.x * 1.1, 0.3, uv.y * 0.7)).x - 0.5) * 0.07 + (noise(vec3f(uv.x * 6.0, 0.8, uv.y * 3.0)).y - 0.5) * 0.03;
        return f.inks[0].rgb * mix(vec3f(1.0), f.inks[4].rgb, 0.75 * smoothstep(0.25, 0.8, up + wobble * 1.6) * (0.5 + 0.5 * noise(vec3f(uv * 2.0, 0.2)).x));
    }
    var c = mix(f.inks[0].rgb, f.inks[1].rgb, smoothstep(-0.75, 0.25, d.y));
    if (d.y < -0.02) {
        let q = f.eye.xyz + d * ((FLOOR - f.eye.y) / d.y);
        let away = max(abs(q.xz + normalize(f.sun.xz) * 0.35) - f.ground.xy * EDGE, vec2f(0.0));
        c *= 1.0 - 0.45 * exp(-length(away) * 1.9);
    }
    return c;
}

fn land(p: vec3f) -> Solid {
    let e = abs(p.xz) / f.ground.xy;
    let far = max(e.x, e.y);
    let s = shade(p.xz);
    let n = vec3f(s.z, sqrt(max(0.0, 1.0 - s.z * s.z - s.w * s.w)), s.w);
    let uv = p.xz / f.ground.xy * 0.5 + 0.5;
    let feet = textureSample(feetT, held, uv).r;
    let baked = textureSample(lightT, held, uv).rg;
    let open = textureSample(colourT, held, uv).a;
    let reach = lit(vec3f(p.x, s.y + 0.012, p.z)) * under(p);
    if (!isInk()) {
        if (far > EDGE) { discard; }
        let k = kind(p.xz, n.y, 0.35);
        let own = coloured(k);
        var l = mix(f.inks[1].rgb * 0.42, vec3f(1.04, 1.0, 0.94), clamp(sloped(n) * 1.25, 0.0, 1.0) * mix(0.12, 1.0, reach));
        l = mix(l, max(l, mix(vec3f(0.60, 0.70, 0.86), vec3f(1.0), 0.6 * reach)), k.snow);
        // A thin glaze on the water.
        let shine = pow(max(0.0, dot(reflect(normalize(p - f.eye.xyz), vec3f(0.0, 1.0, 0.0)), normalize(f.disc.xyz + vec3f(0.0, 0.3, 0.0)))), 6.0) * k.water;
        return solid(own * l * mix(1.0, depth(open, feet, own), 0.6) + shine * 0.25, 1.0, p);
    }
    let k = kind(p.xz, n.y, 1.2);
    let wet = noise(vec3f(p.xz * 0.8, 0.45)).x * 0.6 + noise(vec3f(p.xz * 3.1, 0.15)).y * 0.4;
    let pool = 0.45 + 1.1 * wet;
    var c = mix(vec3f(1.0), bare(k), (0.35 + 0.65 * wet) * (1.0 - k.snow) * (1.0 - k.water));
    c = mix(c, f.paving.rgb, k.town);
    c *= mix(vec3f(1.0), f.inks[2].rgb, max(k.wood, k.lawn * 0.6) * pool * 0.85);
    c *= mix(vec3f(1.0), f.water.rgb, k.water * (0.55 + 0.45 * wet));
    // Colour gathers where a wash dries.
    c *= 1.0 - 0.22 * clamp(4.0 * k.wood * (1.0 - k.wood) + 4.0 * k.water * (1.0 - k.water), 0.0, 1.0);
    c *= f.inks[0].rgb * mix(f.inks[3].rgb, vec3f(1.0), mix(0.45 * k.snow, 1.0, reach * mix(0.4, 1.0, feet)));
    // The steeper and darker a slope, the wider the pen's strokes on it.
    let steep = smoothstep(0.985, 0.80, n.y) * f.paint.y;
    let dark = clamp((1.0 - facing(n) * 1.25) * 0.62 + steep * 0.22 - 0.10, 0.0, 0.78) * steep * (1.0 - k.water) * mix(1.0, 0.45, k.wood);
    let hatch = mix(baked.y, baked.x, smoothstep(0.0035, 0.008, distance(p, f.eye.xyz) * f.size.w));
    c = mix(c, f.inks[1].rgb, smoothstep(-0.10, 0.10, hatch - (1.0 - dark)) * 0.88);
    // The sheet ends in a torn edge, not in a line.
    return solid(c, 1.0 - smoothstep(0.925, 0.935, far + (noise(vec3f(p.xz * 1.4, 0.8)).x - 0.5) * 0.045), p);
}

/// Trees and stones. `open` is as in `Tree`.
fn stood(own: vec3f, l: vec3f, open: f32, p: vec3f) -> Solid {
    let e = abs(p.xz) / f.ground.xy;
    if (max(e.x, e.y) > EDGE) { discard; }
    let t = clamp(dot(l, vec3f(0.34)) / max(f.sun.w * 0.62, 0.1), 0.0, 1.0);
    if (isInk()) {
        let c = f.inks[0].rgb * own;
        return solid(mix(mix(c, f.inks[1].rgb, 0.80), c, smoothstep(0.38, 0.5, t)), 1.0, p);
    }
    return solid(own * mix(vec3f(0.42, 0.44, 0.52), vec3f(1.08), t) * mix(0.78, 1.08, clamp((open - 0.4) / 0.86, 0.0, 1.0)), 1.0, p);
}

/// Lifts, landmarks and walls. `up` is how high on it, 0 to 1; `glass` a window.
fn thing(own: vec3f, n: vec3f, up: f32, glass: f32, p: vec3f) -> Solid {
    let e = abs(p.xz) / f.ground.xy;
    if (max(e.x, e.y) > EDGE - 0.003) { discard; }
    let t = facing(n) * mix(0.35, 1.0, lit(p + vec3f(0.0, 0.03, 0.0))) * under(p);
    if (isInk()) {
        let c = f.inks[0].rgb * mix(vec3f(1.0), own, 0.55) * mix(f.inks[3].rgb, vec3f(1.0), smoothstep(0.15, 0.5, t));
        return solid(mix(c, f.inks[1].rgb, 0.5 * glass), 1.0, p);
    }
    return solid(own * mix(vec3f(0.50, 0.51, 0.60), vec3f(1.03), clamp(t * 1.3, 0.0, 1.0)) * mix(0.80, 1.0, smoothstep(0.0, 0.5, up)), 1.0, p);
}

fn house(v: Block, roof: f32) -> Solid {
    let far = smoothstep(0.004, 0.016, distance(v.p, f.eye.xyz) * f.size.w);
    let grid = vec2f(dot(v.p.xz, vec2f(-v.n.z, v.n.x)) / f.ground.w / 6.5, v.p.y / f.ground.w / 6.0);
    let q = abs(fract(grid) - 0.5);
    let glass = (1.0 - roof) * smoothstep(0.32, 0.26, q.x) * smoothstep(0.28, 0.22, q.y) * smoothstep(0.5, 0.2, max(fwidth(grid.x), fwidth(grid.y)));
    var c = mix(mix(f.wallA.rgb, f.wallB.rgb, mix(v.tone / 7.0, 0.4, far * 0.6)), f.roof.rgb, roof);
    c = mix(c, vec3f(0.96, 0.97, 1.0), f.clouds.w * roof);
    // A model's houses are blocks without windows.
    return thing(c, v.n, v.up, select(0.0, glass, isInk()), v.p);
}

/// A trail or a street, in the light of the ground it lies on.
fn path(c: vec3f, p: vec3f) -> vec3f {
    return c * mix(select(vec3f(0.78, 0.80, 0.90), vec3f(0.86), isInk()), vec3f(1.0), lit(p + vec3f(0.0, 0.015, 0.0)));
}

/// The run: a painted cord on a model, a brush stroke of two tones on paper.
fn run(own: vec3f, n: vec3f) -> vec3f {
    let t = facing(n);
    if (isInk()) { return own * mix(0.86, 1.04, smoothstep(0.35, 0.45, t)); }
    return own * (0.80 + 0.32 * t) + 0.10 * smoothstep(0.80, 0.98, t);
}

fn nearer(uv: vec2f) -> vec2f { return textureSampleLevel(nearT, held, uv, 0.0).xy; }

/// How much of a ridge or a corner is here. One over the distance is a plane on
/// the screen wherever the ground is one, so only a real bend or gap shows.
fn outline(uv: vec2f, wide: f32) -> f32 {
    let px = wide * f.paint.w / f.size.xy;
    let c = nearer(uv);
    let l = nearer(uv - vec2f(px.x, 0.0));
    let r = nearer(uv + vec2f(px.x, 0.0));
    let u = nearer(uv - vec2f(0.0, px.y));
    let d = nearer(uv + vec2f(0.0, px.y));
    let most = max(c, max(max(l, r), max(u, d)));
    // Words and the run have edges of their own.
    let free = 1.0 - smoothstep(0.0, 0.03, most.y);
    return free * (abs(l.x + r.x - 2.0 * c.x) + abs(u.x + d.x - 2.0 * c.x)) / max(most.x, 0.5 / f.look.w);
}

/// The last pass of both: a drawing gets its outlines, from a hand that shakes
/// a little, and the tooth of its paper; a model only darker corners.
@fragment fn print_f(v: Whole) -> @location(0) vec4f {
    let c = textureSampleLevel(solidT, held, v.uv, 0.0).rgb;
    let q = v.uv - 0.5;
    if (!isInk()) { return vec4f(c * (1.0 - dot(q, q) * 0.25), 1.0); }
    let point = v.at.xy / f.paint.w;
    let shake = (vec2f(grain(point * 0.09), grain(point * 0.09 + 50.0)) - 0.5) * 2.2 * f.paint.w / f.size.xy;
    let o = outline(v.uv + shake, 0.65) * (0.55 + 0.6 * grain(point * 0.05 + 7.0));
    let calm = 1.0 - clamp(nearer(v.uv).y, 0.0, 1.0);
    return vec4f(mix(c * (0.955 + 0.07 * grain(point * 1.1)), f.inks[1].rgb, 0.9 * smoothstep(0.045, 0.16, o) * calm), 1.0);
}

// MARK: snow, dust and pollen in the air

struct Flake {
    @builtin(position) at: vec4f,
    @location(0) q: vec2f,
    @location(1) colour: vec4f,
    @location(2) far: f32,
}

/// A box of air in front of the camera, full of specks that stay where they are
/// in the scene when the camera moves: one that leaves on one side comes in on
/// the other. Each is a pure function of its number and the time, so a film's
/// pictures can be made in any order.
@vertex fn flake_v(@builtin(vertex_index) i: u32, @builtin(instance_index) n: u32) -> Flake {
    let k = f32(n);
    // Evenly spread by golden steps, so none clump, then shaken a little.
    let r = fract(vec4f(0.8566749, 0.7338919, 0.6287067, 0.5385972) * k + 0.13 * sin(vec4f(12.9, 78.2, 37.7, 93.1) * k));
    let box = clamp(f.look.w * 0.9, 3.0, 9.0);
    let middle = f.eye.xyz + normalize(f.ahead.xyz) * box * 0.5;
    let t = f.eye.w;
    let sway = vec3f(sin(t * (0.5 + r.w) + k), 0.0, cos(t * (0.4 + r.x) + k * 1.3)) * 0.05;
    let gone = vec3f(f.flakes.z, -f.flakes.y, f.flakes.z * 0.4) * t * (0.7 + 0.6 * r.w) + sway;
    let o = fract(r.xyz + (gone - middle) / box) - 0.5;
    let p = middle + o * box;
    let far = dot(p - f.eye.xyz, normalize(f.ahead.xyz));
    let q = array<vec2f, 4>(vec2f(-1.0, -1.0), vec2f(1.0, -1.0), vec2f(-1.0, 1.0), vec2f(1.0, 1.0))[i & 3u];
    var c = f.clip * vec4f(p, 1.0);
    // In pixels: a near one is soft and wide, a far one never smaller than it can be drawn.
    let wide = f.flakes.w * (0.6 + 0.8 * r.w) / max(far, 0.2) / f.size.w;
    let shown = clamp(wide, 0.9, 7.0 * f.paint.w);
    let rim = 1.0 - smoothstep(0.36, 0.5, max(abs(o.x), max(abs(o.y), abs(o.z))));
    let d = normalize(p - f.eye.xyz);
    let glow = pow(max(0.0, dot(d, f.disc.xyz)), 5.0) * f.flakeC.w;
    var a = f.flakes.x * rim * smoothstep(0.25, 0.9, far) * min(1.0, wide / 0.9) * mix(1.0, 0.45, smoothstep(2.5, 7.0, shown / f.paint.w));
    a *= mix(0.55, 1.0, lit(p)) * (0.75 + glow);
    if (far < 0.2 || a < 0.01) { c = vec4f(2.0, 2.0, 2.0, 1.0); }
    c = vec4f(c.xy + q * shown * 2.0 / f.size.xy * c.w, c.zw);
    return Flake(c, q, vec4f(mix(f.flakeC.rgb * 0.8, f.flakeC.rgb * (1.0 + 0.5 * glow), lit(p)), min(a, 0.95)), length(p - f.eye.xyz));
}

@fragment fn flake_f(v: Flake) -> @location(0) vec4f {
    let near = textureSampleLevel(nearT, held, v.at.xy / f.size.xy, 0.0).x;
    // Behind a hill, a tree or the line.
    let clear = smoothstep(-0.02, 0.10, 1.0 / max(near, 1e-4) - v.far);
    return vec4f(v.colour.rgb, v.colour.a * clear * smoothstep(1.0, 0.35, length(v.q)));
}

// MARK: words and numbers over a film

struct Card {
    @builtin(position) at: vec4f,
    @location(0) uv: vec2f,
    @location(1) colour: vec4f,
    @location(2) kind: vec2f,
}

@vertex fn card_v(@location(0) a: vec4f, @location(1) colour: vec4f, @location(2) kind: vec2f) -> Card {
    let q = a.xy * f.paint.w / f.size.xy;
    return Card(vec4f(q.x * 2.0 - 1.0, 1.0 - q.y * 2.0, 0.0, 1.0), a.zw, colour, kind);
}

/// 0 letters, 1 the soft dark behind them, 2 plain, 3 a line (`uv` is how far
/// from its middle, and half its width), 4 a dot (`kind.y` its radius).
@fragment fn card_f(v: Card) -> @location(0) vec4f {
    let w = textureSample(wordsT, held, v.uv).rg;
    var a = 1.0;
    if (v.kind.x < 0.5) { a = w.x; }
    else if (v.kind.x < 1.5) { a = w.y; }
    else if (v.kind.x < 2.5) { a = 1.0; }
    else if (v.kind.x < 3.5) { a = clamp((v.uv.y - abs(v.uv.x)) * f.paint.w + 0.5, 0.0, 1.0); }
    else { a = clamp((v.kind.y - length(v.uv)) * f.paint.w + 0.5, 0.0, 1.0); }
    return vec4f(v.colour.rgb, v.colour.a * a);
}
