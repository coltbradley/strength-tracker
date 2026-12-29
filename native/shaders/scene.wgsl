// The run's 3D scene: ground, woods, trails, names, the line, clouds and light
// (ST-179). This is the source; native/scripts/shaders.sh writes the Metal the
// app loads from it. Names in `Frame` match SceneFrame.swift, in this order.
//
// Drawn in five passes: the solid things, the air at half size, that air
// softened, the light drawn out from the sun, and all of it together. The line
// and every name are among the solid things, so clouds and fog cover them.
//
// Two looks are made of something else than light and air: ink and wash on
// paper, a model on a table, a painting and hills of paper (`style.x`). They share the ground, the plants,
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
    route: vec4f,      // the middle of the run east and south, how far it reaches from there, how long it is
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
    style: vec4f,      // 0 light and air, 1 ink and wash, 2 a model, 3 paint, 5 a summer's day; how much clouds shade a model; paint: how much its strokes differ, and how many there are
    inks: array<vec4f, 5>, // ink: the paper, the ink, the washes of woods, of shade and of the sky; model: the table, the wall behind it, two layers of soil, snow; paint: see there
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
    // Paper needs the height its sheets are cut from, and where they are.
    if (isPaper()) { return Baked(vec4f(a, 1.0), vec4f((high(xz) + LOWEST) / deepest(), textureSampleLevel(coverT, held, v.uv, 0.0).x, 0.0, 1.0)); }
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
    // Under its leaves, and lower beside the run.
    let less = select(1.0, 0.82 * lowered(select(f.shapes[max(shape, 1u) - 1u].w, (f.plantB.x + f.plantA.w) * f.plantB.z, shape == 0u) * place.w, kind.w), isPaint());
    let p = place.xyz + local * size * stretch * less;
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
    if (isStyled()) { return thing(v.colour, normalize(v.n), 1.0, select(0.0, -1.0, isPaint()), v.p); }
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
        // In paint a dry stroke, with gaps.
        let dry = select(1.0, mix(0.25, 1.0, smoothstep(0.34, 0.56, grain(v.p.xz * 24.0) * 0.6 + grain(v.p.xz * 65.0) * 0.4)), isPaint());
        let e = abs(v.p.xz) / f.ground.xy;
        return solid(path(c.rgb, v.p), dry * c.a * v.faint * soft * (1.0 - step(EDGE - 0.005, max(e.x, e.y))), v.p);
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
@vertex fn block_v(@location(0) a: vec4f) -> Block { return blocked(a); }

fn blocked(a: vec4f) -> Block {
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
    if (isPaper()) {
        // The sheets' edges, as long as there is room between them.
        let ply = plies(distance(v.p, f.eye.xyz));
        let wide = fwidth(v.p.y / ply.x);
        if (v.p.y > sheet(v.p.xz, ply)) { discard; }
        let line = smoothstep(1.0 - min(0.9, wide * 3.0), 1.0, abs(fract(v.p.y / ply.x) - 0.5) * 2.0) * smoothstep(0.55, 0.3, wide);
        return solid(f.inks[2].rgb * l * (1.0 - 0.35 * line), 1.0, v.p);
    }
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
    if (isPaint()) { return heaven(d); }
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
    let edge = 1.0 - smoothstep(0.925, 0.935, far + (noise(vec3f(p.xz * 1.4, 0.8)).x - 0.5) * 0.045);
    if (isPaint()) {
        let c = textureSample(colourT, held, uv).rgb * footed(uv);
        // Water keeps more of its own colour in the haze.
        return solid(mix(airy(c, p), c, 0.7 * textureSample(lightT, held, uv).z), edge, p);
    }
    let reach = lit(vec3f(p.x, s.y + 0.012, p.z)) * under(p);
    if (isPaper()) {
        let ply = plies(distance(p, f.eye.xyz));
        let blur = smoothstep(0.30, 0.55, fwidth(p.y / ply.x));
        if (far > EDGE) { discard; }
        return paper(p, ply, blur);
    }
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
    return solid(c, edge, p);
}

/// Trees and stones. `open` is as in `Tree`.
fn stood(own: vec3f, l: vec3f, open: f32, p: vec3f) -> Solid {
    let e = abs(p.xz) / f.ground.xy;
    if (max(e.x, e.y) > select(EDGE, 0.92, isPaint())) { discard; }
    let t = clamp(dot(l, vec3f(0.34)) / max(f.sun.w * 0.62, 0.1), 0.0, 1.0);
    if (isInk()) {
        let c = f.inks[0].rgb * own;
        return solid(mix(mix(c, f.inks[1].rgb, 0.80), c, smoothstep(0.38, 0.5, t)), 1.0, p);
    }
    if (isPaint()) { return solid(airy(oiled(own, t * 0.8, 0.55, f.clouds.w * 0.2, 0.6, 0.0) * mix(0.55, 0.85, clamp((open - 0.4) / 0.86, 0.0, 1.0)), p), 1.0, p); }
    return solid(own * mix(vec3f(0.42, 0.44, 0.52), vec3f(1.08), t) * mix(0.78, 1.08, clamp((open - 0.4) / 0.86, 0.0, 1.0)), 1.0, p);
}

/// Lifts, landmarks and walls. `up` is how high on it, 0 to 1; `glass` a window,
/// below 0 what stands alone.
fn thing(own: vec3f, n: vec3f, up: f32, glass: f32, p: vec3f) -> Solid {
    let e = abs(p.xz) / f.ground.xy;
    if (max(e.x, e.y) > EDGE - 0.003) { discard; }
    let t = facing(n) * mix(0.35, 1.0, lit(p + vec3f(0.0, 0.03, 0.0))) * under(p);
    if (isInk()) {
        let c = f.inks[0].rgb * mix(vec3f(1.0), own, 0.55) * mix(f.inks[3].rgb, vec3f(1.0), smoothstep(0.15, 0.5, t));
        return solid(mix(c, f.inks[1].rgb, 0.5 * glass), 1.0, p);
    }
    if (isPaint()) {
        // A landmark stands in the light whatever side the sun is on; its sides
        // still differ.
        let sun = select(t, 0.46 + 0.54 * clamp(facing(n), 0.0, 1.0), glass < 0.0 && f.clouds.w < 0.5);
        return solid(airy(walled(own, n, up, max(glass, 0.0), p, sun), p), 1.0, p);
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
    return thing(c, v.n, v.up, select(0.0, glass, isInk() || isPaint()), v.p);
}

/// A trail or a street, in the light of the ground it lies on.
fn path(c: vec3f, p: vec3f) -> vec3f {
    if (isPaint()) { return airy(c * mix(vec3f(0.62, 0.66, 0.84), vec3f(1.0), lit(p + vec3f(0.0, 0.015, 0.0))), p); }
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

/// The last pass of these: a painting gets light round its edges; a drawing gets its outlines, from a hand that shakes
/// a little, and the tooth of its paper; a model only darker corners.
@fragment fn print_f(v: Whole) -> @location(0) vec4f {
    let c = textureSampleLevel(solidT, held, v.uv, 0.0).rgb;
    let q = v.uv - 0.5;
    let point = v.at.xy / f.paint.w;
    if (isPaint()) { return vec4f(rimmed(v.uv, point, c) * (1.0 - dot(q, q) * 0.30) * (1.0 + (grain(point * 0.9) - 0.5) * 0.05), 1.0); }
    // Between two sheets of paper far apart lies a little shade.
    if (isPaper()) { return vec4f(c * (1.0 - 0.25 * smoothstep(0.05, 0.5, outline(v.uv, 0.6)) * (1.0 - nearer(v.uv).y)) * (1.0 - dot(q, q) * 0.25), 1.0); }
    if (!isInk()) { return vec4f(c * (1.0 - dot(q, q) * 0.25), 1.0); }
    let shake = (vec2f(grain(point * 0.09), grain(point * 0.09 + 50.0)) - 0.5) * 2.2 * f.paint.w / f.size.xy;
    let o = outline(v.uv + shake, 0.65) * (0.55 + 0.6 * grain(point * 0.05 + 7.0));
    let calm = 1.0 - clamp(nearer(v.uv).y, 0.0, 1.0);
    return vec4f(mix(c * (0.955 + 0.07 * grain(point * 1.1)), f.inks[1].rgb, 0.9 * smoothstep(0.045, 0.16, o) * calm), 1.0);
}

// MARK: paper
//
// Hills cut from sheets of card, `style.z` of them to the highest ground. The
// ground's own mesh is the shell over them. Its colours go by height: open
// ground for the lowest sheets, then scrub, then rock, then sand. The inks: the
// table, the wall, the sheets' edges, shade, snow.

fn isPaper() -> bool { return f.style.x > 3.5 && f.style.x < 4.5; }

/// The heights in the baked picture, 0 to 1, begin so far under the model's 0.
const LOWEST = 0.2;
fn deepest() -> f32 { return f.ground.z * 1.05 + 2.0 * LOWEST; }

/// The ground's height without the corners of its cells: four samples. Only for
/// the baked picture, which has it in one.
fn high(xz: vec2f) -> f32 {
    let n = f.steps.zw;
    let p = clamp((xz / f.ground.xy * 0.5 + 0.5) * (n - 1.0), vec2f(1.0), n - 2.0);
    let i = floor(p);
    let t = p - i;
    let w0 = (1.0 - t) * (1.0 - t) * (1.0 - t) / 6.0;
    let w1 = (4.0 - 6.0 * t * t + 3.0 * t * t * t) / 6.0;
    let w3 = t * t * t / 6.0;
    let g0 = w0 + w1;
    let g1 = 1.0 - g0;
    let a = (i - 0.5 + w1 / g0) / n;
    let b = (i + 1.5 + w3 / g1) / n;
    return mix(mix(textureSampleLevel(shadeT, held, vec2f(b.x, b.y), 0.0).y, textureSampleLevel(shadeT, held, vec2f(a.x, b.y), 0.0).y, g0.x),
               mix(textureSampleLevel(shadeT, held, vec2f(b.x, a.y), 0.0).y, textureSampleLevel(shadeT, held, a, 0.0).y, g0.x), g0.y);
}

fn thick() -> f32 { return f.ground.z / f.style.z; }

/// How thick the sheets are drawn at a distance, and how far every other one of
/// them has sunk into the one below, 0 to 1: where a step would be lower than
/// this many pixels two of them become one, slowly, so that nothing flickers.
fn plies(distance_: f32) -> vec2f {
    let o = log2(max(1.0, 2.4 * distance_ * f.size.w / thick()));
    return vec2f(thick() * exp2(floor(o)), smoothstep(0.0, 1.0, fract(o)));
}

/// The top of the sheet at a place.
fn sheet(xz: vec2f, ply: vec2f) -> f32 {
    let b = textureSampleLevel(lightT, held, xz / f.ground.xy * 0.5 + 0.5, 0.0).xy;
    let h = b.x * deepest() - LOWEST + 2.0 * f.ground.w;
    let i = floor(h / ply.x);
    let cut = (i - ply.y * abs(i % 2.0)) * ply.x;
    // A groomed run is one smooth band of paper, however it lies on the slope.
    return mix(cut, h - 0.5 * ply.x, f.clouds.w * smoothstep(0.56, 0.44, b.y));
}

/// From the shell the ray goes on until it is in a sheet, so the steps are
/// real, with edges that hide what is behind them. `blur` is 1 where a slope
/// seen from its side has more steps than pixels: there is only their mean.
fn paper(p: vec3f, ply: vec2f, blur: f32) -> Solid {
    let step_ = ply.x;
    let d = normalize(p - f.eye.xyz);
    let most = step_ * (2.4 + 1.2 * ply.y) / max(-d.y, 0.22);
    var near = 0.0;
    // Over the edge of the last sheet there is only its rim.
    var far = 0.0;
    if (blur < 1.0) {
        for (var k = 1; k <= 12; k++) {
            let t = most * f32(k) / 12.0;
            if (p.y + d.y * t < sheet(p.xz + d.xz * t, ply)) { far = t; break; }
            near = t;
        }
        near = min(near, far);
        for (var k = 0; k < 5; k++) {
            let t = (near + far) * 0.5;
            if (p.y + d.y * t < sheet(p.xz + d.xz * t, ply)) { far = t; } else { near = t; }
        }
    }
    let q = p + d * far;
    let uv = q.xz / f.ground.xy * 0.5 + 0.5;
    let top = sheet(q.xz, ply);
    let s = shade(q.xz);
    let k = kind(q.xz, 1.0, 0.0);
    // Water is one sheet.
    let dry_ = 1.0 - k.water;
    // Met at once is on top: only further on can it be an edge.
    let cut = mix(smoothstep(0.05, 0.12, (top - q.y) / step_) * step(most / 200.0, far), 0.35, blur) * (1.0 - textureSampleLevel(coverT, held, uv, 0.0).z);
    let share = clamp(top / max(f.ground.z, 0.01), 0.0, 1.0) * 3.0;
    var c = mix(mix(mix(f.grassA.rgb, f.scrubA.rgb, clamp(share, 0.0, 1.0)), f.rockA.rgb, clamp(share - 1.0, 0.0, 1.0)), f.sandA.rgb, clamp(share - 2.0, 0.0, 1.0));
    // A town stands on card of its own colour; under snow it is as white as the rest.
    c = mix(c, f.paving.rgb, k.town * (1.0 - k.snow));
    c = mix(c, f.lawn.rgb, k.lawn);
    c = mix(c, f.forestA.rgb, k.wood * 0.86);
    c = mix(c, f.water.rgb, k.water);
    // Every other sheet is a little darker.
    c *= 1.0 + 0.06 * (step(0.5, fract(top / step_ * 0.5 + 0.1)) - 0.5) * dry_ * (1.0 - ply.y) * step(step_, thick() * 1.01) * (1.0 - blur);
    // Shade from the sheets above it: near and dark at their foot, soft further out.
    let sun = normalize(f.sun.xz);
    var dark = 0.3;
    var close = 1.5;
    if (blur < 1.0 && dry_ > 0.0) {
        var most_ = 0.0;
        var round_ = 0.0;
        for (var i = 0; i < 6; i++) {
            let t = step_ * (0.2 + 0.42 * f32(i));
            let rise = sheet(q.xz + sun * t, ply) - top;
            most_ = max(most_, smoothstep(0.0, 0.5, rise / step_ - t / step_ * 0.42) * (1.0 - f32(i) / 7.5));
            let a = f32(i) * 1.0472 + 0.4;
            round_ += clamp((sheet(q.xz + vec2f(cos(a), sin(a)) * step_ * 0.55, ply) - top) / step_, 0.0, 1.0);
        }
        dark = mix(most_, dark, blur);
        close = mix(round_, close, blur);
    }
    let reach = lit(vec3f(q.x, q.y + 0.02, q.z)) * under(q);
    var l = (1.0 - 0.48 * dark * dry_) * (1.0 - 0.30 * close / 6.0 * dry_) * mix(1.0, mix(0.66, 1.0, reach), f.paint.y);
    l *= mix(1.0, 0.62 + 0.75 * sloped(vec3f(s.z, sqrt(max(0.0, 1.0 - s.z * s.z - s.w * s.w)), s.w)), 0.55);
    l = mix(l, max(l, 0.55 + 0.45 * l), k.snow * (1.0 - k.wood));
    let shaded = mix(f.inks[3].rgb, vec3f(1.0), clamp(l, 0.0, 1.0));
    let tooth = noise(vec3f(q.xz * 5.1, 0.4)).y * 0.5 + noise(vec3f(q.z * 18.9, 0.7, q.x * 18.9)).y * 0.5;
    let fall = normalize(s.zw + vec2f(1e-4, 0.0));
    let edge = mix(c, f.inks[2].rgb, mix(0.55, 0.22, k.wood)) * mix(f.inks[3].rgb, vec3f(1.0), clamp(0.55 + 0.45 * dot(fall, sun), 0.0, 1.0) * mix(0.75, 1.0, reach));
    return solid(mix(c * shaded * (0.97 + 0.06 * tooth), edge, cut), 1.0, q);
}

// MARK: painted by hand
//
// Every stroke belongs to a place: on the ground, on a tree or on a wall. It
// turns with it, is hidden by what stands before it, and keeps its colour. Most
// of the ground's are painted once into the levels of its picture, each level
// with strokes of its own as long as the others on the screen, so from any
// distance a picture reads them for nothing. The strokes made anew for every
// picture stand on the ground near the camera and break the ridges' outlines.
// `style.z` is how much their colours vary, `style.w` how many there are, 0 to 1.
// The inks: shade, the sky's light in it, the haze, the sun's glow, snow.

fn isPaint() -> bool { return f.style.x > 2.5 && f.style.x < 3.5; }

/// Four numbers, 0 to 1, for a cell of the ground.
fn die(c: vec2i, k: i32) -> vec4f {
    var v = vec4u(bitcast<u32>(c.x), bitcast<u32>(c.y), bitcast<u32>(k), 77u) * 1664525u + 1013904223u;
    v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
    v = v ^ (v >> vec4u(16u));
    v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
    return vec4f(v >> vec4u(8u)) / 16777216.0;
}

fn luma(c: vec3f) -> f32 { return dot(c, vec3f(0.25, 0.6, 0.15)); }

/// A paint in this light: two planes with a hard edge and a burning colour along
/// it, the shade cool and lit by the sky from the other side. `t` is the sun on
/// it, `up` how far it faces the sky's light.
fn oiled(own: vec3f, t: f32, up: f32, snow: f32, wood: f32, burn: f32) -> vec3f {
    let sky = mix(f.inks[0].rgb, f.inks[1].rgb, smoothstep(0.25, 0.8, up));
    let cool = mix(own * vec3f(0.30, 0.44, 0.62), sky, mix(mix(0.46, 0.20, wood), 0.66, snow)) * mix(0.72, 1.20, up);
    let warm = min(own * vec3f(1.22, 1.03, 0.78) + 0.05 * f.inks[3].rgb, vec3f(1.0));
    var c = mix(cool, mix(warm * vec3f(0.80, 0.72, 0.74), warm, smoothstep(0.50, 0.58, t)), smoothstep(0.27, 0.32, t));
    c = mix(c, f.trailEdge.rgb * (0.5 + luma(own)), 0.50 * burn * smoothstep(0.24, 0.29, t) * smoothstep(0.40, 0.33, t));
    return mix(c, min(c * 1.12 + 0.12 * f.inks[3].rgb, vec3f(1.0)), smoothstep(0.80, 0.88, t));
}

/// The same paint mixed a little differently: lighter or darker, warmer or
/// cooler, and now and then a fleck of another colour.
fn varied(c: vec3f, d: vec3f, much: f32) -> vec3f {
    let warm = (d.y - 0.5) * much;
    var o = c * (1.0 + (d.x - 0.5) * 0.75 * much) * vec3f(1.0 + 0.34 * warm, 1.0 + 0.06 * warm, 1.0 - 0.46 * warm);
    o = mix(o, mix(f.inks[3].rgb, f.inks[0].rgb, step(0.5, d.x)), 0.34 * much * smoothstep(0.90, 0.94, d.z));
    return min(o, vec3f(1.0));
}

/// Haze that glows between the ridges, thicker low down; what is near is dark.
fn airy(c: vec3f, p: vec3f) -> vec3f {
    let by = distance(p, f.eye.xyz) - f.look.w;
    let low = 1.0 - clamp(p.y / max(f.ground.z, 0.3), 0.0, 1.0);
    let a = 0.62 * smoothstep(-0.5, 9.0, by + 1.6 * low);
    let side = dot(normalize(p.xz - f.eye.xz), normalize(f.look.xz - f.eye.xz));
    return mix(c * mix(vec3f(0.72, 0.78, 0.92), vec3f(1.0), smoothstep(-5.0, -0.6, by)), mix(f.inks[1].rgb * 1.1, f.inks[2].rgb, smoothstep(0.90, 0.995, side)), a);
}

/// The middle of the plane a place lies in: the ground seen as a few flat faces.
fn plane(xz: vec2f, size: f32) -> vec2f {
    let q = xz / size;
    let i = vec2i(floor(q));
    var best = xz;
    var least = 9.0;
    for (var y = -1; y <= 1; y++) {
        for (var x = -1; x <= 1; x++) {
            let id = i + vec2i(x, y);
            let at = vec2f(id) + die(id, 9).xy;
            let l = distance(at, q);
            if (l < least) { least = l; best = at * size; }
        }
    }
    return best;
}

/// Less light at the foot of what stands here.
fn footed(uv: vec2f) -> vec3f { return pow(vec3f(mix(0.42, 1.0, textureSampleLevel(feetT, held, uv, 0.0).r)), vec3f(1.1, 1.0, 0.75)); }

/// How ragged the edges between grounds are. A piste's is a clean one.
fn ragged() -> f32 { return mix(0.8, 0.15, f.clouds.w); }

/// The ground's paint at a place: what grows there, in its light, darker and
/// cooler in hollows. The strokes take their colours from it.
fn pigment(xz: vec2f) -> vec3f {
    let s = shade(xz);
    let up = sqrt(max(0.0, 1.0 - s.z * s.z - s.w * s.w));
    let k = kind(xz, up, ragged());
    var own = coloured(k);
    let bare_ = (1.0 - k.wood) * (1.0 - k.snow) * (1.0 - k.water) * (1.0 - k.town);
    // A park or a hill with houses round it is green, and light.
    var round_ = 0.0;
    for (var i = 0; i < 8; i++) {
        let turn = f32(i) * 0.7853982;
        round_ += smoothstep(0.25, 0.5, textureSampleLevel(moreT, held, (xz + vec2f(cos(turn), sin(turn)) * 0.32) / f.ground.xy * 0.5 + 0.5, 0.0).z) * 0.125;
    }
    let park = smoothstep(0.35, 0.75, round_) * (1.0 - k.town) * (1.0 - k.water) * (1.0 - k.snow) * (1.0 - k.sand);
    own = mix(own, f.lawn.rgb * mix(1.0, 0.72, k.wood), 0.85 * park);
    // Grass is never one green, nor rock one grey.
    let wide = noise(vec3f(xz * 0.55, 0.63)).x;
    own = mix(own, mix(f.rockA.rgb, f.lawn.rgb, step(0.5, wide)), 1.5 * abs(wide - 0.5) * bare_ * (1.0 - k.sand));
    let bend = (noise(vec3f(xz * 2.7, 0.21)).xy - 0.5) * 0.05;
    let open = textureSampleLevel(openT, held, corner(xz), 0.0).r;
    let left = depth(open, 1.0, own);
    // Its slope, simplified into planes.
    let m = mix(s.zw, (shade(plane(xz + bend, mix(0.62, 0.42, k.rock))).zw + shade(plane(xz - bend, 0.20)).zw) * 0.5, mix(0.80, 0.35, k.snow)) * mix(1.25, 1.0, k.snow);
    let n = vec3f(m.x, sqrt(max(0.05, 1.0 - dot(m, m))), m.y);
    let reach = smoothstep(0.42, 0.58, lit(vec3f(xz.x + bend.x, s.y + 0.012, xz.y + bend.y)));
    let t = mix(sloped(n) * 1.30 * mix(1.0, mix(0.10, 1.0, reach), f.paint.y), 0.60, 0.65 * park);
    var c = oiled(own * (0.88 + 0.24 * wide), mix(t, 0.62, k.water), clamp(0.5 - 0.9 * dot(n.xz, normalize(f.sun.xz)), 0.0, 1.0), k.snow, k.wood, 1.0 - 0.6 * k.snow);
    // Crests catch the light, and the valleys sink.
    c = mix(c, min(c * 1.35 + 0.16 * f.inks[3].rgb, vec3f(1.0)), smoothstep(0.79, 0.90, open) * mix(0.35, 0.9, reach) * (1.0 - 0.5 * k.wood));
    // The hairs of the brush that laid each plane in.
    c *= 0.86 + 0.28 * mix(strokes(xz, 1.0), strokes(xz, 0.45), 0.5) * (1.0 - 0.5 * k.snow);
    c *= pow(vec3f(min(left, 1.0)), mix(vec3f(1.25, 1.0, 0.72), vec3f(0.7, 0.5, 0.3), k.snow));
    // The glow of the sky lies on the water.
    return mix(c, f.water.rgb * (0.86 + 0.34 * noise(vec3f(xz.x * 0.35, 0.4, xz.y * 1.1)).x), k.water);
}

/// The first coat, and what a stroke must know of the ground under it: wood,
/// rock, water, snow.
@fragment fn coat_f(v: Whole) -> Baked {
    let xz = (v.uv * 2.0 - 1.0) * f.ground.xy;
    let s = shade(xz);
    let k = kind(xz, sqrt(max(0.0, 1.0 - s.z * s.z - s.w * s.w)), ragged());
    return Baked(vec4f(pigment(xz), 1.0), vec4f(k.wood, k.rock, k.water, k.snow));
}

/// The first coat again, for a smaller level of the picture.
@fragment fn thin_f(v: Whole) -> @location(0) vec4f { return textureSample(colourT, held, v.uv); }

/// One stroke on the ground, before it is on any screen.
struct Mark {
    middle: vec2f,
    /// Along it, half its length long.
    way: vec2f,
    thin: f32,
    colour: vec3f,
    seed: f32,
    /// Above 0.5 on open snow, below in the woods; the paint stays on its side.
    side: f32,
}

/// Of a cell of ground `long * GAP` wide, in one of its coats.
const GAP = 0.6;
fn mark(id: vec2i, key: i32, long: f32) -> Mark {
    let d = die(id, key);
    let more = die(id, key + 1000);
    let xz = (vec2f(id) + d.xy) * long * GAP;
    let s = shade(xz);
    let uv = xz / f.ground.xy * 0.5 + 0.5;
    let sort_ = textureSampleLevel(lightT, held, uv, 0.0);
    let piste = f.clouds.w * sort_.w * (1.0 - sort_.x) * (1.0 - sort_.z);
    // Down a slope; on level ground whichever way the hand went there. Wild
    // snow is dragged across it, a piste combed straight down.
    let hand = noise(vec3f(xz * 0.35, 0.9)).x * 12.0;
    let steep = length(s.zw);
    let fall = mix(s.zw, vec2f(-s.w, s.z), smoothstep(0.5, 0.8, sort_.w) * 0.8 * (1.0 - piste));
    var way = normalize(mix(vec2f(cos(hand), sin(hand)), fall / max(steep, 1e-3), mix(smoothstep(0.12, 0.35, steep), 1.0, step(0.5, piste) * step(0.02, steep))) + vec2f(1e-3, 0.0));
    way = mix(way, vec2f(1.0, 0.12), sort_.z);
    let turn = (d.z - 0.5) * mix(mix(1.5, 0.3, sort_.z), 0.12, piste);
    way = normalize(vec2f(way.x * cos(turn) - way.y * sin(turn), way.x * sin(turn) + way.y * cos(turn)));
    let half_ = long * 0.5 * (0.70 + 0.75 * d.w) * mix(1.0, 1.9, piste);
    let thin = mix(mix(mix(mix(mix(0.44, 0.72, sort_.x), 0.36, sort_.y), 0.30, sort_.w), 0.20, sort_.z), 0.13, piste) * (0.8 + 0.5 * more.w);
    // Its one colour is the first coat's close by, so the edges of light and
    // wood are broken as a hand breaks them.
    let near = uv + (more.yz - 0.5) * long * 0.14 * (1.0 - piste) / f.ground.xy;
    var own = textureSampleLevel(colourT, held, near, clamp(log2(long * 0.22 / (2.0 * f.ground.x) * f32(textureDimensions(colourT).x)), 0.0, 4.0)).rgb;
    // Light sky here and there in the water.
    let glint = step(0.93, more.y) * smoothstep(0.45, 0.65, noise(vec3f(xz * 0.5, 0.7)).x) * sort_.z;
    own = mix(own, f.inks[3].rgb, 0.35 * glint);
    let vary = f.style.z * (1.0 - 0.45 * sort_.w) * (1.0 - 0.7 * sort_.z) * (1.0 - 0.7 * piste);
    return Mark(xz, way * half_, thin, varied(own, vec3f(more.xy, more.z * (1.0 - piste) * (1.0 - sort_.z)), vary), d.z * 61.0 + d.w * 17.0, select(0.0, 1.0, piste > 0.5));
}

/// The shape a loaded brush leaves: hairs that run out at its end, a full start.
fn brush(q: vec2f, seed: f32) -> vec2f {
    let hair = grain(vec2f(q.y * 4.5 + seed, q.x * 0.9 + seed * 1.7));
    let rim = abs(q.y) + 0.30 * (grain(vec2f(q.x * 1.8 + seed, seed)) - 0.4);
    let end = abs(q.x) + (hair - 0.42) * select(0.30, 0.95, q.x > 0.0);
    return vec2f((1.0 - smoothstep(0.80, 0.98, rim)) * (1.0 - smoothstep(0.78, 0.98, end)), hair);
}

/// Paint that lies thick: its hairs and its rim catch the light.
fn raised(c: vec3f, q: vec2f, hair: f32) -> vec3f {
    return min(c * (1.0 + (hair - 0.5) * 0.44 + smoothstep(0.35, 0.8, abs(q.y)) * sign(q.y) * 0.09), vec3f(1.0));
}

/// 0 where a stroke has left its side of a piste's edge.
fn kept(xz: vec2f, side: f32) -> f32 {
    if (f.clouds.w < 0.5) { return 1.0; }
    let sort_ = textureSampleLevel(lightT, held, xz / f.ground.xy * 0.5 + 0.5, 0.0);
    return step(abs(sort_.w * (1.0 - sort_.x) * (1.0 - sort_.z) - side), 0.5);
}

fn square(i: u32) -> vec2f {
    return array<vec2f, 6>(vec2f(-1.0, -1.0), vec2f(-1.0, 1.0), vec2f(1.0, -1.0), vec2f(1.0, -1.0), vec2f(-1.0, 1.0), vec2f(1.0, 1.0))[i % 6u];
}

struct Daub {
    @builtin(position) at: vec4f,
    @location(0) xz: vec2f,
    @location(1) q: vec2f,
    @location(2) @interpolate(flat) c: vec3f,
    @location(3) @interpolate(flat) seed: f32,
    @location(4) @interpolate(flat) side: f32,
}

/// Strokes for one level of the ground's picture, `size.z` pixels long: three
/// coats of them over all of it, made from their number alone (ScenePaint.count).
@vertex fn daub_v(@builtin(vertex_index) i: u32, @builtin(instance_index) which: u32) -> Daub {
    let long = f.size.z / f.size.x * 2.0 * f.ground.x;
    let n = vec2i(ceil(f.size.xy / (f.size.z * GAP))) + 2;
    let each = n.x * n.y;
    let cell = i32(which) % each;
    let m = mark(vec2i(cell % n.x, cell / n.x) - n / 2, i32(round(log2(f.size.x))) * 8 + i32(which) / each, long);
    let q = square(i);
    let xz = m.middle + m.way * q.x + vec2f(-m.way.y, m.way.x) * q.y * m.thin;
    let at = xz / f.ground.xy;
    return Daub(vec4f(at.x, -at.y, 0.5, 1.0), xz, q, m.colour, m.seed, m.side);
}

@fragment fn daub_f(v: Daub) -> @location(0) vec4f {
    let b = brush(v.q, v.seed);
    return vec4f(raised(v.c, v.q, b.y), b.x * 0.97 * kept(v.xz, v.side));
}

struct Dab {
    @builtin(position) at: vec4f,
    @location(0) p: vec3f,
    /// Along it and across it, -1 to 1.
    @location(1) q: vec2f,
    @location(2) @interpolate(flat) c: vec3f,
    @location(3) @interpolate(flat) seed: f32,
    @location(4) @interpolate(flat) side: f32,
}

fn nowhere() -> Dab { return Dab(vec4f(0.0, 0.0, -2.0, 1.0), vec3f(0.0), vec2f(0.0), vec3f(0.0), 0.0, 0.0); }

/// The strokes of a tile of ground, 7 cells by 7 in up to three coats. Which
/// tiles there are is ScenePaint.tiles: `a` is a tile's place in tiles, two to
/// the power of what its strokes are long, and 1.
const TILE = 7;
@vertex fn dab_v(@builtin(vertex_index) i: u32, @location(0) a: vec4f) -> Dab {
    let each = u32(TILE * TILE);
    let cell = i32(i / 6u % each);
    let coat = i32(i / 6u / each);
    let long = exp2(a.z);
    // Fewer coats while things move: the last goes first, shrinking.
    var there = a.w * smoothstep(0.0, 1.0, f.style.w * 3.0 - f32(coat));
    let id = vec2i(a.xy) * TILE + vec2i(cell % TILE, cell / TILE);
    let at = (vec2f(id) + 0.5) * long * GAP;
    let far = distance(vec3f(at.x, shade(at).y, at.y), f.eye.xyz) * f.size.w * f.paint.w;
    // Those too small to tell apart are left to the painted picture
    // (ScenePaint.grows).
    there *= smoothstep(20.0, 34.0, long / far);
    if (there <= 0.0 || max(abs(at.x) / f.ground.x, abs(at.y) / f.ground.y) > 0.925) { return nowhere(); }
    let m = mark(id, i32(a.z) * 8 + coat, long);
    let q = square(i);
    let way = m.way * there;
    let xz = m.middle + way * q.x + vec2f(-way.y, way.x) * q.y * m.thin;
    let half_ = length(way);
    let p = vec3f(xz.x, max(shade(xz).y, shade(m.middle).y - half_ * 0.6) + 0.002, xz.y);
    return Dab(closer(p, 0.02 + half_ * 0.25), p, q, airy(m.colour * footed(m.middle / f.ground.xy * 0.5 + 0.5), p), m.seed, m.side);
}

@fragment fn dab_f(v: Dab) -> Solid {
    let b = brush(v.q, v.seed);
    let a = b.x * 0.97 * kept(v.p.xz, v.side);
    if (a < 0.02) { discard; }
    return solid(raised(v.c, v.q, b.y), a, v.p);
}

/// How tall a plant may be here, of its own height: beside the run the wood is
/// lower, so that only short bits of the line go behind it. Its distance from
/// the line comes with its kind (ScenePaint.beside), and the line's width
/// follows the camera.
fn lowered(tall: f32, kind: f32) -> f32 {
    let near = fract(kind);
    if (near > 0.47) { return 1.0; }
    let most = max(0.0, near - f.size.z * 1.5 - 0.004) * 0.36;
    return smoothstep(0.012, 0.03, most) * min(1.0, most / max(tall, 1e-4));
}

/// The leaves of a plant, in a few strokes that hang on its body at places of
/// their own and face the eye, so its outline is always the brush's.
@vertex fn leaf_v(@builtin(vertex_index) i: u32, @location(0) place: vec4f, @location(1) kind: vec4f) -> Dab {
    let shape = u32(kind.w);
    let k = i / 6u;
    let isCone = shape == 0u;
    let form = f.shapes[max(shape, 1u) - 1u];
    // Broader than they are, so that a wood closes into one mass.
    let own = place.w * lowered(select(form.w, (f.plantB.x + f.plantA.w) * f.plantB.z, isCone) * place.w, kind.w);
    let high = select(form.w, (f.plantB.x + f.plantA.w) * f.plantB.z, isCone) * own;
    let wide = select(max(form.x, form.y) * select(1.0, 1.15, u32(kind.y) < 4u), f.plantA.x * f.plantB.y * 1.2, isCone) * own;
    // Small on the screen, or while things move: four of them, a little larger.
    // The others grow in between those, so none is seen to come.
    let full = smoothstep(6.0, 10.0, high / (distance(place.xyz, f.eye.xyz) * f.size.w * f.paint.w)) * smoothstep(0.4, 0.95, f.style.w);
    let there = select(mix(1.45, 1.0, full), full, k > 3u);
    let most = select(6u, 8u, isCone);
    // Neither one that is not there, nor one past the picture's edge.
    let on = f.clip * vec4f(place.xyz, 1.0);
    if (k >= most || there <= 0.0 || own <= 0.0 || max(abs(on.x), abs(on.y)) > on.w * 1.1 + high * 4.0) { return nowhere(); }
    let d = die(vec2i(vec2f(place.xz) * 4096.0), i32(k));
    let step_ = select(array<f32, 8>(0.0, 3.0, 5.0, 1.0, 2.0, 4.0, 0.0, 0.0)[k], array<f32, 8>(0.0, 4.0, 2.0, 6.0, 1.0, 5.0, 3.0, 7.0)[k], isCone);
    let t = (step_ + 0.35 + 0.3 * d.x) / f32(most);
    let a = kind.x + step_ * 2.4 + d.y;
    let r = wide * select(sqrt(max(0.05, 1.0 - (2.0 * t - 1.0) * (2.0 * t - 1.0))) * 0.75, 0.86 * (1.0 - t), isCone);
    let out = vec3f(cos(a), 0.0, sin(a));
    let middle = place.xyz + out * r + vec3f(0.0, high * mix(0.12, 1.0, t), 0.0);
    let right = normalize(f.right.xyz);
    let up = normalize(f.up.xyz);
    let hang = out + vec3f(0.0, select(0.25, -0.75, isCone), 0.0);
    let way = normalize(vec2f(dot(hang, right), dot(hang, up)) + vec2f(1e-3, 0.0));
    let half_ = there * (0.85 + 0.4 * d.z) * select(wide * 0.72, wide * mix(0.95, 0.42, t), isCone);
    let q = square(i);
    let o = (way * q.x + vec2f(-way.y, way.x) * q.y * select(0.58, 0.50, isCone)) * half_;
    let p = middle + right * o.x + up * o.y;
    let sun = facing(normalize(out + vec3f(0.0, 0.45 + 0.8 * t, 0.0))) * 1.15 * mix(0.25, 1.0, lit(place.xyz + vec3f(0.0, t * high + 0.02, 0.0)));
    // Neighbours are of one colour and one light: a wood is patches, not trees.
    let patch_ = noise(vec3f(place.xz * 1.6, 0.43));
    let green = f.plants[u32(clamp(patch_.x * 9.0 - 2.5, 0.0, 3.0))].rgb;
    let base = select(f.plants[u32(kind.y) & 7u].rgb, green, u32(kind.y) < 4u);
    var c = oiled(base, sun * 0.95 + 0.06 + (patch_.y - 0.5) * 0.8 + 0.50 * (t - 0.5), 0.45, f.clouds.w * 0.15, 0.6, 0.0);
    c = varied(c, vec3f(d.xy, 0.0), f.style.z * 0.4) * mix(0.42, 1.10, smoothstep(0.0, 0.7, t));
    // Snow lies on some of its boughs.
    c = mix(c, oiled(f.inks[4].rgb, sun, 0.55, 1.0, 0.6, 0.0), f.clouds.w * mix(0.30, 0.8, full) * step(0.78, d.w * 0.6 + t * 0.45) * step(0.3, kind.z));
    // The last light on the tops.
    c = mix(c, min(c + 0.40 * f.inks[3].rgb, vec3f(1.0)), step(0.74, t) * smoothstep(0.35, 0.6, sun) * smoothstep(0.38, 0.58, patch_.y) * 0.40);
    return Dab(closer(p, half_ * 0.5), p, q, airy(c, p), d.z * 61.0 + d.w * 17.0, 0.0);
}

/// Its edge goes to the four samples of a pixel (alpha to coverage), so the
/// strokes of many trees need no order.
@fragment fn leaf_f(v: Dab) -> Solid {
    let b = brush(v.q, v.seed);
    if (b.x < 0.10) { discard; }
    return Solid(vec4f(raised(v.c, v.q, b.y), b.x), vec4f(1.0 / distance(v.p, f.eye.xyz), 0.0, 0.0, 1.0));
}

/// Strokes in one plane, along its first direction: of those that lie over a
/// place, the topmost one's three numbers. They come round again after `round_` of them.
fn strewn(q: vec2f, round_: i32) -> vec3f {
    let i = vec2i(floor(q));
    var best = vec3f(0.5);
    var top = -1.0;
    for (var y = -1; y <= 1; y++) {
        for (var x = -1; x <= 1; x++) {
            let at = i + vec2i(x, y);
            let id = vec2i((at.x % round_ + round_) % round_, at.y);
            let d = die(id, 11);
            let o = q - vec2f(at) - d.xy;
            let turn = (d.z - 0.5) * 0.9;
            let u = vec2f(o.x * cos(turn) + o.y * sin(turn), (o.y * cos(turn) - o.x * sin(turn)) * 2.6) / 0.95;
            if (d.w > top && max(abs(u.x), abs(u.y)) < 1.1) {
                let b = brush(u, d.z * 47.0);
                if (b.x > 0.5) { top = d.w; best = die(id, 12).xyz * 0.8 + 0.2 * b.y; }
            }
        }
    }
    return best;
}

/// A sky in broad strokes that belong to the land and turn with it; its light
/// stands behind what is looked at. Around the ground there is the same paint.
fn heaven(d: vec3f) -> vec3f {
    let round_ = atan2(d.x, d.z);
    let to = normalize(f.look.xyz - f.eye.xyz);
    let s = strewn(vec2f(round_ * 26.0 / 6.2831853, d.y * 9.0), 26);
    let t = strewn(vec2f(round_ * 57.0 / 6.2831853, d.y * 19.0 + 40.0), 57);
    // How far over the middle of the view, and beside it.
    let up = d.y - to.y + (s.x - 0.5) * 0.10 + (t.x - 0.5) * 0.05;
    let level = normalize(d.xz);
    let aside = (level.x * to.z - level.y * to.x) / length(to.xz) + (s.y - 0.5) * 0.10;
    var c = mix(mix(f.inks[0].rgb, f.inks[1].rgb, 0.45) * 0.9, f.bounce.rgb, 0.25);
    c = mix(c, mix(f.inks[1].rgb, f.inks[2].rgb, 0.55), smoothstep(-0.34, -0.06, up));
    c = mix(c, mix(f.inks[1].rgb, f.inks[2].rgb, 0.30), smoothstep(0.08, 0.22, up));
    c = mix(c, f.inks[1].rgb * 0.85, smoothstep(0.20, 0.46, up));
    c = mix(c, mix(f.inks[0].rgb, f.inks[1].rgb, 0.6), smoothstep(0.14, 0.50, abs(aside)) * 0.6);
    let glow = exp(-(aside * aside * 9.0 + (up - 0.08) * (up - 0.08) * 30.0));
    c = mix(mix(c, f.inks[2].rgb, smoothstep(0.05, 0.5, glow)), f.inks[3].rgb, smoothstep(0.35, 0.95, glow));
    let cloud = smoothstep(0.54, 0.60, noise(vec3f(level.x * 0.8, d.y * 2.4 + 0.3, level.y * 0.8)).x + (s.z - 0.5) * 0.10) * smoothstep(0.02, 0.10, up);
    c = mix(c, f.inks[3].rgb, cloud * 0.35);
    return varied(c, t, f.style.z * 0.45) * (0.94 + 0.12 * t.y);
}

/// Walls and roofs in strokes of their own, that stay on them. A town is seen in
/// a few large patches of warm light and cool shade, not house by house, and
/// what stands far over the roofs takes the light by itself.
fn walled(own: vec3f, n: vec3f, up: f32, glass: f32, p: vec3f, t: f32) -> vec3f {
    let isRoof = step(0.6, abs(n.y));
    let on = select(vec2f(dot(p.xz, vec2f(-n.z, n.x)), p.y * 1.25), p.xz, isRoof > 0.5);
    let pixel = distance(p, f.eye.xyz) * f.size.w * f.paint.w;
    let k = log2(1.0 / (pixel * 14.0));
    let s = mix(strewn(on * exp2(floor(k)), 4096), strewn(on * exp2(floor(k) + 1.0), 4096), smoothstep(0.3, 0.7, fract(k)));
    let far = smoothstep(0.004, 0.012, pixel);
    // The patches, some four hundred metres wide, with a brush's edge.
    let wash = strewn(p.xz * 1.15 + 3.0, 4096);
    let shaded = smoothstep(0.58, 0.64, wash.x) * far;
    var c = oiled(own, t * mix(1.0, 1.25, isRoof) * (1.0 - 0.45 * shaded) + (s.x - 0.5) * 0.06, mix(0.35, 0.75, wash.y), 0.0, 0.6, 0.0);
    // A wall is one of two planes: warm where it looks to the sun, blue-grey
    // where it looks away. The shade of its neighbours only dulls that, so
    // each house has its corners. A landmark is told by its own light.
    let to = dot(normalize(n.xz + vec2f(1e-4, 0.0)), normalize(f.sun.xz));
    let sunlit = max(smoothstep(-0.12, 0.16, to) * mix(0.62, 1.0, smoothstep(0.12, 0.34, t)), smoothstep(0.34, 0.46, t));
    // Brick houses keep some of their red in the shade.
    let brick = 0.60 * smoothstep(0.40, 0.27, own.b / max(own.r, 0.01));
    let grey = mix(vec3f(0.17, 0.25, 0.35) * (0.45 + 0.95 * luma(own)) + 0.10 * own, own * vec3f(0.80, 0.55, 0.52), brick);
    let warm = min(own * vec3f(1.12, 0.98, 0.80) + 0.05 * f.inks[3].rgb, vec3f(1.0));
    c = mix(mix(grey * mix(0.82, 1.12, up), warm, sunlit), c, isRoof);
    c = mix(c, min(c * vec3f(1.10, 1.03, 0.90) + 0.06 * f.inks[3].rgb, vec3f(1.0)), (1.0 - shaded) * far * isRoof);
    // Hairs down the walls, and a worn, light edge along their top.
    let hair = grain(vec2f(on.x * 260.0, on.y * 40.0)) * 0.6 + grain(vec2f(on.x * 90.0, on.y * 16.0)) * 0.4;
    c *= 1.0 + (hair - 0.5) * 0.30 * smoothstep(0.012, 0.004, pixel);
    let edge = (1.0 - isRoof) * smoothstep(0.86, 0.95, up + (hair - 0.5) * 0.16) * step(up, 0.9999);
    c = mix(c, min(c * 1.3 + 0.22 * f.inks[3].rgb, vec3f(1.0)), edge * 0.7);
    c = varied(c, vec3f(wash.yz, 0.0), 0.55);
    return varied(c, s, f.style.z) * mix(0.62, 1.0, smoothstep(0.0, 0.45, up)) * mix(vec3f(1.0), vec3f(0.76, 0.78, 0.86), glass);
}

/// Painted houses have no straight walls.
@vertex fn hut_v(@location(0) a: vec4f) -> Block {
    var b = blocked(a);
    b.p += (vec3f(noise(a.xyz * 3.1).x, noise(a.xyz * 3.1 + 0.3).x, noise(a.xyz * 3.1 + 0.6).x) - 0.5) * vec3f(0.05, 0.06 * b.up, 0.05);
    b.at = f.clip * vec4f(b.p, 1.0);
    return b;
}

// The run in paint.

struct Pull {
    @builtin(position) at: vec4f,
    @location(0) p: vec3f,
    @location(1) n: vec3f,
    @location(2) colour: vec3f,
    @location(3) along: f32,
    @location(4) seen: f32,
    @location(5) across: f32,
}

@vertex fn pull_v(@location(0) a: vec4f, @location(1) side: vec4f, @location(2) up: vec4f, @location(3) c: vec4f) -> Pull {
    let l = band(a, side, up, c, 1.0, 0.25);
    return Pull(l.at, l.p, l.n, l.colour, l.along, l.seen, cos(up.w));
}

/// The ground beside it, wiped darker before it was painted.
@vertex fn wipe_v(@location(0) a: vec4f, @location(1) side: vec4f, @location(2) up: vec4f, @location(3) c: vec4f) -> Pull {
    let l = band(a, side, up, vec4f(f.lineRim.rgb, c.w), 1.60, 0.24);
    return Pull(l.at, l.p, l.n, l.colour, l.along, l.seen, cos(up.w));
}

/// Something uneven whose lumps are about as large as the line is wide, at any
/// distance: two sizes of it, one fading into the other.
fn lumps(p: vec3f, times: f32) -> f32 {
    let k = log2(times / f.size.z);
    let a = exp2(floor(k));
    let q = p.xz + p.y * vec2f(0.3, 0.7);
    return mix(grain(q * a), grain(q * a * 2.0 + 7.0), smoothstep(0.0, 1.0, fract(k)));
}

@fragment fn wipe_f(v: Pull) -> Solid {
    if (v.along > f.head.w || v.seen < 0.5) { discard; }
    // One even edge all along the run, a little uneven only at its rim.
    let a = 0.97 * smoothstep(1.0, 0.90, abs(v.across) + 0.06 * (lumps(v.p, 0.8) - 0.35));
    return solid(v.colour, a, v.p);
}

/// The run as one pull of a loaded brush, thick and wet: hairs, a rim that is
/// hardly uneven, light on its raised side. It lies on the ground, and what
/// stands before it is painted over it later.
@fragment fn pull_f(v: Pull) -> Solid {
    if (v.along > f.head.w || v.seen < 0.5) { discard; }
    let w = abs(v.across);
    // Hairs run along it; each new pull of the brush starts them afresh.
    let pull = floor(lumps(v.p, 0.16) * 7.0);
    let hairs = grain(vec2f(v.across * 7.5 + 9.0 + pull * 3.7, lumps(v.p, 0.30) * 5.0)) * 0.6 + grain(vec2f(v.across * 19.0 + pull * 5.1, lumps(v.p, 0.45) * 6.0)) * 0.4;
    let rim = clamp(0.86 + 0.16 * (lumps(v.p, 2.6) - 0.5) + 0.22 * (hairs - 0.5), 0.78, 0.98);
    let a = 1.0 - smoothstep(rim - 0.07, rim, w);
    if (a < 0.02) { discard; }
    // A dark colour is mixed a little lighter: it lies on a dark stroke.
    let own = v.colour * max(1.0, 0.22 / max(luma(v.colour), 0.02));
    var c = mix(own * vec3f(0.84, 0.84, 0.86), min(own * 1.12 + vec3f(0.03, 0.075, 0.012), vec3f(1.0)), clamp(hairs * 1.25 + fract(pull * 0.38) * 0.35 - 0.36, 0.0, 1.0));
    // Raised paint: light on the side to the sun, a dark crease on the other.
    let side = dot(normalize(normalize(v.n).xz + vec2f(1e-4, 0.0)), normalize(f.sun.xz)) * smoothstep(0.25, 0.85, w);
    c = c * (1.0 + 0.16 * side) + 0.05 * max(side, 0.0);
    // Paint gathers at the brush's edge and shines there, most to the sun: on
    // dark woods that parts the run from the ground, on light ones its dark stroke does.
    // A blue one shines cool, or it would turn violet.
    let shine = mix(vec3f(1.0, 0.90, 0.68), vec3f(0.80, 0.97, 1.0), smoothstep(0.0, 0.2, v.colour.b - v.colour.r));
    c = mix(c, mix(v.colour, shine, 0.86), smoothstep(0.62, 0.74, w) * clamp(0.88 + 0.35 * side, 0.0, 1.0));
    c = mix(mix(c, f.inks[0].rgb, 0.06), c, lit(v.p + vec3f(0.0, 0.03, 0.0)));
    let head = smoothstep(f.head.w - 0.012, f.head.w, v.along) * step(f.head.w, 0.999);
    return crisp(mix(c, f.inks[3].rgb, head * 0.6), a, v.p);
}

/// The run where houses hide it, thinner, but with its edge as everywhere else.
/// Drawn only where something nearer stands; a little closer than the run
/// itself, so never over that.
@vertex fn ghost_v(@location(0) a: vec4f, @location(1) side: vec4f, @location(2) up: vec4f, @location(3) c: vec4f) -> Pull {
    let l = band(a, side, up, c, 1.60, 0.28);
    return Pull(l.at, l.p, l.n, l.colour, l.along, l.seen, cos(up.w));
}

@fragment fn ghost_f(v: Pull) -> Solid {
    // Its underside is hidden by its own top, not by a house.
    if (v.along > f.head.w || v.seen < 0.5 || v.n.y < 0.0) { discard; }
    let w = abs(v.across);
    // Far off, where it is a pixel or two, more of it is the run.
    let inner = mix(0.78, 0.57, smoothstep(1.0, 3.0, f.size.z / (distance(v.p, f.eye.xyz) * f.size.w * f.paint.w)));
    let c = mix(v.colour * (0.90 + 0.22 * lumps(v.p, 0.5)), f.lineRim.rgb, smoothstep(inner, inner + 0.07, w));
    return Solid(vec4f(c, 0.86 * smoothstep(1.0, 0.90, w)), vec4f(0.0));
}

/// Light that comes round an edge from behind: a warm stroke along ridges, tree
/// tops and corners where what lies past them, up and towards the sun, is far.
fn rimmed(uv: vec2f, point: vec2f, c: vec3f) -> vec3f {
    let px = f.paint.w / f.size.xy;
    let first = nearer(uv);
    let here = first.x;
    // Neither on words or lines, which keep their own colours, nor round the
    // cut edge of the ground.
    if (here <= 0.0 || first.y > 0.3) { return c; }
    let at = f.eye.xyz + ray(uv) / here;
    if (max(abs(at.x) / f.ground.x, abs(at.z) / f.ground.y) > 0.86) { return c; }
    let to = normalize(vec2f(dot(f.sun.xyz, normalize(f.right.xyz)), -1.1)) * 2.2;
    let past = min(nearer(uv + to * px).x, nearer(uv + to * 0.5 * px).x);
    let other = nearer(uv - vec2f(to.x, -to.y) * px).x;
    let broken = smoothstep(0.30, 0.55, grain(point * 0.045));
    let warm = smoothstep(0.03, 0.10, (here - past) / here) * broken;
    let cool = smoothstep(0.03, 0.10, (here - other) / here) * broken;
    let much = mix(0.35, 1.0, smoothstep(0.5, 1.1, 1.0 / (here * f.look.w)));
    return mix(mix(c, f.inks[1].rgb * 1.25, cool * 0.30), min(c * 1.25 + 0.42 * f.inks[3].rgb, vec3f(1.0)), warm * 0.62 * much);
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

// MARK: a summer's day
//
// Clear light, towering clouds far behind the land, greens in a few flat values
// with the clouds' shade lying over them, and round leafy trees. All that costs
// much is drawn once: the clouds all round and the crowns of the trees, for every
// map (`clouds_f`, `crowns_f`), and the ground in every level of its picture, each
// with washes as wide on the screen as another's (`survey_f`, `field_f`).
//
// The palette. `back`: 0 the earth under the land, 1 what far things turn into, 2
// the brightest meadow, 3 the underside of clouds, 4 the sky at the horizon, 5
// overhead, 6 clouds in the sun, 7 shallow water. `inks`: 0 to 3 meadow, wood,
// rock and snow in the shade, 4 snow in the sun. `bounce` is deep water,
// `grassB` a second meadow, `style.z` 1 where the tops are bare rock, `route.w`
// how long the run is.

// The clouds: a third of the way round, three times. How bright they are with the
// sun to their one side and to the other, how pale the air makes them, how much
// they cover.
@group(0) @binding(17) var cloudsT: texture_2d<f32>;
// Eight crowns side by side: their light with the sun from the left and from the
// right, whether it is the trunk, how much is covered.
@group(0) @binding(18) var crownsT: texture_2d<f32>;

/// A smooth field about 0.
fn sway(p: vec2f) -> f32 { return (grain(p) - 0.5) + (grain(p * 2.1 + 17.0) - 0.5) * 0.35; }

fn pixel_at(p: vec3f) -> f32 { return distance(p, f.eye.xyz) * f.size.w; }

// The clouds, once.

const THIRD = 2.0943951;
/// From where to where the picture of the clouds reaches, over the horizon.
const LOW = -0.08;
const HIGH = 0.52;

/// One row of clouds, `n` of them in a third of the way round: each a heap of
/// puffs, painted from the top down, so that every puff's bright head stands before
/// the shaded foot of the one above it.
fn heap(under_: vec4f, a: f32, e: f32, n: f32, seed: f32, foot: f32, wide: f32, tall: vec2f, some: f32, pale: f32) -> vec4f {
    let turn = THIRD / n;
    var out_ = under_;
    let near = floor(a / turn);
    for (var k = -1; k < 3; k++) {
        let own = near + f32(k);
        let id = own - n * floor(own / n);
        let r1 = hash(vec2f(id + 0.5, seed));
        let r2 = hash(vec2f(seed, id + 9.5));
        if (r1 > some) { continue; }
        let w = wide * mix(0.78, 1.22, r2);
        let p = vec2f(a - (own + 0.5 + (r2 - 0.5) * 0.4) * turn, e - foot) / w;
        // A tall one, then a lower one, so that their tops make no wall.
        let h = mix(tall.x, tall.y, fract(id * 0.5) * 1.2 + 0.4 * fract(r1 * 13.7)) / w;
        if (abs(p.x) > 1.3 || p.y < -0.2 || p.y > h + 0.5) { continue; }
        let px = (HIGH - LOW) / f.size.y * 1.2 / w;
        // The heads are knobbly, in two sizes.
        let knob = min(1.0, 4.0 * max(0.0, 1.05 - p.y / (h + 0.15))) * (abs(sway(p * 7.0 + seed + id * 5.0)) * 0.10 + abs(sway(p * 17.0 + id)) * 0.045) - 0.035;
        let lean = (hash(vec2f(id, seed + 3.0)) - 0.5) * 0.5;
        var cloud = vec4f(1.0, 1.0, 0.0, 0.0);
        for (var m = 0; m < 34; m++) {
            let i = f32(m);
            let up = 1.0 - (i + 0.5) / 34.0;
            let r = vec2f(hash(vec2f(id * 3.1 + i, seed + 1.5)), hash(vec2f(seed + i * 1.7, id + 2.5)));
            // Broad below, a tower or two above.
            let half_ = mix(0.80, 0.13, pow(up, 0.62)) * (1.0 - 0.25 * smoothstep(0.15, 0.0, up));
            let size = mix(0.235, 0.150, up) * mix(0.72, 1.20, r.y) * mix(1.0, 1.25, smoothstep(0.9, 1.6, h));
            let at = vec2f((r.x * 2.0 - 1.0) * half_ + lean * up * up, up * h + 0.02);
            let d = (p - at) / size;
            let long = length(d);
            // The knobs belong to a puff: none stands alone.
            let cover = clamp((size * (1.0 - long) + knob * smoothstep(1.12, 0.96, long)) / px + 0.5, 0.0, 1.0);
            if (cover <= 0.0) { continue; }
            // The sun stands high, on one side or the other.
            let t = d.y * 0.52 + vec2f(-d.x, d.x) * 0.34 + (up - 0.5) * 0.42 + (r.y - 0.5) * 0.22 + knob * 2.2 - 0.12;
            cloud = vec4f(mix(cloud.xy, 0.62 * smoothstep(vec2f(-0.42), vec2f(0.0), t) + 0.38 * smoothstep(vec2f(0.0), vec2f(0.26), t), cover), 0.0, max(cloud.a, cover));
        }
        // Low down it is lost in the air.
        let low = 1.0 - smoothstep(-0.02, 0.34, p.y);
        cloud.a *= smoothstep(-0.10, 0.06, p.y);
        out_ = vec4f(mix(out_.rgb, vec3f(cloud.xy, max(pale, 0.80 * low)), cloud.a), max(out_.a, cloud.a));
    }
    return out_;
}

@fragment fn clouds_f(v: Whole) -> @location(0) vec4f {
    let a = v.uv.x * THIRD;
    let e = mix(HIGH, LOW, v.uv.y);
    // Far ones all round, then the towers, then a low bank before them.
    var c = heap(vec4f(1.0, 1.0, 0.0, 0.0), a, e, 7.0, 4.0, 0.005, 0.13, vec2f(0.05, 0.10), 0.85, 0.50);
    c = heap(c, a, e, 4.0, 21.0, -0.04, 0.30, vec2f(0.15, 0.33), 1.0, 0.0);
    return heap(c, a, e, 5.0, 57.0, -0.045, 0.19, vec2f(0.06, 0.11), 0.80, 0.16);
}

/// The sky lies lower than it does, so that some of it always stands behind the
/// land though the camera looks down; from high above, the land lies over nothing
/// but air. It goes round with the land.
fn day_sky(d: vec3f) -> vec3f {
    let down = max(0.0, -atan2(f.ahead.y, max(length(f.ahead.xz), 1e-3)));
    let past = max(0.0, down - 0.6);
    let e = atan2(d.y, max(length(d.xz), 1e-4)) + down * 0.92 - 0.72 * past * past / (past + 0.12);
    let a = atan2(d.z, d.x);
    let round_ = vec2f(cos(a), sin(a));
    var c = mix(f.back4.rgb, f.back5.rgb, smoothstep(-0.03, 0.40, e));
    // The wash runs level, a little uneven, with thin high streaks in it.
    let level = noise(vec3f(round_ * 0.35, e * 1.4)).x - 0.46;
    c *= mix(vec3f(0.95, 0.98, 1.01), vec3f(1.05, 1.03, 0.99), smoothstep(-0.25, 0.25, level));
    let thin = noise(vec3f(round_ * 0.45 + 0.4, e * 2.6 + 0.3)).x - 0.46;
    c = mix(c, f.back6.rgb, 0.22 * smoothstep(0.04, 0.30, thin) * smoothstep(0.18, 0.36, e));
    // Warm light lies along the horizon, more of it under the sun.
    let warm = vec3f(1.0, 0.925, 0.80);
    let glow = exp(-pow(max(e, 0.0) / 0.10, 1.4)) * mix(0.25, 0.62, 0.5 + 0.5 * dot(round_, normalize(f.sun.xz)));
    c = mix(c, warm, glow);
    if (e > LOW && e < HIGH) {
        let t = textureSampleLevel(cloudsT, tiled, vec2f(a / THIRD, clamp((HIGH - e) / (HIGH - LOW), 0.002, 0.998)), 0.0);
        let side = 0.5 - 0.5 * dot(vec2f(round_.y, -round_.x), normalize(f.sun.xz));
        let own = mix(f.back3.rgb, f.back6.rgb, mix(t.x, t.y, side));
        // Its edge is cut on the screen, not where the picture's pixels are.
        c = mix(c, mix(own, f.back4.rgb, t.z), clamp((t.a - 0.5) * max(1.0, 0.0005 / f.size.w) + 0.5, 0.0, 1.0));
    }
    // Under the horizon there is only air, and thin cloud far below.
    var deep = mix(mix(f.back4.rgb, warm, glow * 0.7), f.back1.rgb, smoothstep(0.0, -0.60, e + level * 0.10));
    if (d.y < -0.05) {
        let q = f.eye.xz + d.xz * ((-3.0 - f.eye.y) / d.y);
        let veil = noise(vec3f(q * 0.050, 0.35)).x + 0.25 * noise(vec3f(q * 0.17, 0.75)).x;
        deep = mix(deep, f.back6.rgb, 0.55 * smoothstep(0.52, 0.72, veil) * smoothstep(-0.05, -0.35, e) * smoothstep(0.05, 0.3, -d.y));
    }
    return mix(c, deep, smoothstep(0.035, -0.035, e));
}

@fragment fn day_sky_f(v: Whole) -> Solid { return Solid(vec4f(day_sky(ray(v.uv)), 1.0), vec4f(0.0)); }

/// Far things turn blue and pale, a step at a time.
fn hazed(c: vec3f, p: vec3f) -> vec3f {
    let d = clamp((distance(p, f.eye.xyz) / f.look.w - 1.02) / 1.35, 0.0, 1.0) * 4.0;
    let step_ = (floor(d) + smoothstep(0.35, 0.65, fract(d))) / 4.0;
    return mix(c, mix(f.back1.rgb, f.back4.rgb, 0.45), 0.42 * step_);
}

/// The broad shade of clouds, 0 to 1.
fn overcast(xz: vec2f) -> f32 { return smoothstep(0.010, 0.100, sway(xz * 0.50 + vec2f(3.7, 8.2)) + sway(xz * 2.6) * 0.10); }

// The ground, once.

/// First what it is, then how the light falls. First: woods, rock, snow, water, each
/// averaged over a small disc, so that crumbs go and what is left has one smooth
/// edge; pistes are narrow, so on snow the disc is small. Second: the light here;
/// on the hill as a whole; ridges above a half and folds below; whether the sun
/// gets here.
@fragment fn survey_f(v: Whole) -> Baked {
    let xz = (v.uv * 2.0 - 1.0) * f.ground.xy;
    let s = shade(xz);
    let n = vec3f(s.z, sqrt(max(0.0, 1.0 - s.z * s.z - s.w * s.w)), s.w);
    var m = textureSampleLevel(coverT, held, v.uv, 0.0);
    let reach_ = mix(0.13, 0.035, f.clouds.w);
    for (var k = 0; k < 24; k++) {
        let a = f32(k) * 2.399963;
        m += textureSampleLevel(coverT, held, v.uv + vec2f(cos(a), sin(a)) * sqrt((f32(k) + 0.5) / 24.0) * reach_ / f.ground.xy * 0.5, 0.0);
    }
    m /= 25.0;
    let snow = max(f.clouds.w, m.w) * smoothstep(0.30, 0.52, n.y);
    var wide = vec2f(0.0);
    var near = 0.0;
    var broad = 0.0;
    for (var k = 0; k < 12; k++) {
        let a = f32(k) * 0.5235988;
        let d = vec2f(cos(a), sin(a));
        wide += d * (shade(xz + d * 0.26).y + shade(xz + d * 0.14).y);
        near += shade(xz + d * 0.05).y;
        broad += shade(xz + d * 0.20).y;
    }
    let slope = wide / 12.0 * 2.0 / 0.40;
    let whole = normalize(vec3f(-slope.x, 1.0, -slope.y));
    let ridge = clamp(0.5 + (s.y - near / 12.0) * 14.0 + (s.y - broad / 12.0) * 2.6, 0.0, 1.0);
    return Baked(vec4f(m.x, max(smoothstep(0.86, 0.50, n.y), m.y), snow, m.z), vec4f(facing(n), facing(whole), ridge, smoothstep(-0.03, 0.05, s.y + 0.012 - s.x)));
}

fn cut(x: f32, at: f32) -> f32 { return clamp((x - at) / max(fwidth(x), 1e-4) + 0.5, 0.0, 1.0); }

/// Paint laid with a wide soft brush: smooth lengths, about 0, a little bent.
fn wash(p: vec2f, s: f32) -> f32 {
    let b = p + vec2f(sway(p * 1.3 + 21.0), sway(p * 1.3 + 47.0)) * 0.14;
    let q = vec2f(b.x * 0.88 + b.y * 0.48, (b.y * 0.88 - b.x * 0.48) * 0.52) / s;
    return (grain(q) - 0.5) + (grain(q * 2.3 + 9.0) - 0.5) * 0.30;
}

/// A wood from afar as a few rounded masses, each lit on one side only: -1 in its
/// own shade to 1 on its lit edge.
fn masses(p: vec2f, apart: f32) -> f32 {
    let q = p / apart + vec2f(sway(p * 4.0), sway(p * 4.0 + 33.0)) * 0.9;
    let i = floor(q);
    let sun = normalize(f.sun.xz);
    var top_ = -99.0;
    var light_ = -0.6;
    for (var c = 0; c < 25; c++) {
        let cell = i + vec2f(f32(c % 5) - 2.0, f32(c / 5) - 2.0);
        let at = cell + 0.5 + (vec2f(hash(cell + 3.1), hash(cell + 71.7)) - 0.5) * 0.95;
        let d = (q - at) / (0.62 + 0.62 * hash(cell + 19.0));
        if (dot(d, d) > 1.0) { continue; }
        // Like scales: the one farther from the sun lies on top, so that of each of
        // the others the side in the sun is what shows.
        let order = hash(cell + 7.7) * 0.7 - dot(at, sun);
        if (order > top_) { top_ = order; light_ = dot(d, sun); }
    }
    return light_;
}

/// One level of the ground's picture: its colour, and how much of it is water.
@fragment fn field_f(v: Whole) -> @location(0) vec4f {
    let xz = (v.uv * 2.0 - 1.0) * f.ground.xy;
    let texel = 2.0 * f.ground.x / f.size.x;
    let b = wash(xz, texel * 44.0);
    let broad = wash(xz + 40.0, texel * 118.0);
    // What grows where is painted too: its edge wanders, and breaks up a little.
    // Streets and lawns stay where they are.
    let off = (vec2f(b, wash(xz + 80.0, texel * 44.0)) * 34.0 + vec2f(broad, -broad) * 23.0) * texel;
    let uv = v.uv + off / f.ground.xy * 0.5;
    let m = textureSample(colourT, held, uv);
    let l = textureSample(lightT, held, uv);
    let more = textureSampleLevel(moreT, held, v.uv, 0.0);
    let wet = textureSample(colourT, held, v.uv).a;
    let wood = cut(m.x, 0.46);
    let town = smoothstep(0.25, 0.5, more.z);
    let lawn = smoothstep(0.4, 0.55, more.w);
    let snow = cut(m.z, 0.5) * (1.0 - wood);
    let high = clamp(shade(xz).y / max(f.ground.z, 0.01), 0.0, 1.0);
    // Bare rock towards the tops of high ground, and wherever it is steep. Grass
    // runs up into it.
    let up = high + sway(xz * 3.0) * 0.30 + (l.z - 0.5) * 0.25 + b * 0.10 + broad * 0.10;
    let bare_ = max(cut(m.y, 0.42) * (1.0 - town) * (1.0 - wood), f.style.z * smoothstep(0.64, 0.74, up) * (1.0 - wood)) * (1.0 - snow);
    let hand = sway(xz * 5.0) * 0.07 + b * mix(0.055, 0.105, bare_) + broad * 0.075;
    let t = l.y * 0.80 + l.x * 0.26 * mix(0.55, 1.0, bare_) + (l.z - 0.5) * mix(0.18, 0.40, bare_) + hand;
    let sun = mix(0.72, 1.0, l.w) * (1.0 - 0.34 * overcast(xz));
    // Two meadows, one a little yellower, and scrub and sand where they are.
    var lit_ = mix(f.grassA.rgb, f.grassB.rgb, 0.60 * smoothstep(-0.02, 0.12, sway(xz * 1.1 + 70.0) + hand * 0.7));
    lit_ = mix(lit_, f.scrubA.rgb, smoothstep(0.35, 0.60, more.y + b * 0.3));
    lit_ = mix(lit_, f.sandA.rgb, smoothstep(0.35, 0.60, more.x + b * 0.3));
    let open = lit_;
    // Rock holds some green in its lower parts and a warm and a cool stone.
    let stone = mix(f.rockA.rgb * mix(vec3f(0.93, 0.96, 1.02), vec3f(1.03, 1.0, 0.94), smoothstep(-0.16, 0.16, broad + sway(xz * 2.2))), lit_, 0.34 * smoothstep(0.04, 0.20, b + broad * 0.7) * (1.0 - smoothstep(0.80, 1.0, high)));
    lit_ = mix(mix(lit_, stone, bare_), f.forestA.rgb, wood);
    // A town is no one colour: a warm quarter, a pale one, a cool one.
    let part = sway(xz * 1.3 + 8.0) + 0.5 * sway(xz * 4.6 + 3.0);
    let paved = f.paving.rgb * mix(vec3f(0.84, 0.91, 0.98), vec3f(1.05, 1.0, 0.93), smoothstep(-0.22, 0.22, part));
    lit_ = mix(mix(lit_, f.inks[4].rgb, snow), paved, town);
    // Parks have their own light and dark greens, as from trees in them.
    let grove = smoothstep(-0.05, 0.14, sway(xz * 9.0 + 5.0) + b * 0.3);
    lit_ = mix(lit_, mix(f.lawn.rgb, f.forestA.rgb, 0.62 * grove), lawn);
    var half_ = mix(mix(mix(f.inks[0].rgb, open * vec3f(0.62, 0.72, 0.82), 0.85 * max(smoothstep(0.35, 0.6, more.x), smoothstep(0.35, 0.6, more.y))), f.inks[2].rgb, bare_), f.inks[1].rgb, wood);
    half_ = mix(mix(half_, f.inks[3].rgb, snow), paved * vec3f(0.68, 0.76, 0.84), town);
    half_ = mix(half_, mix(f.inks[0].rgb, f.inks[1].rgb, grove), lawn);
    let top_ = mix(mix(mix(f.back2.rgb, min(open * 1.15, vec3f(1.0)), max(more.x, more.y)), min(f.rockA.rgb * vec3f(1.16, 1.13, 1.06), vec3f(1.0)), bare_), mix(f.forestA.rgb, f.grassA.rgb, 0.42), wood);
    let e = mix(0.060, 0.030, bare_);
    let u = t * sun;
    // Four values: deep, shade, light, brightest. Edges are soft, as wet on wet.
    var c = mix(half_ * mix(vec3f(0.76, 0.85, 0.91), vec3f(0.90, 0.94, 0.98), snow), half_, smoothstep(0.13 - e, 0.13 + e, u));
    c = mix(c, mix(half_, lit_, 0.62), smoothstep(0.29 - e, 0.29 + e, u + 0.05 * snow));
    c = mix(c, lit_, smoothstep(0.41 - e, 0.41 + e, u + 0.06 * snow));
    c = mix(c, top_, 0.75 * smoothstep(0.64 - e, 0.64 + e, u) * (1.0 - snow) * (1.0 - town));
    // Inside each value the wash is thinner here and thicker there, warmer and cooler.
    let tint_ = sway(xz * 2.3 + 11.0) * 0.55 + broad * 0.60 + b * 0.35;
    let some = mix(1.0, 0.35, max(snow * 1.45, town * 0.6));
    c *= mix(vec3f(1.0), mix(vec3f(0.86, 0.93, 1.02), vec3f(1.12, 1.05, 0.90), smoothstep(-0.42, 0.42, tint_)), some);
    // A few touches of the neighbouring value, where the brush came back.
    c = mix(c, mix(half_, lit_, 0.45), 0.26 * smoothstep(0.17, 0.27, b) * (1.0 - town) * (1.0 - 0.6 * snow));
    // A wood from afar is made of crowns with their own light, quietly; in winter
    // of broad stands, and hardly of crowns.
    let winter = f.clouds.w;
    let crowns = masses(xz, mix(0.17, 0.30, winter)) + b * 0.5;
    c = mix(c, mix(half_, lit_, 0.25), wood * mix(0.55, 0.40, winter) * smoothstep(-0.05, -0.35, crowns));
    c = mix(c, mix(top_, f.inks[4].rgb, 0.12 * winter), wood * mix(0.42, 0.24, winter) * smoothstep(0.30, 0.55, crowns) * smoothstep(0.22, 0.42, u));
    c = mix(c, mix(half_, f.inks[3].rgb, 0.55), wood * winter * 0.30 * smoothstep(0.10, 0.34, sway(xz * 1.9 + 3.0) + broad * 0.4));
    return vec4f(c, wet);
}

// The ground.

/// Small dabs close up: x tufts, darker or lighter; y flowers.
fn dabs(p: vec2f, shown: f32) -> vec2f {
    let s = 0.030;
    let q = p / s;
    let i = floor(q);
    var tuft = 0.0;
    var flower = 0.0;
    let up = normalize(f.ahead.xz + vec2f(1e-4, 0.0));
    for (var c = 0; c < 9; c++) {
        let cell = i + vec2f(f32(c % 3) - 1.0, f32(c / 3) - 1.0);
        let r = vec3f(hash(cell + 2.0), hash(cell + 47.0), hash(cell + 93.0));
        let some = sway(cell * s * 4.0 + 30.0);
        let d = q - cell - 0.5 - (r.xy - 0.5) * 0.8;
        let l = vec2f(dot(d, vec2f(-up.y, up.x)), dot(d, up));
        if (r.z < 0.55 + some) {
            tuft = max(tuft, smoothstep(0.34, 0.24, length(l * vec2f(1.0, 2.2))) * select(0.6, 1.0, r.x > 0.5));
        } else if (some > 0.10 && r.x > 0.35) {
            flower = max(flower, smoothstep(0.13, 0.09, length(l)));
        }
    }
    return vec2f(tuft, flower) * shown;
}

/// Clear over the sand, then blue, then deep, in soft bands; long light patches
/// where it holds the sky, and a few white glints.
fn sea(p: vec3f, uv: vec2f, pixel: f32) -> vec3f {
    let wide = textureSampleLevel(colourT, held, uv, 6.5).a;
    let close = textureSampleLevel(colourT, held, uv, 4.0).a;
    let n = noise(vec3f(p.xz * 0.40, 0.15)).x - 0.46;
    let hand = n * 0.16 + (noise(vec3f(p.xz * 1.1, 0.62)).x - 0.46) * 0.06;
    var c = mix(f.back7.rgb, f.water.rgb, smoothstep(0.62, 0.90, wide + hand));
    c = mix(c, f.bounce.rgb, smoothstep(0.93, 1.0, wide + hand * 0.4));
    c = mix(c, mix(f.back7.rgb, vec3f(1.0), 0.45), 0.75 * smoothstep(0.80, 0.62, close + hand * 0.5));
    let side = normalize(f.right.xz);
    let l = vec2f(dot(p.xz, side), dot(p.xz, vec2f(-side.y, side.x)));
    c = mix(c, mix(c, f.back7.rgb, 0.42), 0.45 * smoothstep(0.10, 0.24, noise(vec3f(p.xz * vec2f(0.16, 0.30) + 0.3, 0.85)).x - 0.46));
    c *= mix(vec3f(0.92, 0.97, 1.03), vec3f(1.07, 1.05, 0.96), smoothstep(-0.25, 0.25, n));
    // Glints belong to the water, are level on the screen, and go two by two as
    // they get too small.
    let level = log2(max(pixel * 26.0 * f.paint.w, 1e-6));
    let q = p.xz / exp2(floor(level));
    let i = floor(q);
    let r = vec3f(hash(i + 5.0), hash(i + 61.0), hash(i + 17.0));
    let d = fract(q) - 0.5 - (r.xy - 0.5) * 0.4;
    let o = vec2f(dot(d, side), dot(d, vec2f(-side.y, side.x)));
    let there = smoothstep(0.0, 0.25, fract(level)) * smoothstep(1.0, 0.75, fract(level));
    let glint = smoothstep(1.0, 0.75, length(o / vec2f(0.22 * r.x + 0.08, 0.05))) * step(0.94, r.z) * there;
    return mix(c, vec3f(1.0), glint * 0.85);
}

@fragment fn day_ground_f(v: Ground) -> Solid {
    let p = v.p;
    let uv = p.xz / f.ground.xy * 0.5 + 0.5;
    let own = textureSample(colourT, held, uv);
    let wet = cut(own.a, 0.5);
    let feet = textureSample(feetT, held, uv).r;
    let e = abs(p.xz) / f.ground.xy;
    if (max(e.x, e.y) > EDGE) { discard; }
    let pixel = pixel_at(p);
    var c = own.rgb;
    // Close up, more than the picture of the ground can hold; first to go while
    // things move (`style.w`).
    let near = smoothstep(0.0050, 0.0022, pixel) * smoothstep(0.42, 0.95, f.style.w);
    if (near > 0.0 && wet < 1.0) {
        let a = noise(vec3f(p.xz * vec2f(1.3, 2.1), 0.27)).x - 0.46;
        let b = noise(vec3f(p.xz * vec2f(4.0, 6.0), 0.71)).x - 0.46;
        c *= mix(vec3f(1.0), mix(vec3f(0.90, 0.95, 1.02), vec3f(1.09, 1.04, 0.92), smoothstep(-0.25, 0.25, a * 0.7 + b * 0.6)), near * (1.0 - 0.7 * f.clouds.w));
        // Tufts and flowers grow where it is green.
        let green = smoothstep(0.02, 0.10, c.g - max(c.r * 0.92, c.b)) * smoothstep(0.0040, 0.0022, pixel) * near;
        if (green > 0.0) {
            let small = dabs(p.xz, green);
            c *= 1.0 - 0.16 * small.x;
            c = mix(c, vec3f(1.0, 0.98, 0.88), small.y * 0.90 * smoothstep(0.20, 0.34, c.g));
        }
    }
    // The shade at the foot of houses is blue.
    c *= mix(vec3f(0.50, 0.60, 0.76), vec3f(1.0), feet);
    if (wet > 0.0) { c = mix(c, sea(p, uv, pixel), wet); }
    return solid(hazed(c, p), 1.0, p);
}

/// Earth under the grass, soon lost in the air below.
@fragment fn day_side_f(v: Side) -> Solid {
    let l = max(0.0, dot(v.n.xz, normalize(f.sun.xz)));
    let deep = shade(v.p.xz).y - v.p.y;
    let earth = mix(f.back0.rgb * (0.80 + 0.30 * l), f.inks[2].rgb, smoothstep(0.05, 0.20, deep));
    return solid(mix(earth, f.back4.rgb, smoothstep(0.06, 0.38, deep)), 1.0 - smoothstep(0.12, 0.40, deep), v.p);
}

// Trees.

/// x inside or not, yz its light with the sun from the left and from the right.
/// `q` in heights of the tree from its foot.
fn leafy(q: vec2f, seed: f32, pointed: bool) -> vec3f {
    var in_ = -9.0;
    var t = vec2f(0.0);
    if (pointed) {
        // Four soft skirts, one on another, each hiding the top of the next.
        for (var k = 0; k < 4; k++) {
            let i = f32(k);
            let foot_ = 0.10 + 0.19 * i;
            let tall = 0.42 - 0.045 * i;
            let wide = (0.285 - 0.052 * i) * mix(0.90, 1.12, hash(vec2f(seed, i)));
            let up = (q.y - foot_) / tall;
            // Rounded below, drawn to a tip above.
            let w = wide * (1.0 - clamp(up, 0.0, 1.0)) * (1.0 + 0.35 * clamp(up, 0.0, 1.0));
            let sag = 0.035 * (1.0 - pow(abs(q.x) / wide, 2.0)) + 0.016 * sin(q.x * 34.0 + seed * 40.0 + i * 2.0);
            let d = min(w - abs(q.x), min(q.y - foot_ + sag, foot_ + tall - q.y));
            if (d > -0.02) { t = q.x / wide * vec2f(-0.62, 0.62) + (up - 0.42) * 0.95 + i * 0.05; }
            in_ = max(in_, d);
        }
        return vec3f(in_, t);
    }
    // One crown and the smaller ones that hang about it.
    var all_ = 1e-9;
    let whole = (q - vec2f(0.0, 0.52)) / 0.42;
    for (var k = 0; k < 10; k++) {
        let i = f32(k);
        let r = vec2f(hash(vec2f(seed, i + 0.5)), hash(vec2f(i + 7.5, seed)));
        let a = i * 2.399963 + seed * 6.0;
        let away = select(0.0, mix(0.15, 0.235, r.x), k > 0);
        let at = vec2f(0.0, 0.52) + vec2f(cos(a) * 0.92, sin(a) * 1.18) * away;
        let size = select(0.29, mix(0.15, 0.215, r.y), k > 0);
        let d = (q - at) / size;
        let inside = (1.0 - length(d)) * size;
        // Where two meet, the light of one runs into the other's.
        let w = exp(inside * 34.0);
        let o = mix(whole, d, select(0.15, 0.34, k > 0));
        t += w * (o.y * 0.78 + vec2f(-o.x, o.x) * 0.62);
        all_ += w;
        in_ = max(in_, inside);
    }
    // Leaves: the edge of the crown and of each tone is a little ragged.
    let leaves = sway(q * 15.0 + seed * 90.0);
    return vec3f(in_ + leaves * 0.030, t / all_ + leaves * 0.62 + sway(q * 6.0 + seed * 50.0) * 0.35);
}

/// Four round trees, three firs and a tall cactus.
const TALL = 1.04;
@fragment fn crowns_f(v: Whole) -> @location(0) vec4f {
    let k = floor(v.uv.x * 8.0);
    let q = vec2f(fract(v.uv.x * 8.0) - 0.5, (1.0 - v.uv.y) * TALL);
    let px = TALL / f.size.y;
    if (k > 6.5) {
        // A stem and two arms bent up, with ribs down them.
        let bend = vec2f(abs(q.x), q.y - select(0.0, 0.10, q.x > 0.0));
        let stem = 0.075 - length(vec2f(q.x, q.y - clamp(q.y, 0.0, 0.92)));
        let arm = 0.052 - min(length(vec2f(bend.x - 0.20, bend.y - clamp(bend.y, 0.42, 0.66))), length(vec2f(bend.x - clamp(bend.x, 0.0, 0.20), bend.y - 0.42)));
        let in_ = max(stem, arm);
        let mid = select(q.x, bend.x - 0.20, arm > stem && bend.x > 0.12) / 0.075;
        return vec4f(clamp(0.5 + 0.4 * (vec2f(-mid, mid) * 0.75 + 0.18 * cos(mid * 14.0) + 0.1), vec2f(0.0), vec2f(1.0)), 0.0, clamp(in_ / px + 0.5, 0.0, 1.0));
    }
    let l = leafy(q, fract(k * 0.37 + 0.11), k > 3.5);
    let trunk = clamp((0.030 - abs(q.x)) / px + 0.5, 0.0, 1.0) * clamp((0.34 - q.y) / px, 0.0, 1.0);
    let in_ = clamp(l.x / px + 0.5, 0.0, 1.0);
    return vec4f(clamp(0.5 + 0.4 * l.yz, vec2f(0.0), vec2f(1.0)), trunk * (1.0 - in_), max(in_, trunk));
}

/// How tall a tree is drawn. They stand as far apart as reads at this distance of
/// the camera from what it looks at (`kind.z` is how far each is from the next
/// larger one, SceneGrove), and are lower beside the run. Neither follows which
/// way the camera looks, so none comes or goes while it turns.
fn grown(tall: f32, kind: vec4f) -> f32 {
    let need = mix(0.052, 0.145, smoothstep(2.5, 9.0, f.look.w));
    let shown = tall * mix(0.12, 0.20, smoothstep(1.5, 9.0, f.look.w)) * smoothstep(need * 0.84, need, kind.z);
    let near = fract(kind.w);
    if (near > 0.47) { return shown; }
    let most = max(0.0, near - f.size.z * 1.6 - 0.006) * 0.55;
    return min(shown, most) * smoothstep(0.014, 0.040, most);
}

struct Crown {
    @builtin(position) at: vec4f,
    @location(0) p: vec3f,
    @location(1) uv: vec2f,
    @location(2) @interpolate(flat) own: vec3f,
    /// The sun from the left or the right; how much of it gets here; whether its
    /// trunk shows; 1 a stone.
    @location(3) @interpolate(flat) sun: vec4f,
}

/// A tree from the sheet of them, upright, and turned to the camera from above.
@vertex fn crown_v(@builtin(vertex_index) i: u32, @location(0) place: vec4f, @location(1) kind: vec4f) -> Crown {
    let shape = u32(kind.w);
    let tall = grown(place.w, kind);
    if (tall < 0.004) { return Crown(vec4f(0.0, 0.0, -2.0, 1.0), vec3f(0.0), vec2f(0.0), vec3f(0.0), vec4f(0.0)); }
    let some = fract(kind.x * 7.31);
    let q = square(i) * vec2f(0.5, 0.5) + vec2f(0.0, 0.5);
    let above = smoothstep(0.60, 0.95, -normalize(f.ahead.xyz).y);
    let right = normalize(f.right.xyz);
    let up = normalize(mix(vec3f(0.0, 1.0, 0.0), normalize(f.up.xyz), above));
    // Some broad and some tall; low things are the same crown, flattened.
    let isLow = shape > 2u;
    let wide = select(select(mix(0.80, 1.18, some), mix(0.86, 1.10, some), shape == 0u), 1.0, shape == 2u);
    let size = select(vec2f(wide, TALL), vec2f(1.10, 0.60), isLow);
    let sunk = select(0.0, 0.09, isLow);
    let half_ = size.y * 0.5 - sunk;
    let p = place.xyz + (vec3f(0.0, half_, 0.0) + right * q.x * size.x + up * ((q.y - 0.5) * size.y)) * tall;
    let which = select(select(floor(some * 4.0), 4.0 + floor(some * 3.0), shape == 0u), 7.0, shape == 2u);
    let turned = select(1.0, -1.0, fract(kind.x * 3.7) > 0.5);
    let sun = normalize(f.sun.xz);
    let hill = textureSampleLevel(lightT, held, place.xz / f.ground.xy * 0.5 + 0.5, 3.0);
    let reach = lit(place.xyz + vec3f(0.0, tall * 0.6, 0.0)) * (0.25 + 0.75 * smoothstep(0.15, 0.6, hill.y));
    // The light of the hill it stands on, so that a wood keeps the hill's shape.
    let bright = smoothstep(0.22, 0.66, hill.y * 0.8 + hill.x * 0.3 + (hill.z - 0.5) * 0.7);
    // Each its own green, and whole stands a little warmer or cooler.
    let warm = hash(place.zx * 17.3) - 0.5 + sway(place.xz * 1.6 + 5.0) * 1.2;
    let own = f.plants[u32(kind.y) & 7u].rgb * mix(vec3f(0.86, 0.95, 1.08), vec3f(1.16, 1.05, 0.88), clamp(warm + 0.5, 0.0, 1.0));
    return Crown(closer(p, 0.012), p, vec2f((which + 0.5 + q.x * turned * 0.98) / 8.0, 1.0 - q.y), own * mix(0.80, 1.0, bright) * (1.0 - 0.22 * overcast(place.xz)),
                 vec4f(0.5 + 0.5 * turned * dot(right.xz, sun), reach, 1.0 - above, select(0.0, 1.0, shape == 4u)));
}

/// Its edge goes to the four samples of a pixel (alpha to coverage).
@fragment fn crown_f(v: Crown) -> Solid {
    let s = textureSample(crownsT, held, v.uv);
    let e = abs(v.p.xz) / f.ground.xy;
    let a = s.a * mix(1.0, v.sun.z, s.b);
    if (a < 0.10 || max(e.x, e.y) > EDGE) { discard; }
    let l = (mix(s.x, s.y, v.sun.x) - 0.5) * 2.5;
    let reach = smoothstep(0.25, 0.75, v.sun.y);
    // From afar a tree is a dab in a mass, not a thing by itself.
    let far = smoothstep(0.0022, 0.0046, pixel_at(v.p));
    let deep = mix(mix(v.own * vec3f(0.42, 0.56, 0.72), f.inks[1].rgb, 0.45), v.own * vec3f(0.72, 0.84, 0.94), 0.65 * far);
    var c = mix(deep, v.own * vec3f(0.80, 0.90, 0.95), smoothstep(-0.42, -0.24, l));
    c = mix(c, v.own, smoothstep(0.02, 0.16, l) * mix(0.45, 1.0, reach));
    c = mix(c, mix(v.own * 1.12, f.back2.rgb, mix(0.36, 0.16, far)), smoothstep(0.50, 0.60, l) * mix(0.15, 1.0, reach));
    // Snow lies on their tops, less of it from afar, where it would be only specks.
    c = mix(c, mix(f.inks[3].rgb, f.inks[4].rgb, mix(0.4, 1.0, reach)), f.clouds.w * smoothstep(0.44, 0.52, l) * mix(1.0, 0.45, far));
    c = mix(c, mix(f.inks[2].rgb, f.rockA.rgb, mix(0.10, 0.62, smoothstep(0.0, 0.15, l))), v.sun.w);
    c = mix(c, vec3f(0.15, 0.12, 0.09), s.b);
    return Solid(vec4f(hazed(c, v.p), a), vec4f(1.0 / distance(v.p, f.eye.xyz), 0.0, 0.0, 1.0));
}

/// The blue shade a tree throws, along the ground away from the sun.
@vertex fn crown_foot_v(@builtin(vertex_index) i: u32, @location(0) place: vec4f, @location(1) kind: vec4f) -> Dark {
    let tall = grown(place.w, kind) * select(1.0, 0.5, u32(kind.w) > 2u);
    if (tall < 0.012) { return Dark(vec4f(0.0, 0.0, -2.0, 1.0), vec3f(0.0), 0.0, 0.0); }
    let q = square(i);
    let sun = normalize(f.sun.xz);
    let xz = place.xz - sun * tall * (0.42 + 0.70 * q.x) + vec2f(-sun.y, sun.x) * q.y * tall * 0.40;
    let p = vec3f(xz.x, shade(xz).y + 0.004, xz.y);
    return Dark(closer(p, 0.02), p, q.x, q.y);
}

@fragment fn crown_foot_f(v: Dark) -> Solid {
    let e = abs(v.p.xz) / f.ground.xy;
    let a = 1.0 - v.across * v.across - v.along * v.along;
    if (a < 0.02 || max(e.x, e.y) > EDGE) { discard; }
    return solid(mix(f.inks[1].rgb * 0.55, f.inks[3].rgb * 0.80, f.clouds.w), 0.36 * smoothstep(0.0, 0.45, a), v.p);
}

// A town, lifts and landmarks.

@fragment fn cottage_f(v: Block) -> Solid {
    let along = dot(v.p.xz, vec2f(-v.n.z, v.n.x));
    let grid = vec2f(along / f.ground.w / 7.0, v.p.y / f.ground.w / 6.5);
    let fine = max(fwidth(grid.x), fwidth(grid.y));
    let e = abs(v.p.xz) / f.ground.xy;
    if (max(e.x, e.y) > EDGE - 0.004) { discard; }
    let roof = step(0.5, v.n.y);
    let far = smoothstep(0.004, 0.016, pixel_at(v.p));
    let q = abs(fract(grid) - 0.5);
    let glass = (1.0 - roof) * smoothstep(0.34, 0.27, q.x) * smoothstep(0.30, 0.23, q.y) * smoothstep(0.55, 0.2, fine);
    let shaded = lit(v.p + vec3f(0.0, 0.02, 0.0));
    // The light of the hill it stands on, so that a town keeps the hill's shape.
    let l = textureSampleLevel(lightT, held, v.p.xz / f.ground.xy * 0.5 + 0.5, 0.0);
    let hill = smoothstep(0.24, 0.60, l.y + (l.z - 0.5) * 0.6) * mix(0.6, 1.0, shaded);
    let sunny = smoothstep(0.30, 0.42, facing(v.n) * mix(0.3, 1.0, shaded));
    var c = mix(f.wallB.rgb, f.wallA.rgb, sunny);
    c = mix(c, f.wallB.rgb, 0.35 * smoothstep(0.5, 0.0, v.up));
    c = mix(c, f.wallB.rgb * vec3f(0.62, 0.74, 0.90), glass * 0.70);
    // Tiles, slates and flat pale roofs. Each quarter has more of one of them, a
    // block now and then its own, so that a town from afar is a patchwork.
    let quarter = sway(v.p.xz * 1.3 + 8.0) * 1.5 + sway(v.p.xz * 4.6 + 3.0) * 0.8 + (v.tone / 7.0 - 0.5) * mix(0.75, 0.40, far);
    let other = sway(v.p.xz * 2.1 + 31.0) + (fract(v.tone * 0.382) - 0.5) * 0.5;
    let tiles = f.roof.rgb * mix(0.90, 1.10, fract(v.tone * 0.618));
    var top_ = mix(tiles, mix(mix(f.inks[2].rgb, f.back1.rgb, 0.25), f.wallA.rgb, 0.22), smoothstep(-0.14, -0.26, quarter));
    top_ = mix(top_, f.wallA.rgb * vec3f(0.98, 0.95, 0.90), smoothstep(0.10, 0.24, quarter));
    top_ = mix(top_, mix(f.lawn.rgb, f.wallA.rgb, 0.45), 0.8 * smoothstep(0.30, 0.36, other));
    top_ = mix(top_ * vec3f(0.74, 0.78, 0.88), top_, hill);
    top_ = mix(top_, f.wallA.rgb * mix(vec3f(0.72, 0.80, 0.94), vec3f(1.0), hill), 0.20 * far);
    top_ = mix(top_, mix(f.inks[3].rgb, f.inks[4].rgb, hill), f.clouds.w);
    // From afar a street of walls in the shade would turn a whole town grey.
    c = mix(mix(c, top_ * mix(vec3f(0.80, 0.84, 0.94), vec3f(1.0), sunny), far * 0.80), top_, roof) * mix(vec3f(1.0), vec3f(0.80, 0.87, 0.96), overcast(v.p.xz));
    return solid(hazed(c, v.p), 1.0, v.p);
}

@fragment fn day_lift_f(v: Lift) -> Solid {
    let e = abs(v.p.xz) / f.ground.xy;
    if (max(e.x, e.y) > EDGE - 0.004) { discard; }
    let t = facing(normalize(v.n)) * mix(0.6, 1.0, lit(v.p + vec3f(0.0, 0.03, 0.0)));
    let c = mix(mix(v.colour, f.wallB.rgb, 0.45) * vec3f(0.80, 0.88, 1.0), min(v.colour * 1.18, vec3f(1.0)), smoothstep(0.28, 0.44, t));
    return solid(hazed(c, v.p), 1.0, v.p);
}

// The run. It lies where it is, only as much closer as keeps it out of the ground:
// what stands before it hides it, and there it is a row of quiet dashes.

@vertex fn ribbon_v(@location(0) a: vec4f, @location(1) side: vec4f, @location(2) up: vec4f, @location(3) c: vec4f) -> Line { return band(a, side, up, c, 1.0, 0.02); }
@vertex fn ribbon_edge_v(@builtin(instance_index) i: u32, @location(0) a: vec4f, @location(1) side: vec4f, @location(2) up: vec4f, @location(3) c: vec4f) -> Line {
    return band(a, side, up, vec4f(select(f.lineRim.rgb, f.lineEdge.rgb, i == 1u), c.w), select(1.55, 1.34, i == 1u), 0.008 + 0.3 * f.size.z * f32(i));
}

@fragment fn ribbon_f(v: Line) -> Solid {
    if (v.along > f.head.w || v.seen < 0.5) { discard; }
    let t = facing(normalize(v.n)) * mix(0.72, 1.0, lit(v.p + vec3f(0.0, 0.03, 0.0)));
    let head = smoothstep(f.head.w - 0.012, f.head.w, v.along) * step(f.head.w, 0.999);
    return crisp(mix(v.colour * mix(0.80, 1.0, smoothstep(0.30, 0.55, t)), vec3f(1.0), head * 0.6), 1.0, v.p);
}

/// Laps lie over each other: only the first time over a place has dashes, or
/// the others' would fill the gaps between them.
@vertex fn dashes_v(@location(0) a: vec4f, @location(1) side: vec4f, @location(2) up: vec4f, @location(3) c: vec4f) -> Line { return band(a, side, up, c, step(abs(side.w), 0.5), 0.02); }

@fragment fn dashes_f(v: Line) -> Solid {
    let along = v.along * f.route.w;
    // Seen from its end a stretch is short: fewer dashes there, never a scribble.
    let short_ = fwidth(along) * 16.0;
    if (v.along > f.head.w) { discard; }
    let s = exp2(floor(log2(max(f.size.z * 3.4, short_)) + 0.5));
    if (abs(fract(along / s) - 0.5) > 0.21) { discard; }
    // Whole but muted, so that it is no darker where the band lies over itself.
    return solid(mix(v.colour, f.back0.rgb, 0.36), 1.0, v.p);
}

/// Names on white cloud: their dark edge is full, not soft.
@fragment fn day_sign_f(v: Sign) -> Solid {
    let w = textureSample(wordsT, held, max(v.uv, vec2f(0.0))).rg;
    if (v.uv.x < 0.0) { return crisp(v.ink.rgb, v.ink.a * 0.75, v.p); }
    return crisp(mix(v.edge.rgb, v.ink.rgb, w.x), max(w.x * v.ink.a, smoothstep(0.02, 0.50, w.y) * v.edge.a), v.p);
}

@fragment fn day_print_f(v: Whole) -> @location(0) vec4f { return vec4f(textureSampleLevel(solidT, held, v.uv, 0.0).rgb, 1.0); }
